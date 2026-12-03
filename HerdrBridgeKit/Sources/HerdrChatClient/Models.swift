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
  /// nil = 无状态（proto UNSPECIFIED）
  public let state: AgentState?
  public let stateSince: Int64
  public let turn: Int32
  public let hasTranscript: Bool
  /// herdr.pinned == "1"
  public let pinned: Bool
  /// 正在并行的事（hc status.records 条数，原名 helpers）
  public let tools: Int32
  /// herdr.seen 已读游标
  public let seen: Int32
  /// 父会话的终端地址（这个会话是哪个会话起的）；空串 = 没有（parity-1-discover 00）
  public let parent: String
  /// 会话记录里最近一条助手消息的模型短名（去掉 claude- 前缀）；空串 = 取不到
  public let model: String
  /// 推理强度（low / medium / high）；空串 = 取不到
  public let effort: String
  /// 会话目录所在 git 仓库的当前分支（分离 HEAD 为短提交号）；空串 = 不在仓库 / 取不到（session-info 01）
  public let branch: String
  /// 上下文已用 token 数；0 = 取不到
  public let contextUsedTokens: Int64
  /// 上下文窗口 token 数；0 = 查不到
  public let contextWindowTokens: Int64
  /// true = 上报过状态的 agent；false = 有 parent 的非 agent 子终端
  public let isAgent: Bool

  public init(
    terminal: String,
    title: String = "",
    where_: String = "",
    space: String = "",
    cwd: String = "",
    app: String = "",
    state: AgentState? = nil,
    stateSince: Int64 = 0,
    turn: Int32 = 0,
    hasTranscript: Bool = false,
    pinned: Bool = false,
    tools: Int32 = 0,
    seen: Int32 = 0,
    parent: String = "",
    model: String = "",
    effort: String = "",
    branch: String = "",
    contextUsedTokens: Int64 = 0,
    contextWindowTokens: Int64 = 0,
    isAgent: Bool = true
  ) {
    self.terminal = terminal
    self.title = title
    self.where_ = where_
    self.space = space
    self.cwd = cwd
    self.app = app
    self.state = state
    self.stateSince = stateSince
    self.turn = turn
    self.hasTranscript = hasTranscript
    self.pinned = pinned
    self.tools = tools
    self.seen = seen
    self.parent = parent
    self.model = model
    self.effort = effort
    self.branch = branch
    self.contextUsedTokens = contextUsedTokens
    self.contextWindowTokens = contextWindowTokens
    self.isAgent = isAgent
  }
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

/// 思考块：服务端已截 2000 字。
public struct Thinking: Equatable, Sendable {
  public let text: String

  public init(text: String) {
    self.text = text
  }
}

public struct ToolCall: Equatable, Sendable {
  public let toolUseID: String
  public let name: String
  public let summary: String
  public let result: ToolResult?
  /// 任务变更：只有 TaskCreate / TaskUpdate 的调用带，其余 nil（parity-1-discover 00）
  public let task: TaskChange?

  public init(
    toolUseID: String, name: String, summary: String, result: ToolResult? = nil,
    task: TaskChange? = nil
  ) {
    self.toolUseID = toolUseID
    self.name = name
    self.summary = summary
    self.result = result
    self.task = task
  }
}

/// 任务变更（parity-1-discover 00）：TaskCreate / TaskUpdate 两个工具调用的结构化形态，
/// 客户端据此重建任务清单。
public enum TaskChange: Equatable, Sendable {
  /// TaskCreate：编号从工具结果文本解析（不连续）；标题与说明取入参。
  case created(id: Int32, title: String, description: String)
  /// TaskUpdate：状态原样透传（pending / in_progress / completed）。
  case status(id: Int32, status: String)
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

/// 确认卡片的内容（stateless-bridge 10 工具权限、11 选择题）。
public enum PromptContent: Equatable, Sendable {
  /// Claude 要执行某个工具，等批准。summary = 服务端算好的入参摘要（命令 / 路径…）。
  case permission(toolName: String, summary: String, description: String)
  /// Claude 在问选择题（AskUserQuestion）：可多题，每题单选或多选，也可直接输入文字。
  case question([Question])
  /// 认不出的内容（对端更新的类型）：只提示去电脑上处理。
  case unsupported
}

/// 选择题里的一题。
public struct Question: Equatable, Sendable {
  public let question: String
  public let header: String
  public let options: [QuestionOption]
  public let multiSelect: Bool

  public init(question: String, header: String, options: [QuestionOption], multiSelect: Bool) {
    self.question = question
    self.header = header
    self.options = options
    self.multiSelect = multiSelect
  }
}

public struct QuestionOption: Equatable, Sendable {
  public let label: String
  public let description: String

  public init(label: String, description: String) {
    self.label = label
    self.description = description
  }
}

/// 一题的作答：所选 labels（按选项顺序）或自由文本，二选一。
public struct QuestionResponse: Equatable, Sendable {
  public let index: Int
  public let labels: [String]
  public let text: String

  public init(index: Int, labels: [String], text: String) {
    self.index = index
    self.labels = labels
    self.text = text
  }
}

/// 一个待确认（服务端挂起审批表里的一条，按 requestId 作答与撤卡）。
public struct Prompt: Equatable, Sendable {
  public let terminal: String
  public let requestId: String
  /// 挂起产生时刻（epoch 毫秒）。
  public let createdAt: Int64
  public let content: PromptContent

  public init(terminal: String, requestId: String, createdAt: Int64 = 0, content: PromptContent) {
    self.terminal = terminal
    self.requestId = requestId
    self.createdAt = createdAt
    self.content = content
  }
}


/// bridge 连接状态（Watch 第二条 + hc 迁移推送）：bridge 已连但 hc 未连时提示
/// 「hc 未连接」（该去 Mac 上查 Herdr，而不是网络）；版本给设置页排障。
public struct BridgeStatus: Equatable, Sendable {
  public let hcConnected: Bool
  public let bridgeVersion: String
  /// 从未与 hc 握手成功时为空串。
  public let hcVersion: String

  public init(hcConnected: Bool, bridgeVersion: String, hcVersion: String) {
    self.hcConnected = hcConnected
    self.bridgeVersion = bridgeVersion
    self.hcVersion = hcVersion
  }
}
