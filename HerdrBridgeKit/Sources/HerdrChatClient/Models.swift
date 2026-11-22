import Foundation

/// 渲染层模型（07 票）：proto → 模型的唯一换算点在 ProtoMapping.swift。
/// 字段与 Android Models.kt 逐一对应；Swift 端状态用真枚举（Android 因 UI
/// 兼容字符串化，iOS 是新 UI，直接吃类型）。
public struct Agent: Identifiable, Equatable, Hashable, Sendable {
  public var id: String { terminal }
  public let terminal: String
  public let title: String
  /// "MEETING / 2"（space 名 / tab 号）
  public let where_: String
  /// herdr.space id
  public let space: String
  public let cwd: String
  public let app: String
  /// 会话来源（07 票）：Claude=hc 终端、ZCode=Desktop 会话；UNSPECIFIED 按
  /// claude（proto 迁移期旧 bridge 不带 source，对齐 Android 同判）
  public let source: Source
  /// nil = 无状态（proto UNSPECIFIED）
  public let state: AgentState?
  public let stateSince: Int64
  public let turn: Int32
  public let hasTranscript: Bool
  /// herdr.pinned == "1"
  public let pinned: Bool
  /// 子 agent 数（hc status.records）
  public let helpers: Int32
  /// herdr.seen 已读游标
  public let seen: Int32
  /// 自定义看板分类（labels.index）；nil = 未分类
  public let index: String?

  public init(
    terminal: String,
    title: String = "",
    where_: String = "",
    space: String = "",
    cwd: String = "",
    app: String = "",
    source: Source = .claude,
    state: AgentState? = nil,
    stateSince: Int64 = 0,
    turn: Int32 = 0,
    hasTranscript: Bool = false,
    pinned: Bool = false,
    helpers: Int32 = 0,
    seen: Int32 = 0,
    index: String? = nil
  ) {
    self.terminal = terminal
    self.title = title
    self.where_ = where_
    self.space = space
    self.cwd = cwd
    self.app = app
    self.source = source
    self.state = state
    self.stateSince = stateSince
    self.turn = turn
    self.hasTranscript = hasTranscript
    self.pinned = pinned
    self.helpers = helpers
    self.seen = seen
    self.index = index
  }
}

/// 会话来源（07 票）：决定徽章/输入栏门控/确认卡文案的分流维度。
public enum Source: Equatable, Sendable, CaseIterable {
  case claude
  case zcode
}

/// proto AgentState 的 UI 侧形态：UNRECOGNIZED / UNSPECIFIED → nil。
public enum AgentState: Equatable, Sendable, CaseIterable {
  case idle
  case working
  case done
  case blocked
  case error

  public var label: String {
    switch self {
    case .idle: "空闲"
    case .working: "回复中"
    case .done: "完成"
    case .blocked: "待确认"
    case .error: "出错"
    }
  }
}

public struct ChatMessage: Equatable, Identifiable, Sendable {
  public let id: String
  public let terminal: String
  public let role: Role
  public let ts: String
  public let parts: [Part]

  public init(
    id: String, terminal: String = "", role: Role, ts: String = "", parts: [Part] = []
  ) {
    self.id = id
    self.terminal = terminal
    self.role = role
    self.ts = ts
    self.parts = parts
  }
}

public enum Role: Equatable, Sendable {
  case user
  case assistant
}

public enum Part: Equatable, Sendable {
  case text(String)
  case tool(ToolCall)
  case reasoning(Thinking)  // 思考块（05 票）
}

/// 思考块：服务端已截 2000 字；durationMs 两源精度差（ZCode 有/Claude 无）。
public struct Thinking: Equatable, Sendable {
  public let text: String
  public let durationMs: Int64?

  public init(text: String, durationMs: Int64? = nil) {
    self.text = text
    self.durationMs = durationMs
  }
}

public struct ToolCall: Equatable, Sendable {
  public let toolUseID: String
  public let name: String
  public let summary: String
  public let result: ToolResult?
  /// MCP/外部 provider 执行标识（06 票；false=内置）
  public let providerExecuted: Bool

  public init(toolUseID: String, name: String, summary: String, result: ToolResult? = nil, providerExecuted: Bool = false) {
    self.toolUseID = toolUseID
    self.name = name
    self.summary = summary
    self.result = result
    self.providerExecuted = providerExecuted
  }
}

public struct ToolResult: Equatable, Sendable {
  public let ok: Bool
  public let preview: String

  public init(ok: Bool, preview: String = "") {
    self.ok = ok
    self.preview = preview
  }
}

public struct Space: Equatable, Identifiable, Sendable {
  public var id: String { name }
  public let name: String
  /// 该空间全部终端（含普通终端）
  public let terminals: Int32
  /// 其中可聊天的（上报过状态）
  public let agents: Int32
  public let hottest: AgentState?

  public init(name: String, terminals: Int32 = 0, agents: Int32 = 0, hottest: AgentState? = nil) {
    self.name = name
    self.terminals = terminals
    self.agents = agents
    self.hottest = hottest
  }
}

public struct PromptOption: Equatable, Sendable {
  public let label: String
  public let keys: [String]

  public init(label: String, keys: [String] = []) {
    self.label = label
    self.keys = keys
  }
}

/// 确认卡片（agent blocked 时的屏幕原文 + 选项）。
public struct Prompt: Equatable, Sendable {
  public let terminal: String
  public let screen: String
  public let options: [PromptOption]

  public init(terminal: String, screen: String = "", options: [PromptOption] = []) {
    self.terminal = terminal
    self.screen = screen
    self.options = options
  }
}
