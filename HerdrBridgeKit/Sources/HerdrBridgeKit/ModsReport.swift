import Foundation

// 线上名字：Mods 上报里的请求号与块的种类就是实时侧中立事件的那两种（`LiveStep` / `LiveBlockKind`，NeutralEvent.swift）。
// 解析与测试注入口按线上格式用旧名。
public typealias ModsStep = LiveStep
public typealias ModsBlockKind = LiveBlockKind

/// Mods 手上一块进行中的内容和它到目前为止的全文。hello 带着它们（04 票）。
public struct ModsLiveBlock: Sendable, Hashable {
  /// 哪一块：助手回复里「哪次请求的第几块」（`tool_use_id`：REPL 层里是 `repl_…`，直接调用时是 `toolu_…`），或哪一次工具调用。
  public var key: LiveBlockKey
  public var kind: ModsBlockKind
  public var text: String
  /// 工具块：真正的工具名与一句话说明（与历史同一套规则从入参算出）；别的块为空。
  public var toolName = ""
  public var summary = ""
  /// 子代理的块带它（Mods 0.11.0 起照报，显不显示归投影层）；主会话与 0.10.0 的 Mods 没有。
  public var agentId: String?

  public init(step: ModsStep, block: Int, kind: ModsBlockKind, text: String, agentId: String? = nil) {
    self.key = .response(step: step, block: block)
    self.kind = kind
    self.text = text
    self.agentId = agentId
  }

  /// 一次还在跑的工具调用（06 票）。
  public init(tool id: String, name: String, summary: String, agentId: String? = nil) {
    self.key = .tool(id)
    self.kind = .tool
    self.text = ""
    self.toolName = name
    self.summary = summary
    self.agentId = agentId
  }
}

/// Mods 原样转发的一行会话记录（message-model 03）：`session.append` 事件的门、来源、行编号与请求形态的
/// `message`，只做过机械处理（图片块的 `data` 省略、超长文字截断，都在 `clipped` 里标明）。不做任何挑选——
/// 这一行算什么、显不显示，全归 Claude 词典的实时侧（`ClaudeRowDictionary.events(from:)`）。
public struct ModsRow: Sendable, Equatable {
  /// 哪个门：prompt / response / tool-result / delivery / queue / command / notice
  public var door: String
  /// 事件的 `origin`（`kind`：composer / engine / unclassified…；助手行还有 `model`）；没带就是空的
  public var origin: [String: HcJSON]
  /// 行编号（除 queue 门外都与会话文件里那一行相同）；没带就是 nil
  public var uuid: String?
  /// 子代理的行带它；主会话没有
  public var agentId: String?
  /// 主会话回复行所在那一轮的 effort，与会话记录同一口径（请求没带就没有）
  public var effort: String?
  /// 主会话非合成的 response 门带它（message-model 04）：所属的模型请求，投影层按它撤掉这一行所取代的进行中的块；
  /// 合成行（`<synthetic>`）、子代理行与其它门没有。
  public var step: ModsStep?
  /// 请求形态的一行：`type`、`role`、`content`（块数组或字符串），附件还有 `name`
  public var message: [String: HcJSON]
  /// Mods 的钟（上报信封的 `t`）：实时一侧的条目时间戳取它（文件那一侧取行的 `timestamp`，只用于显示）
  public var time: Date

  public init(
    door: String, origin: [String: HcJSON] = [:], uuid: String?, agentId: String? = nil,
    step: ModsStep? = nil, message: [String: HcJSON], time: Date = Date(), effort: String? = nil
  ) {
    self.door = door
    self.origin = origin
    self.uuid = uuid
    self.agentId = agentId
    self.effort = effort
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
/// {"v":1,"ev":"hello","sid":"…","term":"t1mv","t":…,"plugin":{"name":"herdr-chat-bridge","version":"0.11.0"},"blocks":[{"step":{"turn":"<turnId>","index":0},"block":1,"kind":"text","agentId":null,"text":"到目前为止的全文"}]}
/// {"v":1,"ev":"delta","sid":"…","term":"t1mv","t":…,"agentId":null,"step":{"turn":"<turnId>","index":0},"block":1,"kind":"text","text":"你"}
/// {"v":1,"ev":"prompt","sid":"…","term":"t1mv","t":…,"agentId":null,"text":"输入的原文","queued":false}
/// {"v":1,"ev":"turn_done","sid":"…","term":"t1mv","t":…,"aborted":false}
/// {"v":1,"ev":"tool","sid":"…","term":"t1mv","t":…,"agentId":null,"tool":{"id":"<tool_use_id>","name":"Bash","input":{…截断过…}}}
/// ```
/// - `sid` 必填；`term` 是 Mods 所在 hc 终端的 `HC_TERMINAL_ID`（读不到不带）；`t` 是 Mods 的钟（毫秒）；
///   `agentId` 有值 = 子代理的上报（带着主会话号）。Mods 0.11.0 起不做语义过滤（message-model 09）：子代理的
///   `delta` / `tool` / `prompt` / `row` 照报、带它，实时会话台原样转交，显不显示归投影层；缺省或 null = 主会话
///   （0.10.0 的 Mods 只给主会话报这几种，不带 `agentId` 也照旧当主会话）。`hello` / `turn_done` / `commands` / `usage`
///   只有主会话发，信封带 `agentId` 的实时会话台不收。
/// - `hello`：Mods 为这条会话报到。会话启动时报一次，之后定期报（心跳），任何一次上报失败之后的第一次成功
///   也先报一声（04 票：bridge 重启后靠它重新认出已经开着的会话）。`plugin` = 「名字@版本」，进日志；
///   其中的版本还用来判这条会话的 Mods 与 bridge 配不配套（实时会话台，mods-outdated）。
///   `blocks`（可省略 = 没有）= Mods 手上进行中的各块的**全文**，bridge 按这个集合对齐自己手上的：有块认不出
///   就整条认不出。每块带 `agentId`（0.11.0 起；子代理的块有值，缺省或 null = 主会话）。
///   `model` = `{"id":"claude-opus-5-6","at":<毫秒>}`、`effort` = `{"level":"high","model":"claude-opus-5-6","at":<毫秒>}`
///   （Mods 0.12.0，可省略）：Claude 此刻用的模型与 effort 和 Mods 看到它的时刻，换了就立刻再报一声 `hello`。
///   `effortLock` = `"low"`（Mods 0.14.0，可省略）：这个进程设了 `CLAUDE_CODE_EFFORT_LEVEL`。
/// - `delta`：一段正文（`kind = text`）或思考（`thinking`），接在 `step` 这一请求第 `block` 块的后面。
///   `block` 是响应里内容块的下标（有思考块时正文是 1）。思考片段可以是空串（Opus 5.5 / Sonnet 5.5 实测，05 票）。
/// - `prompt`（05 票）：你发的一句话（`prompt.submit` 的原文；手机上发的经 hc 敲进终端，与 Mac 上敲的同一条路）。
///   `queued`（Mods 0.7.0 起，可省略 = false）= 事件带着那一轮的 turnId——回复进行中说的（投影层出「等待中」占位，
///   message-model 05）。0.11.0 起以 `/` 开头的命令、任务通知、子代理的输入也照报（只有空白输入不报）——是不是你说的话
///   归投影层判断；0.10.0 及更早的 Mods 不报命令与子代理的输入。0.9.0 及更早的 Mods 还带 `prompt`（输入编号），不再读。
/// - `tool`（06 票）：一次工具调用开始执行（Mods 的 `tool.call`；0.11.0 起含子代理的）。`name` 是真正的工具名——用户环境里模型调的是
///   REPL 外壳，里面的每次调用各报一条；同一个调用号可能报好几次（REPL 读超长输出时连着十几次 Read，实测），
///   只算一次。`input` 是 Mods 截断过的入参（每个字符串字段至多 1000 字；往下至多 3 层，更深的值成 null；数组与对象
///   各至多 20 项，多出的丢掉），bridge 拿它按历史同一套规则算一句话说明。
///   hello 的 `blocks` 里它是 `{"kind":"tool","agentId":null,"tool":{…同上…}}`。
/// - `turn_done`：这一轮结束（含被打断，`aborted = true`）。
/// - 旧路的 `append`（逐类行落盘）与 hello 里的 `user_input` 块随 message-model 09 删除：0.9.0 及更早的 Mods 还会报，
///   `append` 认不出（422），`user_input` 块跳过——已开着的会话 `/reload-plugins` 换上新版 Mods 即止。
/// - `row`（message-model 03）：一行会话记录存进去之前，原样转发——
///   `{"v":1,"ev":"row","sid":…,"term":…,"t":…,"agentId":null,"door":"response","origin":{"kind":"…","model":"…"},"uuid":"<行 uuid>","message":{…请求形态…},"clipped":[{"path":"content.0.text","length":123456}]}`。
///   Mods 用一个 `session.append` 钩子的数组门订 prompt / response / tool-result / delivery / queue / command / notice
///   七个门，不挑行（子代理的行也报，带 `agentId`）。机械处理：图片块的 `data` 省略（`source` 里留 `media_type`，
///   加 `omitted: true` 与原长度 `length`——图片块自己就带着这个标明），字符串超过 Mods 的上限（65536 字）截断；两者都列进
///   `clipped`（`[{path, length, omitted?}]`，给排查看的，bridge 不读、不参与投影）。截断过的超长正文实时显示截断版、重开显示全文
///   （一致性的已知例外，真实回复远小于上限）。
///   主会话回复行另带 `effort`（0.12.0 起；0.15.0 起是这一轮开始时的值、与会话记录一致，取自本轮第一次 `turn.step`；子代理、合成行、别的门没有），切换提示行用。
/// - `commands`：这条会话此刻的斜杠命令清单（手机 `/` 面板的数据源，2026-12-03 起不再扫磁盘）——
///   `{"v":1,"ev":"commands","sid":…,"term":…,"t":…,"commands":[{"name":"compact","description":"…","source":"builtin"}]}`。
///   Mods `$.command.list()` 的原样顺序与条目（`source` = builtin / plugin / user / mcp），每条说明至多 400 字。Mods 在会话启动、
///   换会话、bridge 换地址、清单内容变了时各报一次；bridge 整份替换这份状态的清单，只给 `CommandsService.List` 读，不发给任何流。
/// 同一会话的上报由 Mods 串行发出、按它看到的顺序到达。
public struct ModsReport: Sendable, Equatable {

  public enum Event: Sendable, Equatable {
    /// Mods 为这条会话报到（会话启动、心跳、失败后的补报）。`plugin` = 「名字@版本」（进日志；版本还用来判这条会话的
    /// Mods 与 bridge 配不配套）；`blocks` = Mods 手上进行中的各块的全文。
    case hello(plugin: String?, blocks: [ModsLiveBlock])
    case delta(step: ModsStep, block: Int, kind: ModsBlockKind, text: String)
    /// 一次工具调用开始执行（`id` = 调用号，`name` = 真正的工具名，`summary` = 按历史规则算的一句话说明）。
    case tool(id: String, name: String, summary: String)
    /// 你发的一句话（`queued` = 事件带着那一轮的 turnId，回复进行中说的——message-model 05）。
    case prompt(text: String, queued: Bool = false)
    /// 一轮结束（含被打断）。
    case turnDone(aborted: Bool)
    /// 原样转发的一行会话记录（message-model 03）。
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
  /// 报到带来的当前模型与 effort（model-effort-picker 01）；别的事件、旧版 Mods 没有。
  public var facts: ModelFacts?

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

  /// 这份上报大概占多少字节（暂存区的上限按它算）：正文片段按文本长度，原样转发的行按编码后的长度。
  var sizeEstimate: Int {
    switch event {
    case .delta(_, _, _, let text): return text.utf8.count
    case .hello(_, let blocks): return blocks.reduce(0) { $0 + $1.text.utf8.count }
    case .prompt(let text, _): return text.utf8.count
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
        // 0.9.0 及更早的 Mods 还交代还没落盘的输入（user_input）：占位改由投影层出，跳过
        if item["kind"]?.string == "user_input" { continue }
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
    case "tool":
      guard let call = envelope["tool"].flatMap(toolCall) else { return nil }
      event = .tool(id: call.id, name: call.name, summary: call.summary)
    case "prompt":
      guard let text = envelope["text"]?.string else { return nil }
      event = .prompt(text: text, queued: envelope["queued"]?.bool ?? false)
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
        time: envelope["t"]?.double.map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date(),
        effort: envelope["effort"]?.string.flatMap { $0.isEmpty ? nil : $0 }))
    case "turn_done":
      event = .turnDone(aborted: envelope["aborted"]?.bool ?? false)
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
    var report = ModsReport(
      sessionId: sid,
      terminal: envelope["term"]?.string.flatMap { $0.isEmpty ? nil : $0 },
      agentId: envelope["agentId"]?.string.flatMap { $0.isEmpty ? nil : $0 },
      time: envelope["t"]?.double.map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date(),
      event: event
    )
    if ev == "hello" { report.facts = ModelFacts.parse(envelope) }
    return report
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

  /// tool 上报与 hello 里的工具块共用：调用号、工具名都得有；入参缺省按空对象算。
  private static func toolCall(_ json: HcJSON) -> (id: String, name: String, summary: String)? {
    guard
      let id = json["id"]?.string, !id.isEmpty,
      let name = json["name"]?.string, !name.isEmpty
    else { return nil }
    return (id, name, toolSummary(name: name, input: json["input"]))
  }

  private static func liveBlock(_ json: HcJSON) -> ModsLiveBlock? {
    let agentId = json["agentId"]?.string.flatMap { $0.isEmpty ? nil : $0 }
    if json["kind"]?.string == ModsBlockKind.tool.rawValue {
      guard let call = json["tool"].flatMap(toolCall) else { return nil }
      return ModsLiveBlock(tool: call.id, name: call.name, summary: call.summary, agentId: agentId)
    }
    guard
      let step = json["step"].flatMap(step),
      let block = json["block"]?.intValue, block >= 0,
      let kind = json["kind"]?.string.flatMap(ModsBlockKind.init(rawValue:)),
      let text = json["text"]?.string
    else { return nil }
    return ModsLiveBlock(step: step, block: block, kind: kind, text: text, agentId: agentId)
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