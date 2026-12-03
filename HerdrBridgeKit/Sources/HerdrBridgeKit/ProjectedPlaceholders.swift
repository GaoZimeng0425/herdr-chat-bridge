import Foundation

/// 你说的话还没落盘的占位（message-model 05，spec「待落盘的用户消息」；GLOSSARY「用户消息」「排队」）。
/// 投影层进行中区域（`ProjectedLiveArea`）的一部分，纯值类型：只按到达的信号增删，不看时钟。
///
/// 两种占位，都挂在进行中区域的最后：
/// - 发送中：手机发了一句，bridge 记下「待落盘的发送」（`sent`）。它的用户行落盘（普通用户行，或插进这一轮的排队附件）
///   后按原文对上撤掉，同文多句按先后一一对应。
/// - 等待中：回复中途说的（带 turnId 的 prompt.submit，`submitted(queued: true)`；手机发的那句由发送中变过来）。
///   撤掉它的信号（01 实测，queue 门事件不带操作类型，只能按先后判断）：
///   - 插入：delivery 门来源是人的 `queued_command`，渲染文本里含着它的原文（含着几句时取最长的）；
///   - 转成下一轮：这一轮结束后 prompt 门同文的用户行（`landed`）；
///   - 撤回：入队之后还在等待中又报一次同文的 queue 门事件（popAll）——立刻去掉；
///   - 插入之后再报的同文 queue 门事件是吸收后的移除，忽略；对不上任何占位的 queue 门事件（引擎自己的排队）也忽略。
/// - 这一轮结束不去掉（转成下一轮的那行在 turn.complete 之后约 30 毫秒才到）；兜底：下一轮开始后仍没配上的去掉。
///
/// 对原文一律去掉首尾空白再比（手机发的与终端里落盘的可能差一个换行）。
struct PendingUserMessages: Equatable, Sendable {

  struct Placeholder: Equatable, Sendable {
    let id: String
    let text: String
    /// 等待中（回复中途说的、在等 Claude 接收）；false = 发送中
    var waiting: Bool
    /// prompt.submit 已对上这一句
    var submitted = false
    /// queue 门的第一次（入队本身）已对上；再来一次同文的就是撤回
    var enqueued = false
    /// 这一轮结束（或发出时就没在回复）之后还没配上：下一轮开始时去掉
    var stale: Bool

    var key: String { Self.key(text) }

    static func key(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
  }

  private(set) var items: [Placeholder] = []
  /// 已被插入的那几句：之后 queue 门再报一次同文（吸收后的移除）时认出来、忽略
  private var absorbed: [String] = []
  /// 最多挂几句（对不上的不让它无限长）
  static let limit = 32

  var isEmpty: Bool { items.isEmpty }

  /// 手机发了一句（bridge 记下的待落盘的发送）。`replying` = 此刻 Claude 是否在回复：不在回复时发的那句马上开一轮，
  /// 那一轮开始还没配上就算对不上了。
  mutating func sent(_ text: String, id: String, replying: Bool) {
    guard !Placeholder.key(text).isEmpty else { return }
    append(Placeholder(id: id, text: text, waiting: false, stale: !replying))
  }

  /// 发送没送到终端：撤掉最近那个还没对上 prompt.submit 的同文占位。
  mutating func sendFailed(_ text: String) {
    let key = Placeholder.key(text)
    guard let i = items.lastIndex(where: { $0.key == key && !$0.submitted }) else { return }
    items.remove(at: i)
  }

  /// prompt.submit：手机发的那句对上了（回复中途发的变成等待中）；回复中途在 Mac 上敲的出等待中；空闲时敲的不出（马上就落盘）。
  /// `id`：要新开占位时用的编号；返回是否用掉了它（对上了已有的、或不出占位时不用）。
  mutating func submitted(_ text: String, queued: Bool, id: String) -> Bool {
    let key = Placeholder.key(text)
    guard !key.isEmpty else { return false }
    if let i = items.firstIndex(where: { $0.key == key && !$0.submitted }) {
      items[i].submitted = true
      if queued {
        items[i].waiting = true
        items[i].stale = false
      }
      return false
    }
    guard queued else { return false }
    append(Placeholder(id: id, text: text, waiting: true, submitted: true, stale: false))
    return true
  }

  /// queue 门报来一句（入队、吸收后的移除、撤回长得一样，按先后认）。
  mutating func queueReported(_ text: String) {
    let key = Placeholder.key(text)
    if let i = absorbed.firstIndex(of: key) {
      absorbed.remove(at: i)
    } else if let i = items.firstIndex(where: { $0.key == key && !$0.enqueued }) {
      items[i].enqueued = true
      items[i].waiting = true
      items[i].stale = false
    } else if let i = items.firstIndex(where: { $0.key == key && $0.enqueued }) {
      items.remove(at: i)
    }
  }

  /// 插进这一轮的附件（delivery 门、来源是人）：渲染文本里含着的那句（几句都含着取最长的，一样长取先说的）被接收了。
  mutating func delivered(rendered: String) {
    let candidates = items.indices.filter { rendered.contains(items[$0].key) }
    guard let i = candidates.max(by: { items[$0].key.count < items[$1].key.count || (items[$0].key.count == items[$1].key.count && $0 > $1) })
    else { return }
    absorbed.append(items.remove(at: i).key)
    if absorbed.count > Self.limit { absorbed.removeFirst() }
  }

  /// 你说的话的那一行用户记录落盘了（prompt 门）：先说的同文那句对上、撤掉。排队的几句转成下一轮时可能合成一行
  /// （按换行拼）：整行对不上单句时，找先后相连、拼起来正好是这一行的那几句一起撤。
  mutating func landed(_ text: String) {
    let key = Placeholder.key(text)
    if let i = items.firstIndex(where: { $0.key == key }) {
      items.remove(at: i)
      return
    }
    for start in items.indices {
      var joined = ""
      for end in start..<items.count {
        joined += (end == start ? "" : "\n") + items[end].key
        if joined == key {
          items.removeSubrange(start...end)
          return
        }
        if !key.hasPrefix(joined) { break }
      }
    }
  }

  /// 这一轮结束：不去掉（转成下一轮的那行还没到），记下「下一轮开始还没配上就去掉」。
  mutating func turnEnded() {
    for i in items.indices { items[i].stale = true }
  }

  /// 下一轮开始：这一轮结束前就挂着、到现在还没配上的去掉。
  mutating func turnStarted() {
    items.removeAll(where: \.stale)
  }

  mutating func clear() {
    items = []
    absorbed = []
  }

  private mutating func append(_ placeholder: Placeholder) {
    items.append(placeholder)
    if items.count > Self.limit { items.removeFirst() }
  }
}