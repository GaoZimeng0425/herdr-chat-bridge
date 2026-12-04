import Foundation

/// 实时侧的中立事件（ADR 0001；GLOSSARY「进行中的块」「落盘取代」「占位」）：探头的上报经各 agent 的词典翻成的统一形状。
/// 投影的实时路径、进行中区域、落盘取代、光标只认这些；实时会话台原样转交、留存、补给后来打开的流，不判断内容。
/// 「落盘的行」就是读文件得到的同一种中立行（`NeutralRow`），另带它怎样动进行中区域。
enum NeutralEvent: Sendable, Equatable {
  /// 进行中的一块接了一段：`step` 这一轮的第几次模型请求、第 `block` 块（正文或思考）后面接上 `text`。
  case delta(step: LiveStep, block: Int, kind: LiveBlockKind, text: String)
  /// 探头交代它手上进行中的各块的全文（报到、心跳）：投影把进行中区域对齐成这一份。
  case carried(blocks: [LiveBlock])
  /// 一次工具调用开始执行（还在跑）：`id` 是调用号，摘要按历史同一套规则算。
  case toolStarted(id: String, name: String, summary: String)
  /// 你发了一句（提交时的原文）；`queued` = 回复进行中说的，在排队。是不是你说的话由词典认定，命令与通知不报。
  case promptSubmitted(text: String, queued: Bool)
  /// 一轮结束（含是否被打断）。
  case turnDone(aborted: Bool)
  /// 一行落盘了（一份上报至多一条）。
  case landed(LandedRow)
  /// 排队的那句话报了一次：入队、撤回、插入之后的移除长得一样，按先后认（占位据此增删）。
  case queueReported(String)
  /// 终端没了：进行中的块与占位全部撤掉。
  case terminalGone
  /// 手机发了一句（bridge 记下的待落盘的发送）；发送没送到终端时是 `phoneSendFailed`，撤回它。
  case phoneSent(String)
  case phoneSendFailed(String)
}

/// 落盘的行：`row` 是与读文件同一种的中立行（这一行不出条目 → nil），`effect` 说它怎样动进行中区域。
struct LandedRow: Sendable, Equatable {
  enum Effect: Sendable, Equatable {
    /// AI 的一次模型请求写出来的行：取代同一次请求（`step`）里排在它前面的进行中块——写到哪一种块为止（`frontier`：
    /// 0 思考、1 正文、2 工具；-1 = 这一行一块都没有）——以及它调用的工具卡（`toolIds`）。
    case assistant(step: LiveStep?, frontier: Int, toolIds: Set<String>)
    /// 你说的话落盘了（普通用户行或斜杠命令）。`spoken` = 是你说的一句话时给原文：占位对上、上一轮的半截撤掉；
    /// `compaction` = 这一行是手动压缩的命令——投影还没接过它时要先等文件尾部（压缩边界探头看不到）。
    case user(spoken: String?, compaction: Bool)
    /// 工具结果：只出条目（回填到卡上），不动进行中区域。
    case entryOnly
    /// 插进这一轮的排队附件：`rendered` 是包给 agent 的渲染文本，里面含着那句的原文——占位据此撤掉。
    /// 出不出条目看 `row`（对不上入队原文的只撤占位）。
    case inserted(rendered: String)
  }

  /// 这一行在会话里的编号；没有 = 认不出是哪一行。
  let id: String?
  let row: NeutralRow?
  let effect: Effect
}

/// 一次模型请求的身份证：哪一轮（`turn`）、这一轮里的第几次请求（`index`，每次工具调用后递增）。
/// 同一请求的各块正文片段各归各块、落盘的行取代哪几个进行中的块，都靠它。
public struct LiveStep: Sendable, Hashable {
  public var turn: String
  public var index: Int

  public init(turn: String, index: Int) {
    self.turn = turn
    self.index = index
  }
}

/// 进行中的块的种类：正文与思考（按请求与块下标认）、一次工具调用（按调用号认）。
public enum LiveBlockKind: String, Sendable, Equatable {
  case text
  case thinking
  case tool

  /// 在一次回复里的先后（思考 → 正文 → 工具）：落盘的行写到哪一种，就取代同一次请求里排在它前面的进行中块。
  var rank: Int {
    switch self {
    case .thinking: return 0
    case .text: return 1
    case .tool: return 2
    }
  }
}

/// 一块进行中的内容是哪一块：哪次请求的第几块，或哪一次工具调用（调用号）。
public enum LiveBlockKey: Sendable, Hashable {
  case response(step: LiveStep, block: Int)
  case tool(String)

  /// 助手回复里的块属于哪次请求；工具卡没有。
  var step: LiveStep? {
    if case .response(let step, _) = self { return step }
    return nil
  }
}

/// 探头手上一块进行中的内容和它到目前为止的全文（报到时交代）。
struct LiveBlock: Sendable, Hashable {
  var key: LiveBlockKey
  var kind: LiveBlockKind
  var text: String
  /// 工具块：工具名与一句话说明（与历史同一套规则从入参算出）；别的块为空。
  var toolName = ""
  var summary = ""
}
