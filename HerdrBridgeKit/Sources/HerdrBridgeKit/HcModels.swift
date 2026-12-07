import Foundation

/// hc 协议 JSON 值（事件 data 是随类型变化的任意形状，测试也用字面量直接拼）。
/// 对应 bun 版的 `unknown` + zod 局部解析：先整体拿到 JSON 值，再按需取字段。
public enum HcJSON: Sendable, Equatable {
  case null
  case bool(Bool)
  case number(Double)
  case string(String)
  case array([HcJSON])
  case object([String: HcJSON])

  /// 从 Encodable 值构造（测试里把 HcTerminal 塞进事件 data 用）。
  public init(encoding value: some Encodable) {
    if let data = try? JSONEncoder().encode(value), let parsed = HcJSON.parse(data) {
      self = parsed
    } else {
      self = .null
    }
  }

  public static func parse(_ data: Data) -> HcJSON? {
    // JSONSerialization 返回的是自动释放对象：整棵解析树挂在当前线程的延迟释放队列里，直到线程
    // 让出才放。整读一个大文件的循环不让出线程（2026-11-28 真机：203MB 会话读一轮留 180MB、
    // 两分半 5.4GB——那时是跟随器在循环），所以返回前就地放掉——留下的 HcJSON 自己持有字符串，
    // 不靠这棵树活着。
    autoreleasepool {
      guard let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
      return HcJSON(any: obj)
    }
  }

  init(any: Any) {
    switch any {
    case is NSNull: self = .null
    case let n as NSNumber:
      // bool 在 JSONSerialization 里也是 NSNumber，先用 ObjC 类型区分
      if CFGetTypeID(n) == CFBooleanGetTypeID() { self = .bool(n.boolValue) } else { self = .number(n.doubleValue) }
    case let s as String: self = .string(s)
    case let a as [Any]: self = .array(a.map(HcJSON.init(any:)))
    case let o as [String: Any]: self = .object(o.mapValues(HcJSON.init(any:)))
    default: self = .null
    }
  }

  public var object: [String: HcJSON]? {
    if case .object(let o) = self { return o }
    return nil
  }

  public var array: [HcJSON]? {
    if case .array(let a) = self { return a }
    return nil
  }

  public var string: String? {
    if case .string(let s) = self { return s }
    return nil
  }

  public var bool: Bool? {
    if case .bool(let b) = self { return b }
    return nil
  }

  /// 整数值（浮点但积分为整的也算；status_ms 这类大数在 Double 精度内）。
  public var int64: Int64? {
    switch self {
    case .number(let d):
      let t = d.rounded(.towardZero)
      return t == d ? Int64(exactly: t) : nil
    default: return nil
    }
  }

  public var double: Double? {
    if case .number(let d) = self { return d }
    return nil
  }

  /// 整数，数字或数字串都认（TaskUpdate 的 taskId 实测是字符串 "3"）。
  public var intValue: Int? {
    switch self {
    case .number: return int64.flatMap { Int(exactly: $0) }
    case .string(let s): return Int(s.trimmingCharacters(in: .whitespaces))
    default: return nil
    }
  }

  public subscript(key: String) -> HcJSON? {
    object?[key]
  }

  /// 序列化回 NDJSON 行的载荷（不含换行）。
  public func encoded() -> Data {
    var out = ""
    append(to: &out)
    return Data(out.utf8)
  }

  private func append(to out: inout String) {
    switch self {
    case .null: out += "null"
    case .bool(let b): out += b ? "true" : "false"
    case .number(let d):
      if d.rounded() == d, abs(d) < 1e15 {
        out += String(format: "%.0f", d)
      } else {
        out += String(d)
      }
    case .string(let s):
      let data = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data("[]".utf8)
      let s2 = String(data: data, encoding: .utf8) ?? "[]"
      out += String(s2.dropFirst().dropLast())  // 借数组容器做字符串转义
    case .array(let a):
      out += "["
      for (i, v) in a.enumerated() {
        if i > 0 { out += "," }
        v.append(to: &out)
      }
      out += "]"
    case .object(let o):
      out += "{"
      for (i, k) in o.keys.sorted().enumerated() {
        if i > 0 { out += "," }
        let key = HcJSON.string(k)
        key.append(to: &out)
        out += ":"
        o[k]!.append(to: &out)
      }
      out += "}"
    }
  }
}

extension HcJSON:
  ExpressibleByNilLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
  ExpressibleByFloatLiteral, ExpressibleByStringLiteral, ExpressibleByArrayLiteral,
  ExpressibleByDictionaryLiteral
{
  public init(nilLiteral: ()) { self = .null }
  public init(booleanLiteral value: Bool) { self = .bool(value) }
  public init(integerLiteral value: Int64) { self = .number(Double(value)) }
  public init(floatLiteral value: Double) { self = .number(value) }
  public init(stringLiteral value: String) { self = .string(value) }
  public init(arrayLiteral elements: HcJSON...) { self = .array(elements) }
  public init(dictionaryLiteral elements: (String, HcJSON)...) {
    self = .object(Dictionary(elements, uniquingKeysWith: { _, last in last }))
  }
}

// MARK: - hc 协议类型子集

/// hc 字符串枚举的共同形状：已知值一一对应，未知值原样留在 `.unknown`
/// （hc 加新值不崩；判定处把 `.unknown` 一律视为「不可识别」）。
public protocol HcStringEnum: Sendable, Hashable, Codable {
  init(raw: String)
  var raw: String { get }
}

extension HcStringEnum {
  public init(from decoder: Decoder) throws {
    self.init(raw: try decoder.singleValueContainer().decode(String.self))
  }
  public func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(raw)
  }
}

/// agent 上报的状态（hc `status.state`），入口解析一次。
public enum HcAgentState: HcStringEnum {
  case idle, working, done, blocked, error
  case unknown(String)

  public init(raw: String) {
    switch raw {
    case "idle": self = .idle
    case "working": self = .working
    case "done": self = .done
    case "blocked": self = .blocked
    case "error": self = .error
    default: self = .unknown(raw)
    }
  }

  public var raw: String {
    switch self {
    case .idle: "idle"
    case .working: "working"
    case .done: "done"
    case .blocked: "blocked"
    case .error: "error"
    case .unknown(let raw): raw
    }
  }

  public var isRecognized: Bool {
    if case .unknown = self { return false }
    return true
  }
}

/// 终端生命周期（hc 终端 `state`），入口解析一次；未知值不算 live。
public enum HcTerminalState: HcStringEnum {
  case live, finished
  case unknown(String)

  public init(raw: String) {
    switch raw {
    case "live": self = .live
    case "finished": self = .finished
    default: self = .unknown(raw)
    }
  }

  public var raw: String {
    switch self {
    case .live: "live"
    case .finished: "finished"
    case .unknown(let raw): raw
    }
  }
}

/// agent 上报状态（实测形状：{app, state, msg?, kind?}）。
public struct HcStatus: Sendable, Equatable, Codable {
  public var app: String
  public var state: HcAgentState
  public var msg: String?
  /// blocked 时等的是哪一类（agent-adapters 09；omp 经 OSC 7501 报，实测 `permission` = 审批、`question` = 提问）。
  /// 没有 = 这个 agent 不分（不是 blocked，或它不报这一项）。
  public var kind: String?

  public init(app: String, state: HcAgentState, msg: String? = nil, kind: String? = nil) {
    self.app = app
    self.state = state
    self.msg = msg
    self.kind = kind
  }

  init?(json: HcJSON) {
    guard let app = json["app"]?.string, let state = json["state"]?.string else { return nil }
    self.init(app: app, state: HcAgentState(raw: state), msg: json["msg"]?.string, kind: json["kind"]?.string)
  }
}

/// 前台进程（实测形状：{argv, cwd, name, pid}，字段都可空）。
public struct HcForeground: Sendable, Equatable, Codable {
  public var argv: [String]?
  public var cwd: String?
  public var name: String?
  public var pid: Int32?

  public init(argv: [String]? = nil, cwd: String? = nil, name: String? = nil, pid: Int32? = nil) {
    self.argv = argv
    self.cwd = cwd
    self.name = name
    self.pid = pid
  }

  init(json: HcJSON) {
    self.init(
      argv: json["argv"]?.array?.compactMap(\.string),
      cwd: json["cwd"]?.string,
      name: json["name"]?.string,
      pid: json["pid"]?.int64.flatMap { Int32(exactly: $0) }
    )
  }
}

/// hc 终端（bridge 视角的全量字段，宽松解码：未知字段忽略、字段缺失不致命——
/// hc 加新字段不能让 bridge 死）。
/// 有意不保留（下游不消费，03+ 票读路径需要时再补）：快照行里的退出字段
/// （exit_code/finished_ms/reason/signal——由 finished 事件归约进 row）、
/// status 事件的 reported、foreground 事件里四已知键之外的附加键（bun 是扁平合并任意键）。
/// tools/退出字段是 bridge 归约产物，非 hc 原生。
public struct HcTerminal: Sendable, Equatable, Codable {
  public var address: String
  public var state: HcTerminalState
  public var status: HcStatus?
  public var statusMs: Int64?
  public var turn: Int
  public var title: String?
  public var labels: [String: String]
  public var cwd: String?
  public var name: String?
  public var foreground: HcForeground?
  /// 正在并行的事（status 事件 records 的键数：subagent 与正在跑的命令）。
  public var tools: Int?
  /// hc `records` 的键（照字典序）：根状态之外的 7501 子记录各是谁。各 agent 语义不同——Claude 的是正在并行的事（只数得出条数，
  /// 见 `tools`），opencode 的是在忙 / 等人的会话的会话号（agent-adapters 10 拿它核对插件的对号）。没有子记录为空。
  public var recordIds: [String] = []
  /// 父终端地址（这个终端是哪个终端起的；hc 的 parent，启动时定一次，之后不变）。
  /// 空串 = 没有父终端（顶层终端，或 hc 没给）。
  public var parent: String
  // finished 事件带上
  public var exitCode: Int?
  public var finishedMs: Int64?
  public var reason: String?
  public var signal: String?

  public init(
    address: String,
    state: HcTerminalState = .live,
    status: HcStatus? = nil,
    statusMs: Int64? = nil,
    turn: Int = 0,
    title: String? = nil,
    labels: [String: String] = [:],
    cwd: String? = nil,
    name: String? = nil,
    foreground: HcForeground? = nil,
    tools: Int? = nil,
    parent: String = "",
    recordIds: [String] = [],
    exitCode: Int? = nil,
    finishedMs: Int64? = nil,
    reason: String? = nil,
    signal: String? = nil
  ) {
    self.address = address
    self.state = state
    self.status = status
    self.statusMs = statusMs
    self.turn = turn
    self.title = title
    self.labels = labels
    self.cwd = cwd
    self.name = name
    self.foreground = foreground
    self.tools = tools
    self.parent = parent
    self.recordIds = recordIds
    self.exitCode = exitCode
    self.finishedMs = finishedMs
    self.reason = reason
    self.signal = signal
  }

  enum CodingKeys: String, CodingKey {
    case address, state, status, turn, title, labels, cwd, name, foreground, tools, parent
    case statusMs = "status_ms"
    case exitCode = "exit_code"
    case finishedMs = "finished_ms"
    case reason, signal
  }

  /// 宽松解码：字段按已知形状取，缺了就用缺省（events.subscribe 快照行、created 事件 data）。
  public init?(json: HcJSON, fallbackAddress: String? = nil) {
    guard let address = json["address"]?.string ?? fallbackAddress, !address.isEmpty else { return nil }
    self.init(
      address: address,
      state: json["state"]?.string.map(HcTerminalState.init(raw:)) ?? .live,
      status: json["status"].flatMap(HcStatus.init(json:)),
      statusMs: json["status_ms"]?.int64,
      turn: json["turn"]?.int64.map(Int.init) ?? 0,
      title: json["title"]?.string,
      labels: json["labels"]?.object?.compactMapValues(\.string) ?? [:],
      cwd: json["cwd"]?.string,
      name: json["name"]?.string,
      foreground: json["foreground"].map(HcForeground.init(json:)),
      // parent 实测是字符串或 null（hc schema: set once at start）；缺失 / null 都归空串
      parent: json["parent"]?.string ?? "",
      // records 是终端对象上的一份（hc schema：Terminal.records）
      recordIds: json["records"]?.object?.keys.sorted() ?? []
    )
  }
}

extension HcTerminal {
  /// 「是 agent」的唯一定义：status 上报过、状态可识别、终端仍 live。
  /// 空间 agent 计数/会话打开/写路径权限全部引用它。
  public var isAgent: Bool {
    state == .live && status?.state.isRecognized == true
  }

  /// 是否应进入 Watch 会话列表（session-card-v2）：全部 live agent，以及有 parent 的 live 非 agent 子终端。
  /// 没有 parent 的非 agent 终端仍不进列表。
  public var isListedInWatch: Bool {
    isAgent || (state == .live && !parent.isEmpty)
  }
}

/// `method:"event"` 通知的 params。
public struct HcEvent: Sendable, Equatable {
  public var seq: Int64
  public var terminal: String
  public var type: String
  public var data: HcJSON

  public init(seq: Int64, terminal: String, type: String, data: HcJSON) {
    self.seq = seq
    self.terminal = terminal
    self.type = type
    self.data = data
  }
}

/// events.subscribe 结果与 `missed` 通知的载荷（一份新快照）。
public struct HcSnapshot: Sendable, Equatable {
  public var seq: Int64
  public var terminals: [HcTerminal]

  public init(seq: Int64, terminals: [HcTerminal]) {
    self.seq = seq
    self.terminals = terminals
  }

  /// 宽松解码：坏行跳过（AGENTS.md 易碎逻辑纪律），seq 缺了视为 0。
  public init(json: HcJSON) {
    self.seq = json["seq"]?.int64 ?? 0
    self.terminals = (json["terminals"]?.array ?? []).compactMap { HcTerminal(json: $0) }
  }
}
