import Foundation

/// omp 探头的实时上报（agent-adapters 07、09）：解析后的形态——这个终端上这条会话里刚发生的事，按先后。
/// 一条上报带一批条目（bridge 不在时探头攒着、连上后一起送），每个条目带探头自己的序号 `seq`（同一个 omp 进程里只增不减）：
/// 没送到的那一批会原样重发，bridge 按序号只认第一次。
///
/// 线上格式（v1，与报到同一个上报入口、同一套口令）——omp 探头的线上格式只到得了这里与 omp 适配器：
/// ```
/// {"v":1,"agent":"omp","ev":"live","term":"t1rk","pid":4711,"sid":"<会话号>","items":[
///  {"seq":12,"ev":"delta","run":"k3j9f2-1","turn":0,"block":1,"kind":"text","text":"Hello "},
///  {"seq":13,"ev":"rows","rows":[{"run":"k3j9f2-1","turn":0,"entry":{…omp 的会话记录…}},{"entry":{…}}]},
///  {"seq":14,"ev":"tool_start","id":"toolu_1","name":"bash","intent":"看一眼","args":{"command":"ls"}},
///  {"seq":15,"ev":"tool_end","id":"toolu_1","name":"bash","background":false},
///  {"seq":16,"ev":"tool_state","id":"toolu_1","state":"completed"},
///  {"seq":17,"ev":"turn_done","stop":"stop"},
///  {"seq":18,"ev":"question","id":"toolu_ask_1","args":{"html":"<form>…</form>"},"t":1764498400000},
///  {"seq":19,"ev":"question_end","id":"toolu_ask_1","cancelled":false,"answers":[{"name":"color","answer":"Green"}],"text":"User answers:\n{…}"}]}
/// ```
/// - `delta`：进行中的一块接了一段——`run` 是这一次运行（一次 `agent_start` 到 `agent_end`）、`turn` 是 omp 自己数的
///   第几次模型请求、`block` 是回复里的第几块、`kind` 是正文还是思考。
/// - `rows`：omp 的会话管理器里新出现的记录，带 omp 自己的编号，字段原样（单个字段超长时截断，`cut` 列出被截的字段）。
///   AI 的记录带它对应的请求（探头按先后配上）；配不上就没有 `run` / `turn`。
/// - `tool_start`：一次工具调用开始跑（`intent` 是模型写的意图，`args` 是入参——摘要由词典算）。
/// - `tool_end`：这次调用返回了。`background` = 它是后台调用（task 一类）：调用返回了、事情还在跑。
/// - `tool_state`：后台调用的进度，`state` 是 omp 的 `details.async.state`（completed / failed）。
/// - `turn_done`：一次运行结束，`stop` 是 omp 给这一轮的结束原因（最后一条 AI 记录的 `stopReason`，原样；怎么认归词典）。
/// - `question`（09）：omp 开始问你一道题（`ask` 工具开跑，在它的原生框弹出之前一刻；这个事件比框早）。`id` 是这次调用的号
///   （确认卡的 `request_id` 就是它）；`args` 是 `ask` 的入参（表单在里面）；`t` 是探头见到它开始的时刻；表单太大带不上时
///   没有 `args`、带 `big`。提问还开着时每次心跳把它再报一遍（bridge 重启后卡自己回来），`id` / `t` 不变。
/// - `question_end`（09）：这道题在 omp 那头结束了（原生框一关就发）。`answers` 是 omp 这次收到的答案（每个有名字的控件一条：
///   `name` + `answer`，answer 是选项的文字、`Other: <文字>` 或填的文字）；`cancelled` = 没答就关了（在 Mac 上按 Esc、被打断）。
struct OmpLiveReport: Sendable, Equatable {
  var terminal: String?
  var pid: Int32?
  var sessionId: String
  var items: [OmpLiveItem]
}

enum OmpLiveItem: Sendable, Equatable {
  case delta(seq: Int64, run: String, turn: Int, block: Int, kind: LiveBlockKind, text: String)
  case rows(seq: Int64, rows: [OmpLandedEntry])
  case toolStart(seq: Int64, id: String, name: String, intent: String?, args: HcJSON?)
  case toolEnd(seq: Int64, id: String, name: String, background: Bool)
  case toolState(seq: Int64, id: String, name: String, state: String)
  case turnDone(seq: Int64, stop: String)
  case question(seq: Int64, id: String, args: HcJSON?, at: Int64?, big: Bool)
  case questionEnd(seq: Int64, id: String, cancelled: Bool, answers: [OmpQuestionAnswer])

  var seq: Int64 {
    switch self {
    case .delta(let seq, _, _, _, _, _): return seq
    case .rows(let seq, _): return seq
    case .toolStart(let seq, _, _, _, _): return seq
    case .toolEnd(let seq, _, _, _): return seq
    case .toolState(let seq, _, _, _): return seq
    case .turnDone(let seq, _): return seq
    case .question(let seq, _, _, _, _): return seq
    case .questionEnd(let seq, _, _, _): return seq
    }
  }
}

/// omp 这次提问收到的答案里，一个有名字的控件的（`answerText`：选项的文字、`Other: <文字>` 或填的文字）。
struct OmpQuestionAnswer: Sendable, Equatable {
  var name: String
  var answer: String
}

/// 一条刚落盘的 omp 记录：`step` 是它对应的模型请求（AI 的记录才有；配不上为 nil）。
struct OmpLandedEntry: Sendable, Equatable {
  var step: LiveStep?
  var entry: [String: HcJSON]
  /// 探头截短（或整条瘦身）过的那几处；空 = 原样。完整内容在会话文件里。
  var cut: [String] = []

  init(step: LiveStep? = nil, entry: [String: HcJSON], cut: [String] = []) {
    self.step = step
    self.entry = entry
    self.cut = cut
  }
}

extension OmpLiveReport {

  /// 信封认得、且至少有一条认得的条目才给出对象；版本不对、事件不是 live、没有会话号 → nil（调用方按认不出回）。
  /// 认不出的条目跳过（新探头多报了一种、旧 bridge 不认的那条丢掉就是，别的照收）。
  static func parse(_ json: HcJSON) -> OmpLiveReport? {
    guard let envelope = OmpEnvelope.parse(json, ev: "live") else { return nil }
    let items = (envelope.fields["items"]?.array ?? []).compactMap(Self.parse(item:))
    guard !items.isEmpty else { return nil }
    return OmpLiveReport(
      terminal: envelope.terminal, pid: envelope.pid, sessionId: envelope.sessionId, items: items)
  }

  private static func parse(item: HcJSON) -> OmpLiveItem? {
    guard let item = item.object, let seq = item["seq"]?.int64, let ev = item["ev"]?.string else { return nil }
    let id = item["id"]?.string.flatMap { $0.isEmpty ? nil : $0 }
    switch ev {
    case "delta":
      guard let run = item["run"]?.string, !run.isEmpty, let turn = item["turn"]?.intValue,
        let block = item["block"]?.intValue, block >= 0,
        let kind = item["kind"]?.string.flatMap(LiveBlockKind.init(rawValue:)), kind != .tool,
        let text = item["text"]?.string
      else { return nil }
      return .delta(seq: seq, run: run, turn: turn, block: block, kind: kind, text: text)
    case "rows":
      guard let rows = item["rows"]?.array, !rows.isEmpty else { return nil }
      let landed = rows.compactMap(Self.parse(landed:))
      return landed.isEmpty ? nil : .rows(seq: seq, rows: landed)
    case "tool_start":
      guard let id, let name = item["name"]?.string else { return nil }
      return .toolStart(seq: seq, id: id, name: name, intent: item["intent"]?.string, args: item["args"])
    case "tool_end":
      guard let id, let name = item["name"]?.string else { return nil }
      return .toolEnd(seq: seq, id: id, name: name, background: item["background"]?.bool == true)
    case "tool_state":
      guard let id, let state = item["state"]?.string else { return nil }
      return .toolState(seq: seq, id: id, name: item["name"]?.string ?? "", state: state)
    case "turn_done":
      return .turnDone(seq: seq, stop: item["stop"]?.string ?? "")
    case "question":
      guard let id else { return nil }
      return .question(seq: seq, id: id, args: item["args"], at: item["t"]?.int64, big: item["big"]?.bool == true)
    case "question_end":
      guard let id else { return nil }
      let answers = (item["answers"]?.array ?? []).compactMap { answer -> OmpQuestionAnswer? in
        guard let name = answer["name"]?.string, let text = answer["answer"]?.string else { return nil }
        return OmpQuestionAnswer(name: name, answer: text)
      }
      return .questionEnd(seq: seq, id: id, cancelled: item["cancelled"]?.bool == true, answers: answers)
    default:
      return nil
    }
  }

  private static func parse(landed: HcJSON) -> OmpLandedEntry? {
    guard let landed = landed.object, let entry = landed["entry"]?.object else { return nil }
    var step: LiveStep?
    if let run = landed["run"]?.string, let turn = landed["turn"]?.intValue { step = LiveStep(turn: run, index: turn) }
    return OmpLandedEntry(
      step: step, entry: entry, cut: (landed["cut"]?.array ?? []).compactMap(\.string))
  }
}
