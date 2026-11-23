import Foundation

/// 一次映射到 Herdr 终端的权限请求（09 票只写日志；10 票起挂起并推给设备）。
public struct PermissionHookRequest: Sendable, Equatable {
  public var terminal: String
  public var pid: Int32
  public var sessionId: String
  public var toolName: String
  public var toolInput: HcJSON

  public init(terminal: String, pid: Int32, sessionId: String, toolName: String, toolInput: HcJSON) {
    self.terminal = terminal
    self.pid = pid
    self.sessionId = sessionId
    self.toolName = toolName
    self.toolInput = toolInput
  }
}

/// PermissionRequest 负载 → Herdr 终端（09 票）。
/// session_id 反查 pid（sessions 目录，与正向解析共用），再在 hc 终端表里按
/// `foreground.pid` 找 agent 终端（`HcTerminal.isAgent`）；找不到（不在 Herdr 里跑的 Claude）立即放行、不上报。
/// 本票阶段映射到了也立即放行（阻塞式挂起在 10 票），避免卡住 Claude。
public struct PermissionHookRouter: Sendable {

  private let claudeDir: URL?
  private let terminals: @Sendable () async -> [HcTerminal]
  private let log: @Sendable (String) -> Void
  private let onRequest: @Sendable (PermissionHookRequest) async -> Void

  public init(
    claudeDir: URL? = nil,
    terminals: @escaping @Sendable () async -> [HcTerminal],
    log: @escaping @Sendable (String) -> Void = { _ in },
    onRequest: @escaping @Sendable (PermissionHookRequest) async -> Void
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
      toolName: toolName, toolInput: payload["tool_input"] ?? .null
    )
    log("hook: 权限请求 \(terminal.address) pid \(pid) \(toolName) \(Self.summary(request.toolInput))，本阶段放行")
    await onRequest(request)
    return .passThrough
  }

  /// 日志里的入参摘要（截断，免得一次 Write 把整份文件内容打进日志）。
  static func summary(_ input: HcJSON) -> String {
    let text = String(decoding: input.encoded(), as: UTF8.self)
    return text.count > 200 ? String(text.prefix(200)) + "…" : text
  }
}
