import Foundation

/// 一次模型请求的身份证：`turn.step` 的 `turnId` 与它在这一轮里的序号 `index`（一轮里每次工具调用后递增）。
/// 同一请求的各行列同一条消息、各块正文片段各归各块，都靠它。
public struct ModsStep: Sendable, Hashable {
  public var turn: String
  public var index: Int

  public init(turn: String, index: Int) {
    self.turn = turn
    self.index = index
  }
}

/// 进行中的块的种类（02 票的 Mods 只报正文；思考留给 05 票）。
public enum ModsBlockKind: String, Sendable, Equatable {
  case text
  case thinking
}

/// Mods 手上一块进行中的内容：哪一轮哪次请求的第几块，和它到目前为止的全文。hello 带着它们（04 票）。
public struct ModsLiveBlock: Sendable, Hashable {
  public var step: ModsStep
  public var block: Int
  public var kind: ModsBlockKind
  public var text: String

  public init(step: ModsStep, block: Int, kind: ModsBlockKind, text: String) {
    self.step = step
    self.block = block
    self.kind = kind
    self.text = text
  }
}

/// Mods → bridge 的一条上报，解析后的形态。HTTP 收到的和测试注入口喂进实时会话台的都是它。
///
/// 线上格式（v1）：一个 JSON 对象，信封 + 事件——
/// ```json
/// {"v":1,"ev":"hello","sid":"<会话号>","term":"t1mv","t":1764498300000,"agentId":null}
/// {"v":1,"ev":"hello","sid":"…","term":"t1mv","t":…,"plugin":{"name":"herdr-chat-bridge","version":"0.1.0"},"blocks":[{"step":{"turn":"<turnId>","index":0},"block":1,"kind":"text","text":"到目前为止的全文"}]}
/// {"v":1,"ev":"delta","sid":"…","term":"t1mv","t":…,"step":{"turn":"<turnId>","index":0},"block":1,"kind":"text","text":"你"}
/// {"v":1,"ev":"append","sid":"…","term":"t1mv","t":…,"step":{…},"uuid":"<行 uuid>","message":{"type":"assistant","role":"assistant","content":[{"type":"text","text":"…"}]}}
/// {"v":1,"ev":"turn_done","sid":"…","term":"t1mv","t":…,"aborted":false}
/// ```
/// - `sid` 必填；`term` 是 Mods 所在 hc 终端的 `HC_TERMINAL_ID`（读不到不带）；`t` 是 Mods 的钟（毫秒）；
///   `agentId` 有值 = 子代理的上报（带着主会话号），bridge 丢掉。
/// - `hello`：Mods 为这条会话报到。会话启动时报一次，之后定期报（心跳），任何一次上报失败之后的第一次成功
///   也先报一声（04 票：bridge 重启后靠它重新认出已经开着的会话）。`plugin` = 「名字@版本」，只进日志。
///   `blocks`（可省略 = 没有）= Mods 手上进行中的各块的**全文**，bridge 按这个集合对齐自己手上的：有块认不出
///   就整条认不出。
/// - `delta`：一段正文（`kind = text`）或思考（`thinking`），接在 `step` 这一请求第 `block` 块的后面。
///   `block` 是响应里内容块的下标（有思考块时正文是 1）。
/// - `append`：一行助手记录存进会话之前（会话文件要晚 0.1–8.7 秒才真写出它）。`message` 是事件原样给的
///   「请求携带的形态」——**没有 `id`**，同一请求的各行靠 `step` 归到一条消息。
/// - `turn_done`：这一轮结束（含被打断，`aborted = true`）。
/// 同一会话的上报由 Mods 串行发出、按它看到的顺序到达。
public struct ModsReport: Sendable, Equatable {

  public enum Event: Sendable, Equatable {
    /// Mods 为这条会话报到（会话启动、心跳、失败后的补报）。`plugin` = 「名字@版本」，只进日志；
    /// `blocks` = Mods 手上进行中的各块的全文。
    case hello(plugin: String?, blocks: [ModsLiveBlock])
    case delta(step: ModsStep, block: Int, kind: ModsBlockKind, text: String)
    case append(step: ModsStep, uuid: String, message: [String: HcJSON])
    case turnDone(aborted: Bool)
  }

  public static let version = 1

  public var sessionId: String
  public var terminal: String?
  /// 子代理的上报带它（主会话号 + agentId）；主会话没有。
  public var agentId: String?
  public var time: Date
  public var event: Event

  public init(
    sessionId: String, terminal: String? = nil, agentId: String? = nil, time: Date = Date(),
    event: Event
  ) {
    self.sessionId = sessionId
    self.terminal = terminal
    self.agentId = agentId
    self.time = time
    self.event = event
  }
}

extension ModsReport {

  /// 这份上报大概占多少字节（暂存区的上限按它算）：正文片段按文本长度，落盘行按各块文本长度。
  var sizeEstimate: Int {
    switch event {
    case .delta(_, _, _, let text): return text.utf8.count
    case .hello(_, let blocks): return blocks.reduce(0) { $0 + $1.text.utf8.count }
    case .append(_, _, let message):
      return (message["content"]?.array ?? []).reduce(0) {
        $0 + ($1["text"]?.string ?? $1["thinking"]?.string ?? "").utf8.count
      }
    case .turnDone: return 0
    }
  }

  /// 信封与事件都认得才给出对象；缺字段、版本不对、事件不认识都是 nil（调用方跳过并记形状）。
  /// 没带 `t` 的按现在算。
  static func parse(_ json: HcJSON) -> ModsReport? {
    guard
      let envelope = json.object,
      envelope["v"]?.int64 == Int64(ModsReport.version),
      let sid = envelope["sid"]?.string, !sid.isEmpty,
      let ev = envelope["ev"]?.string
    else { return nil }
    let event: Event
    switch ev {
    case "hello":
      let plugin = envelope["plugin"]?.object
      let name = plugin?["name"]?.string
      let version = plugin?["version"]?.string
      guard let carried = envelope["blocks"] else {
        event = .hello(plugin: name.map { $0 + (version.map { "@\($0)" } ?? "") }, blocks: [])
        break
      }
      // 有一块认不出就整条认不出：宁可等 Mods 下一次心跳，也不按残缺的集合去撤块
      guard let list = carried.array else { return nil }
      var blocks: [ModsLiveBlock] = []
      for item in list {
        guard let block = liveBlock(item) else { return nil }
        blocks.append(block)
      }
      event = .hello(plugin: name.map { $0 + (version.map { "@\($0)" } ?? "") }, blocks: blocks)
    case "delta":
      guard
        let step = envelope["step"].flatMap(step),
        let block = envelope["block"]?.intValue, block >= 0,
        let kind = envelope["kind"]?.string.flatMap(ModsBlockKind.init(rawValue:)),
        let text = envelope["text"]?.string
      else { return nil }
      event = .delta(step: step, block: block, kind: kind, text: text)
    case "append":
      guard
        let step = envelope["step"].flatMap(step),
        let uuid = envelope["uuid"]?.string, !uuid.isEmpty,
        let message = envelope["message"]?.object
      else { return nil }
      event = .append(step: step, uuid: uuid, message: message)
    case "turn_done":
      event = .turnDone(aborted: envelope["aborted"]?.bool ?? false)
    default:
      return nil
    }
    return ModsReport(
      sessionId: sid,
      terminal: envelope["term"]?.string.flatMap { $0.isEmpty ? nil : $0 },
      agentId: envelope["agentId"]?.string.flatMap { $0.isEmpty ? nil : $0 },
      time: envelope["t"]?.double.map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date(),
      event: event
    )
  }

  private static func step(_ json: HcJSON) -> ModsStep? {
    guard
      let turn = json["turn"]?.string, !turn.isEmpty,
      let index = json["index"]?.int64, index >= 0
    else { return nil }
    return ModsStep(turn: turn, index: Int(index))
  }

  private static func liveBlock(_ json: HcJSON) -> ModsLiveBlock? {
    guard
      let step = json["step"].flatMap(step),
      let block = json["block"]?.intValue, block >= 0,
      let kind = json["kind"]?.string.flatMap(ModsBlockKind.init(rawValue:)),
      let text = json["text"]?.string
    else { return nil }
    return ModsLiveBlock(step: step, block: block, kind: kind, text: text)
  }

  /// 一份 JSON 的大致形状：键名与类型、字符串只给长度——认不出的上报记进日志时用，
  /// 排查的人看得出是哪种事件、带了哪些字段，又不会把正文（可能很长、也可能是私事）写进日志。
  /// `ev` 是排查的钥匙，原样给（截 40 字）。
  static func shape(_ json: HcJSON, depth: Int = 0) -> String {
    switch json {
    case .object(let fields):
      if depth >= 2 { return "{…}(\(fields.count))" }
      let parts = fields.keys.sorted().prefix(12).map { key -> String in
        let value = fields[key]!
        if key == "ev", let ev = value.string { return "ev=\"\(ev.prefix(40))\"" }
        return "\(key):\(shape(value, depth: depth + 1))"
      }
      return "{" + parts.joined(separator: ", ") + (fields.count > 12 ? ", …" : "") + "}"
    case .array(let items):
      return "[" + (items.first.map { shape($0, depth: depth + 1) } ?? "") + "](\(items.count))"
    case .string(let s): return "string(\(s.count))"
    case .number: return "number"
    case .bool: return "bool"
    case .null: return "null"
    }
  }
}
