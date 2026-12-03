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

/// 进行中的块的种类：助手的正文与思考（按请求与块下标认）、你发的一句话（按 Mods 给的输入编号认，05 票）、
/// 一次工具调用（按调用号认，06 票）。
public enum ModsBlockKind: String, Sendable, Equatable {
  case text
  case thinking
  case userInput = "user_input"
  case tool
}

/// 一块进行中的内容是哪一块：助手回复里「哪次请求的第几块」、「Mods 给的第几句输入」，或「哪一次工具调用」
/// （`tool_use_id`：REPL 层里是 `repl_…`，直接调用时是 `toolu_…`）。
public enum ModsBlockKey: Sendable, Hashable {
  case response(step: ModsStep, block: Int)
  case prompt(String)
  case tool(String)

  /// 助手回复里的块属于哪次请求；用户输入没有。
  var step: ModsStep? {
    if case .response(let step, _) = self { return step }
    return nil
  }
}

/// Mods 手上一块进行中的内容和它到目前为止的全文。hello 带着它们（04 票；05 票起也带还在等落盘的用户输入）。
public struct ModsLiveBlock: Sendable, Hashable {
  public var key: ModsBlockKey
  public var kind: ModsBlockKind
  public var text: String
  /// 工具块：真正的工具名与一句话说明（与历史同一套规则从入参算出）；别的块为空。
  public var toolName = ""
  public var summary = ""

  public init(step: ModsStep, block: Int, kind: ModsBlockKind, text: String) {
    self.key = .response(step: step, block: block)
    self.kind = kind
    self.text = text
  }

  /// 一句还在等落盘的用户输入。
  public init(prompt: String, text: String) {
    self.key = .prompt(prompt)
    self.kind = .userInput
    self.text = text
  }

  /// 一次还在跑的工具调用（06 票）。
  public init(tool id: String, name: String, summary: String) {
    self.key = .tool(id)
    self.kind = .tool
    self.text = ""
    self.toolName = name
    self.summary = summary
  }
}

/// Mods 原样转发的一行会话记录（message-model 03）：`session.append` 事件的门、来源、行编号与请求形态的
/// `message`，只做过机械处理（图片块的 `data` 省略、超长文字截断，都在 `clipped` 里标明）。不做任何挑选——
/// 这一行算什么、显不显示，全归投影层（`TranscriptProjection.apply(mods:)`）。
public struct ModsRow: Sendable, Equatable {
  /// 哪个门：prompt / response / tool-result / delivery / queue / command / notice
  public var door: String
  /// 事件的 `origin`（`kind`：composer / engine / unclassified…；助手行还有 `model`）；没带就是空的
  public var origin: [String: HcJSON]
  /// 行编号（除 queue 门外都与会话文件里那一行相同）；没带就是 nil
  public var uuid: String?
  /// 子代理的行带它；主会话没有
  public var agentId: String?
  /// 主会话非合成的 response 门带它（message-model 04）：所属的模型请求，投影层按它撤掉这一行所取代的进行中的块；
  /// 合成行（`<synthetic>`）、子代理行与其它门没有。
  public var step: ModsStep?
  /// 请求形态的一行：`type`、`role`、`content`（块数组或字符串），附件还有 `name`
  public var message: [String: HcJSON]
  /// Mods 的钟（上报信封的 `t`）：实时一侧的条目时间戳取它（文件那一侧取行的 `timestamp`，只用于显示）
  public var time: Date

  public init(
    door: String, origin: [String: HcJSON] = [:], uuid: String?, agentId: String? = nil,
    step: ModsStep? = nil, message: [String: HcJSON], time: Date = Date()
  ) {
    self.door = door
    self.origin = origin
    self.uuid = uuid
    self.agentId = agentId
    self.step = step
    self.message = message
    self.time = time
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
/// {"v":1,"ev":"prompt","sid":"…","term":"t1mv","t":…,"prompt":"<输入编号>","text":"你发的原文"}
/// {"v":1,"ev":"append","sid":"…","term":"t1mv","t":…,"prompts":["<输入编号>"],"uuid":"<行 uuid>","message":{"type":"user","role":"user","content":[{"type":"text","text":"…"}]}}
/// {"v":1,"ev":"turn_done","sid":"…","term":"t1mv","t":…,"aborted":false,"prompts":["<输入编号>"]}
/// {"v":1,"ev":"tool","sid":"…","term":"t1mv","t":…,"tool":{"id":"<tool_use_id>","name":"Bash","input":{…截断过…}}}
/// {"v":1,"ev":"append","sid":"…","term":"t1mv","t":…,"synthetic":true,"uuid":"<行 uuid>","message":{"type":"assistant","content":[{"type":"tool_use",…}]}}
/// ```
/// - `sid` 必填；`term` 是 Mods 所在 hc 终端的 `HC_TERMINAL_ID`（读不到不带）；`t` 是 Mods 的钟（毫秒）；
///   `agentId` 有值 = 子代理的上报（带着主会话号），bridge 丢掉。
/// - `hello`：Mods 为这条会话报到。会话启动时报一次，之后定期报（心跳），任何一次上报失败之后的第一次成功
///   也先报一声（04 票：bridge 重启后靠它重新认出已经开着的会话）。`plugin` = 「名字@版本」，只进日志。
///   `blocks`（可省略 = 没有）= Mods 手上进行中的各块的**全文**，bridge 按这个集合对齐自己手上的：有块认不出
///   就整条认不出。
/// - `delta`：一段正文（`kind = text`）或思考（`thinking`），接在 `step` 这一请求第 `block` 块的后面。
///   `block` 是响应里内容块的下标（有思考块时正文是 1）。思考片段可以是空串（Opus 5.5 / Sonnet 5.5 实测，05 票）。
/// - `prompt`（05 票）：你发的一句话（`prompt.submit` 的原文；手机上发的经 hc 敲进终端，与 Mac 上敲的同一条路），
///   `prompt` = Mods 给它的编号（这条会话里唯一）。`queued`（Mods 0.7.0 起，可省略 = false）= 事件带着那一轮的
///   turnId——回复进行中说的（新路出「等待中」占位，message-model 05）。比那一行用户记录的落盘早约 120–250 毫秒；回复进行中发的
///   （排队）要等这一轮结束才落盘。以 `/` 开头的命令 Mods 不报。hello 的 `blocks` 里它是
///   `{"kind":"user_input","prompt":"<编号>","text":"…"}`。
/// - `append`：一行助手记录存进会话之前（会话文件要晚 0.1–8.7 秒才真写出它）。`message` 是事件原样给的
///   「请求携带的形态」——**没有 `id`**，同一请求的各行靠 `step` 归到一条消息。
///   用户记录（`message.type = user`，`prompt` 门，05 票）不带 `step`，带 `prompts` = 它落的是哪几句输入；
///   `content` 是块数组（文件里是字符串）。
/// - `tool`（06 票）：一次工具调用开始执行（Mods 的 `tool.call`）。`name` 是真正的工具名——用户环境里模型调的是
///   REPL 外壳，里面的每次调用各报一条；同一个调用号可能报好几次（REPL 读超长输出时连着十几次 Read，实测），
///   只算一次。`input` 是 Mods 截断过的入参（每个字符串字段至多 1000 字；往下至多 3 层，更深的值成 null；数组与对象
///   各至多 20 项，多出的丢掉），bridge 拿它按历史同一套规则算一句话说明。
///   hello 的 `blocks` 里它是 `{"kind":"tool","tool":{…同上…}}`。
/// - `append` 的工具行（06 票）：助手记录里可以有 `tool_use` 块（入参截断过）；用户记录可以是工具结果
///   （`tool_result` 块，结果截断到至多 2000 字，`prompts` 为空数组——它不落任何一句输入）。引擎补写的「合成行」（REPL 层里真正的工具调用，
///   落盘时 `origin.model` 是 `<synthetic>`）带 `"synthetic": true`、不带 `step`：它在文件里自成一条消息。
/// - `turn_done`：这一轮结束（含被打断，`aborted = true`）。`prompts`（可省略 = 没有）= Mods 手上还在等落盘的
///   用户输入（这一轮里排队的那几句）：它们的块留着，别的进行中的块都撤。
/// - `row`（message-model 03）：一行会话记录存进去之前，原样转发——
///   `{"v":1,"ev":"row","sid":…,"term":…,"t":…,"agentId":null,"door":"response","origin":{"kind":"…","model":"…"},"uuid":"<行 uuid>","message":{…请求形态…},"clipped":[{"path":"content.0.text","length":123456}]}`。
///   Mods 用一个 `session.append` 钩子的数组门订 prompt / response / tool-result / delivery / queue / command / notice
///   七个门，不挑行（子代理的行也报，带 `agentId`）。机械处理：图片块的 `data` 省略（`source` 里留 `media_type`，
///   加 `omitted: true` 与原长度 `length`——图片块自己就带着这个标明），字符串超过 Mods 的上限（65536 字）截断；两者都列进
///   `clipped`（`[{path, length, omitted?}]`，给排查看的，bridge 不读、不参与投影）。截断过的超长正文实时显示截断版、重开显示全文
///   （一致性的已知例外，真实回复远小于上限）。
///   旧路的 `append` / `prompt` / `tool` 等照旧另报，09 删旧路时一起删。
/// - `commands`：这条会话此刻的斜杠命令清单（手机 `/` 面板的数据源，2026-12-03 起不再扫磁盘）——
///   `{"v":1,"ev":"commands","sid":…,"term":…,"t":…,"commands":[{"name":"compact","description":"…","source":"builtin"}]}`。
///   Mods `$.command.list()` 的原样顺序与条目（`source` = builtin / plugin / user / mcp），每条说明至多 400 字。Mods 在会话启动、
///   换会话、bridge 换地址、清单内容变了时各报一次；bridge 整份替换这份状态的清单，只给 `CommandsService.List` 读，不发给任何流。
/// 同一会话的上报由 Mods 串行发出、按它看到的顺序到达。
public struct ModsReport: Sendable, Equatable {

  public enum Event: Sendable, Equatable {
    /// Mods 为这条会话报到（会话启动、心跳、失败后的补报）。`plugin` = 「名字@版本」，只进日志；
    /// `blocks` = Mods 手上进行中的各块的全文。
    case hello(plugin: String?, blocks: [ModsLiveBlock])
    case delta(step: ModsStep, block: Int, kind: ModsBlockKind, text: String)
    /// 一行助手记录落盘。`step` = 它属于哪次请求（同一请求的各行归一条消息）；nil = 引擎补写的合成行，自成一条。
    case append(step: ModsStep?, uuid: String, message: [String: HcJSON])
    /// 一次工具调用开始执行（`id` = 调用号，`name` = 真正的工具名，`summary` = 按历史规则算的一句话说明）。
    case tool(id: String, name: String, summary: String)
    /// 你发的一句话（`prompt` = Mods 给的输入编号；`queued` = 事件带着那一轮的 turnId，回复进行中说的——message-model 05）。
    case prompt(id: String, text: String, queued: Bool = false)
    /// 一行用户记录落盘（`prompts` = 它落的是哪几句输入：通常一句，排队的几句被合成一行落盘时是几句）。
    case userAppend(prompts: [String], uuid: String, message: [String: HcJSON])
    /// 一轮结束；`waiting` = 还在等落盘的用户输入编号。
    case turnDone(aborted: Bool, waiting: [String] = [])
    /// 原样转发的一行会话记录（message-model 03，新路用；旧路不看它）。
    case row(ModsRow)
    /// 当前会话的斜杠命令清单（Mods `$.command.list()`，保留 Claude 原生顺序）。
    case commands([CatalogCommand])
    /// 账户的限额窗口（session-info 03）：账户级、不属于哪条会话，分流进 `AccountUsageBoard`。
    case usage([UsageWindow])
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
    case .append(_, _, let message), .userAppend(_, _, let message):
      if let text = message["content"]?.string { return text.utf8.count }
      return (message["content"]?.array ?? []).reduce(0) {
        $0 + ($1["text"]?.string ?? $1["thinking"]?.string ?? "").utf8.count
      }
    case .prompt(_, let text, _): return text.utf8.count
    case .tool(_, let name, let summary): return name.utf8.count + summary.utf8.count
    case .turnDone: return 0
    case .row(let row): return HcJSON.object(row.message).encoded().count
    case .commands(let items):
      return items.reduce(0) { $0 + $1.name.utf8.count + $1.description.utf8.count }
    // 粗估：每个窗口约 kind 十来字节 + 两个数，按 32 字节计
    case .usage(let windows): return windows.count * 32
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
        let kind = envelope["kind"]?.string.flatMap(ModsBlockKind.init(rawValue:)), kind != .tool,
        let text = envelope["text"]?.string
      else { return nil }
      event = .delta(step: step, block: block, kind: kind, text: text)
    case "append":
      guard
        let uuid = envelope["uuid"]?.string, !uuid.isEmpty,
        let message = envelope["message"]?.object
      else { return nil }
      if message["type"]?.string == "user" {
        guard let prompts = ids(envelope["prompts"]) else { return nil }
        event = .userAppend(prompts: prompts, uuid: uuid, message: message)
      } else if envelope["synthetic"]?.bool == true {
        event = .append(step: nil, uuid: uuid, message: message)
      } else {
        guard let step = envelope["step"].flatMap(step) else { return nil }
        event = .append(step: step, uuid: uuid, message: message)
      }
    case "tool":
      guard let call = envelope["tool"].flatMap(toolCall) else { return nil }
      event = .tool(id: call.id, name: call.name, summary: call.summary)
    case "prompt":
      guard
        let id = envelope["prompt"]?.string, !id.isEmpty,
        let text = envelope["text"]?.string
      else { return nil }
      event = .prompt(id: id, text: text, queued: envelope["queued"]?.bool ?? false)
    case "row":
      guard
        let door = envelope["door"]?.string, !door.isEmpty,
        let message = envelope["message"]?.object
      else { return nil }
      let rowStep: ModsStep?
      if let rawStep = envelope["step"], rawStep != .null {
        guard let parsed = step(rawStep) else { return nil }
        rowStep = parsed
      } else {
        rowStep = nil
      }
      event = .row(ModsRow(
        door: door, origin: envelope["origin"]?.object ?? [:],
        uuid: envelope["uuid"]?.string.flatMap { $0.isEmpty ? nil : $0 },
        agentId: envelope["agentId"]?.string.flatMap { $0.isEmpty ? nil : $0 },
        step: rowStep,
        message: message,
        time: envelope["t"]?.double.map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date()))
    case "turn_done":
      // 有一个编号认不出就整条认不出：宁可这一轮的块都留到下一次心跳对齐，也不按残缺的集合去撤
      guard let waiting = ids(envelope["prompts"]) else { return nil }
      event = .turnDone(aborted: envelope["aborted"]?.bool ?? false, waiting: waiting)
    case "commands":
      guard let list = envelope["commands"]?.array else { return nil }
      var parsed: [CatalogCommand] = []
      parsed.reserveCapacity(list.count)
      for item in list {
        guard let name = item["name"]?.string, !name.isEmpty else { return nil }
        let description = item["description"]?.string ?? ""
        let scope = item["source"]?.string.flatMap { $0.isEmpty ? nil : $0 }
        parsed.append(CatalogCommand(name: name, description: description, scope: scope))
      }
      event = .commands(parsed)
    case "usage":
      // 有一项认不出就整条认不出：宁可等下一次测量，也不拿残缺的窗口去盖手上那份
      guard let list = envelope["limits"]?.array else { return nil }
      var windows: [UsageWindow] = []
      for item in list {
        guard let window = usageWindow(item) else { return nil }
        windows.append(window)
      }
      event = .usage(windows)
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

  /// `{kind, percentUsed, resetsAt?}`：`resetsAt` 是 ISO 8601（带不带毫秒都认），给了却认不出算整项认不出。
  private static func usageWindow(_ json: HcJSON) -> UsageWindow? {
    guard
      let kind = json["kind"]?.string, !kind.isEmpty,
      let percent = json["percentUsed"]?.double
    else { return nil }
    var resetsAt: Date?
    if let raw = json["resetsAt"], raw != .null {
      guard let text = raw.string, let date = parseISODate(text) else { return nil }
      resetsAt = date
    }
    return UsageWindow(kind: kind, percentUsed: percent, resetsAt: resetsAt)
  }

  private static let isoWithFraction = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
  private static let isoPlain = Date.ISO8601FormatStyle()

  /// 引擎给的 resetsAt 带不带毫秒都收（值类型的 FormatStyle，可静态共用）。
  private static func parseISODate(_ text: String) -> Date? {
    (try? isoWithFraction.parse(text)) ?? (try? isoPlain.parse(text))
  }

  private static func step(_ json: HcJSON) -> ModsStep? {
    guard
      let turn = json["turn"]?.string, !turn.isEmpty,
      let index = json["index"]?.int64, index >= 0
    else { return nil }
    return ModsStep(turn: turn, index: Int(index))
  }

  /// 输入编号的列表（可省略 = 没有）；有一个认不出就整条认不出（nil）。
  private static func ids(_ json: HcJSON?) -> [String]? {
    guard let json else { return [] }
    guard let list = json.array else { return nil }
    var ids: [String] = []
    for item in list {
      guard let id = item.string, !id.isEmpty else { return nil }
      ids.append(id)
    }
    return ids
  }

  /// tool 上报与 hello 里的工具块共用：调用号、工具名都得有；入参缺省按空对象算。
  private static func toolCall(_ json: HcJSON) -> (id: String, name: String, summary: String)? {
    guard
      let id = json["id"]?.string, !id.isEmpty,
      let name = json["name"]?.string, !name.isEmpty
    else { return nil }
    return (id, name, toolSummary(name: name, input: json["input"]))
  }

  private static func liveBlock(_ json: HcJSON) -> ModsLiveBlock? {
    if json["kind"]?.string == ModsBlockKind.tool.rawValue {
      guard let call = json["tool"].flatMap(toolCall) else { return nil }
      return ModsLiveBlock(tool: call.id, name: call.name, summary: call.summary)
    }
    if json["kind"]?.string == ModsBlockKind.userInput.rawValue {
      guard let id = json["prompt"]?.string, !id.isEmpty, let text = json["text"]?.string else { return nil }
      return ModsLiveBlock(prompt: id, text: text)
    }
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