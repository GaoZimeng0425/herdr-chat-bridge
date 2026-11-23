import Foundation

/// 一次映射到 Herdr 终端的权限请求（10 票起挂起并推给设备）。
public struct PermissionHookRequest: Sendable, Equatable {
  public var terminal: String
  public var pid: Int32
  public var sessionId: String
  public var toolName: String
  public var toolInput: HcJSON
  /// 该会话的 jsonl（pid → 会话正向解析；未落盘为 nil）：关联 tool_result 用。
  public var transcriptPath: URL?

  public init(
    terminal: String, pid: Int32, sessionId: String, toolName: String, toolInput: HcJSON,
    transcriptPath: URL? = nil
  ) {
    self.terminal = terminal
    self.pid = pid
    self.sessionId = sessionId
    self.toolName = toolName
    self.toolInput = toolInput
    self.transcriptPath = transcriptPath
  }
}

/// PermissionRequest 负载 → Herdr 终端（09 票）。
/// session_id 反查 pid（sessions 目录，与正向解析共用），再在 hc 终端表里按
/// `foreground.pid` 找 agent 终端（`HcTerminal.isAgent`）；找不到（不在 Herdr 里跑的 Claude）立即放行、不上报。
/// 映射到了交给 onRequest 阻塞等结果（10 票：挂起审批表），decision 原样成为响应体。
public struct PermissionHookRouter: Sendable {

  private let claudeDir: URL?
  private let terminals: @Sendable () async -> [HcTerminal]
  private let log: @Sendable (String) -> Void
  private let onRequest: @Sendable (PermissionHookRequest) async -> PermissionDecision?

  /// onRequest：阻塞到有结果；nil = 不给 decision（终端照常）。
  public init(
    claudeDir: URL? = nil,
    terminals: @escaping @Sendable () async -> [HcTerminal],
    log: @escaping @Sendable (String) -> Void = { _ in },
    onRequest: @escaping @Sendable (PermissionHookRequest) async -> PermissionDecision?
  ) {
    self.claudeDir = claudeDir
    self.terminals = terminals
    self.log = log
    self.onRequest = onRequest
  }

  public func handle(_ body: Data) async -> HookEndpoint.Response {
    guard
      let payload = HcJSON.parse(body)?.object,
      let sessionId = payload["session_id"]?.string, !sessionId.isEmpty,
      let toolName = payload["tool_name"]?.string
    else {
      log("hook: 负载缺 session_id/tool_name，回 400（脚本不给 decision，等同放行）")
      return HookEndpoint.Response(status: 400)
    }
    let candidates = Set(pids(forSession: sessionId, claudeDir: claudeDir))
    // agent 判定走唯一定义（02 票）：已结束 / 未上报状态的终端不当审批目标
    let agents = await terminals().filter(\.isAgent)
    guard
      let terminal = agents.first(where: { $0.foreground?.pid.map(candidates.contains) == true }),
      let pid = terminal.foreground?.pid
    else {
      log("hook: session \(sessionId) 不在 Herdr 终端里，放行（\(toolName)）")
      return .passThrough
    }
    let request = PermissionHookRequest(
      terminal: terminal.address, pid: pid, sessionId: sessionId,
      toolName: toolName, toolInput: payload["tool_input"] ?? .null,
      transcriptPath: resolveSession(pid: pid, claudeDir: claudeDir)?.transcriptPath
    )
    log("hook: 权限请求 \(terminal.address) pid \(pid) \(toolName) \(Self.summary(request.toolInput))")
    guard let decision = await onRequest(request) else { return .passThrough }
    return HookEndpoint.Response(status: 200, body: decision.hookBody)
  }

  /// 日志里的入参摘要（截断，免得一次 Write 把整份文件内容打进日志）。
  static func summary(_ input: HcJSON) -> String {
    let text = String(decoding: input.encoded(), as: UTF8.self)
    return text.count > 200 ? String(text.prefix(200)) + "…" : text
  }
}
