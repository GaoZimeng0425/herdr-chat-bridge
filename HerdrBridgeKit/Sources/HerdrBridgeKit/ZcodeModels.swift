import Foundation

/// ZCode 会话库（`~/.zcode/cli/db/db.sqlite`）的行模型（zcode-agent 票 02）。
/// 列形状 2026-11-21 对 ZCode 3.19.1 / CLI 0.18.0 真库采样；fixture 用同 schema。
/// 注意：message.data 的模型字段是 `providerId`/`modelId`（camelCase）——
/// spec 旧记载的 `providerID`/`modelID` 与实测不符，本票不动模型字段，仅备忘。
public struct ZcSessionRow: Equatable, Sendable {
  public let id: String
  public let directory: String
  public let title: String
  public let taskType: String
  public let timeCreated: Int64
  public let timeUpdated: Int64
  /// session.last_outcome：completed / interrupted / error / null
  public let lastOutcome: String?

  public init(
    id: String, directory: String, title: String, taskType: String,
    timeCreated: Int64, timeUpdated: Int64, lastOutcome: String?
  ) {
    self.id = id
    self.directory = directory
    self.title = title
    self.taskType = taskType
    self.timeCreated = timeCreated
    self.timeUpdated = timeUpdated
    self.lastOutcome = lastOutcome
  }
}

public struct ZcMessageRow: Equatable, Sendable {
  public let id: String
  public let sessionId: String
  public let timeCreated: Int64
  public let sequence: Int64
  /// message.data.role：user / assistant
  public let role: String

  public init(
    id: String, sessionId: String, timeCreated: Int64, sequence: Int64, role: String
  ) {
    self.id = id
    self.sessionId = sessionId
    self.timeCreated = timeCreated
    self.sequence = sequence
    self.role = role
  }
}

public struct ZcPartRow: Equatable, Sendable {
  public let id: String
  public let messageId: String
  public let sequence: Int64
  /// part.data 原文（JSON 字符串，归一化时才解析）
  public let data: String
  /// 03 票：增量路由用（part 表自带 session_id 列；02 时代快照路径不填）
  public let sessionId: String?
  /// 03 票：工具回填盯梢用（快照老接口 parts(messageIds:) 也回填；仅构造缺省时为 nil）
  public let rowid: Int64?
  /// 05 票：思考耗时用（reasoning part 的 time 差；快照老构造缺省 nil）
  public let timeCreated: Int64?
  public let timeUpdated: Int64?

  public init(
    id: String, messageId: String, sequence: Int64, data: String,
    sessionId: String? = nil, rowid: Int64? = nil,
    timeCreated: Int64? = nil, timeUpdated: Int64? = nil
  ) {
    self.id = id
    self.messageId = messageId
    self.sequence = sequence
    self.data = data
    self.sessionId = sessionId
    self.rowid = rowid
    self.timeCreated = timeCreated
    self.timeUpdated = timeUpdated
  }
}

/// schema 嗅探守卫的失败（US12）：结构不认识 → 抛出 → 源禁用 + 通知，
/// Claude 侧不受影响。detail 人读（日志/菜单栏通知用）。
public struct ZcodeSchemaError: Error, Equatable, Sendable {
  public let detail: String

  public init(_ detail: String) {
    self.detail = detail
  }
}

/// 等桌面确认的进行中工具（05 票）：tool_usage 观测镜像里
/// approval_status='requested' 且 status='running' 的行——Desktop 侧等权限/
/// 等用户答话的唯一落库信号（完整请求体只在宿主进程内存，见票 mini-spike）。
public struct ZcPendingAsk: Equatable, Sendable {
  public let session: String
  public let callId: String
  public let tool: String
  public let startedAt: Int64

  public init(session: String, callId: String, tool: String, startedAt: Int64) {
    self.session = session
    self.callId = callId
    self.tool = tool
    self.startedAt = startedAt
  }
}

/// tool_usage 观测镜像不可用（升级后表/列缺失，05 票）：只通知信号降级为
/// 「无」，读写路径不受影响——调用方一次性记录，无需重试噪音。
public struct ZcodeMirrorGoneError: Error, Equatable, Sendable {
  public let detail: String

  public init(detail: String) {
    self.detail = detail
  }
}

/// 嗅探守卫的最小结构要求：表 → 必需列。ZCode 升级改表时这里先红。
/// 只列本票读路径真正依赖的列（列新增不炸，删改才禁用）。
let zcodeRequiredSchema: [String: [String]] = [
  "session": [
    "id", "directory", "title", "task_type", "time_updated",
    "time_archived", "time_deleted", "last_outcome",
  ],
  "message": ["id", "session_id", "data", "sequence"],
  "part": ["id", "message_id", "data", "sequence"],
  "session_runtime_presence": ["session_id"],
]
