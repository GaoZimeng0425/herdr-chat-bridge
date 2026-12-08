import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// 设备对一个工具权限的决定，回给阻塞中的 hook。
public enum PermissionDecision: Sendable, Equatable {
  case allow
  /// 批准并改写入参（选择题：原入参 + answers，01 spike §4）。
  case allowWithInput(HcJSON)
  case deny(message: String)

  /// 设备拒绝时 Claude 读到的工具错误文本（01 spike：message 原样成为 tool_result）。
  public static let deviceDenyMessage = "用户在手机上拒绝了这次操作"

  /// hook stdout（01 spike 2.1.330 实测格式）。
  public var hookBody: Data {
    let decision: HcJSON =
      switch self {
      case .allow: ["behavior": "allow"]
      case .allowWithInput(let input): ["behavior": "allow", "updatedInput": input]
      case .deny(let message): ["behavior": "deny", "message": .string(message)]
      }
    let body: HcJSON = ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]]
    return body.encoded()
  }
}

/// 挂起审批表（spec「状态模型」第二类共享状态，stateless-bridge 10）。
///
/// 只在本 actor 内写。hook 进来一个权限请求 → 挂一条 pending、向该终端所有 Open 流广播
/// `prompt.shown`，hook 连接一直阻塞到下面任一结束信号；结束时**原子取出并删除**、
/// 广播 `prompt.resolved`，再把结果交回 hook：
/// - 设备作答（answered）→ hook 拿到 allow / deny；
/// - jsonl 出现该工具调用的 tool_result、或 hc 状态离开 blocked（answeredElsewhere）；
/// - hook 连接关闭（cancelled：打断时 Claude 给 hook 发 SIGTERM）；
/// - 超时（timedOut）。
/// 后三者给 hook 空响应（不给 decision）让它退出，终端那边照常。
/// 对已结束（或从未有过）的 requestId 作答 → ABORTED，无副作用。
///
/// 表里也有不是 hook 送来的（agent-adapters 08）：omp 的审批由探头把一条请求挂在上报入口上送来（``hold(_:terminal:)``），
/// 同一张表、同一套确认卡事件与作答接口，先答者生效不变。结束信号换成 omp 自己的：探头报这条审批在 omp 那头结束了
/// （在 Mac 上答了 → answeredElsewhere，这一轮被打断 → cancelled）、会话换了或终端没了（cancelled）、hc 离开 blocked；
/// 没有超时（omp 的原生框等多久它就等多久）。探头的请求走了（omp 退出、连接断开）而卡还挂着时，手机的作答交不回去：
/// 作答接口报错、卡不撤，不让人以为已经批了。
///
/// omp 的提问（agent-adapters 09）也挂在这张表上，作答走按键（``hold(_:terminal:answer:)``）：没有挂着等回话的请求，手机的作答
/// 交给 omp 适配器发进 omp 的原生框、等它那头的确认（回不回得了、怎么回都由它定，可能要几秒）；结束信号同样由适配器报，
/// 同一条确认同时答两次不认（UNAVAILABLE `answer_in_progress`）。
public actor PendingApprovals {

  public struct Options: Sendable {
    /// 挂起上限：略短于 hook 配置的 timeout，赶在 Claude 杀 hook 之前给出 timedOut。
    public var timeout: Duration
    /// 盯 jsonl 里 tool_result 的轮询间隔（电脑上作答后约 0.5s 写入）；关联 tool_use 的重试同节奏。
    public var resultPollInterval: Duration
    /// 关联 tool_use 最多重试几次（hook 触发前它通常已落盘，偶尔晚到）。
    public var correlateAttempts: Int
    /// hc 离开 blocked 后再等多久才认定「已在别处作答」：连续两个权限请求之间 hc 会
    /// 短暂 blocked → working → blocked，宽限内回到 blocked 就不撤后一个的卡。
    public var leaveBlockedGrace: Duration
    public var log: (@Sendable (String) -> Void)?

    public init(
      timeout: Duration = .seconds(PermissionHookSettings.timeoutSeconds - 10),
      resultPollInterval: Duration = .milliseconds(250),
      correlateAttempts: Int = 8,
      leaveBlockedGrace: Duration = .milliseconds(1500),
      log: (@Sendable (String) -> Void)? = nil
    ) {
      self.timeout = timeout
      self.resultPollInterval = resultPollInterval
      self.correlateAttempts = correlateAttempts
      self.leaveBlockedGrace = leaveBlockedGrace
      self.log = log
    }
  }

  public typealias Sink = @Sendable (Bridge_V1_ProjectedEvent.OneOf_Kind) -> Void

  private struct Entry {
    /// 这条确认从哪来。Claude 的 hook 进程送来的带着原始入参（选择题作答要原样带回），并有它自己的两条结束信号
    /// （超时、会话文件里出现这次调用的结果）；omp 的探头挂着的请求（agent-adapters 08）都没有；omp 的提问（agent-adapters 09）
    /// 是按键作答——没有等回话的请求，手机的作答交给 `answer` 这条路去发（发键进 omp 的原生框、等它那头的确认）。
    enum Origin {
      case hook(PermissionHookRequest)
      case probe
      case keys(@Sendable (Bridge_V1_AnswerPromptRequest.OneOf_Answer?) async throws -> Void)
    }

    /// hook 送来的才有的原始入参（选择题作答要原样带回）；探头送来的没有。
    var hookRequest: PermissionHookRequest? {
      if case .hook(let request) = origin { return request }
      return nil
    }

    /// 是探头挂着的请求送来的（omp 的审批）。
    var fromProbe: Bool {
      if case .probe = origin { return true }
      return false
    }

    /// 结束信号由 agent 那头报（探头的、按键作答的）：不是 hook 送来的。
    var endedByAgent: Bool { hookRequest == nil }

    /// 按键作答的：手机的作答交给它去发。
    var answerSender: (@Sendable (Bridge_V1_AnswerPromptRequest.OneOf_Answer?) async throws -> Void)? {
      if case .keys(let sender) = origin { return sender }
      return nil
    }

    /// 这条确认的身份：同一个编号重挂一遍（omp 的提问换成「去 Mac」的卡）之后就不是同一条了。
    let token = UUID()
    let terminal: String
    let prompt: Bridge_V1_ChatPrompt
    let origin: Origin
    /// 送来这条确认的请求（hook 的连接、探头的请求）阻塞中，结束时把 decision（或 nil）交回它；按键作答的没有。
    let continuation: CheckedContinuation<PermissionDecision?, Never>?
    /// 这条确认的作答正在路上（按键要一步一步发）：这时候再答不认。
    var answering = false
    /// 探头的请求已经走了（omp 退出、连接断开、探头自己收走）：卡还挂着，但手机的作答交不回去。
    var carrierLost = false
    /// 挂起期间见过 hc 报 blocked（离开 blocked 这个信号只对它们算数）。
    var sawBlocked: Bool
    /// 关联上的 tool_use（同终端两条同款请求不能认领同一个）。
    var toolUseId: String?
    var watchers: [Task<Void, Never>] = []
  }

  private let options: Options
  private var pending: [String: Entry] = [:]
  private var subscribers: [String: [UUID: Sink]] = [:]
  private var blockedTerminals: Set<String> = []
  private var leaveTimers: [String: Task<Void, Never>] = [:]
  private var onPendingChange: (@Sendable (String) async -> Void)?

  public init(options: Options = Options()) {
    self.options = options
  }

  /// 某终端的挂起集合变了（新增或结束）就回调：Watch 据此重推该终端（blocked 的 state_since）。
  public func setOnPendingChange(_ callback: @escaping @Sendable (String) async -> Void) {
    onPendingChange = callback
  }

  /// bridge 停机时把所有还挂着的确认卡放走：恢复 hook 的 Continuation（回空 decision，Claude 走原生提问框、
  /// 不会悬到 hook 自己的 24h 超时），取消各条 watcher，撤卡。omp 探头的请求也一并放走（回空话）。
  public func cancelAll() {
    for id in Array(pending.keys) { resolve(id, .cancelled) }
  }

  // MARK: - hook 侧

  /// 挂起一个权限请求（AskUserQuestion 挂成选择题），阻塞到结束信号。返回 nil = 不给 decision（终端照常）。
  /// 调用方任务被取消（hook 连接关闭）即 cancelled。
  public func wait(for request: PermissionHookRequest) async -> PermissionDecision? {
    let requestId = UUID().uuidString.lowercased()
    guard let content = Self.content(for: request) else {
      options.log?("approval: \(request.terminal) AskUserQuestion 形状认不出，交回终端")
      return nil
    }
    let prompt = Bridge_V1_ChatPrompt.with {
      $0.requestID = requestId
      $0.createdAt = Int64((Date().timeIntervalSince1970 * 1000).rounded())
      $0.content = content
    }
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        insert(
          requestId, terminal: request.terminal, origin: .hook(request), prompt: prompt, continuation: continuation)
      }
    } onCancel: {
      Task { await self.resolve(requestId, .cancelled) }
    }
  }

  /// 探头的请求挂在这里等手机的作答（omp 的审批，agent-adapters 08）：挂一条 pending、广播 `prompt`，阻塞到结束信号，
  /// 交回手机的作答（批准 / 拒绝）或 nil（没经手机就结束了，调用方回一份空话）。调用方任务被取消（探头的请求走了）→
  /// 这条确认的作答从此交不回去（``answer(_:requestId:answer:)`` 报错），直到别的结束信号来了它才结束。
  public func hold(_ prompt: Bridge_V1_ChatPrompt, terminal: String) async -> PermissionDecision? {
    let requestId = prompt.requestID
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        insert(requestId, terminal: terminal, origin: .probe, prompt: prompt, continuation: continuation)
      }
    } onCancel: {
      Task { await self.carrierLost(terminal: terminal, requestId: requestId) }
    }
  }

  /// 按键作答的确认挂在这里（omp 的提问，agent-adapters 09）：挂一条 pending、广播 `prompt` 就回，不等。手机的作答交给 `answer`
  /// 去发（它决定报什么错；成功时由它调 ``end(terminal:requestId:outcome:)`` 撤卡）。结束信号由调用方报（`end` / `endAll`），
  /// hc 离开 blocked 仍然兜底。同一个编号已经在表里 = 这条确认换一种形态重挂（答得了的换成了「去 Mac」的）：卡重发、不出结束事件。
  public func hold(
    _ prompt: Bridge_V1_ChatPrompt, terminal: String,
    answer: @escaping @Sendable (Bridge_V1_AnswerPromptRequest.OneOf_Answer?) async throws -> Void
  ) {
    insert(prompt.requestID, terminal: terminal, origin: .keys(answer), prompt: prompt, continuation: nil)
  }

  /// 卡片内容：AskUserQuestion = 选择题（认不出 = nil，不挂卡），其余 = 工具权限。
  private static func content(for request: PermissionHookRequest) -> Bridge_V1_ChatPrompt.OneOf_Content? {
    guard request.toolName != AskUserQuestion.toolName else {
      return AskUserQuestion.prompt(input: request.toolInput).map { .question($0) }
    }
    return .permission(.with {
      $0.toolName = request.toolName
      $0.summary = permissionSummary(toolName: request.toolName, input: request.toolInput)
      $0.description_p = request.toolInput["description"]?.string ?? ""
    })
  }

  private func insert(
    _ requestId: String, terminal: String, origin: Entry.Origin, prompt: Bridge_V1_ChatPrompt,
    continuation: CheckedContinuation<PermissionDecision?, Never>?
  ) {
    // 插入时 hc 已报 blocked 就算见过：hook 在终端弹框之后才 POST，hc 的 blocked 往往先到，
    // 一律从 false 起会让最常见的情况失去这个信号。继承上一条请求残留的 blocked 时，
    // 由 leaveBlockedGrace 兜住（本条的框已弹出，它的 blocked 会在宽限内到）。
    var entry = Entry(
      terminal: terminal, prompt: prompt, origin: origin, continuation: continuation,
      sawBlocked: blockedTerminals.contains(terminal)
    )
    // 只有 hook 有这两条结束信号：超时、会话文件里出现这次调用的结果。探头送来的没有（omp 的原生框等多久它就等多久，
    // omp 那头结不结束由探头报）
    if let request = entry.hookRequest {
      let timeout = options.timeout
      entry.watchers.append(Task { [weak self] in
        try? await Task.sleep(for: timeout)
        guard !Task.isCancelled else { return }
        await self?.resolve(requestId, .timedOut)
      })
      if let path = request.transcriptPath {
        entry.watchers.append(watchToolResult(
          requestId: requestId, path: path, toolName: request.toolName, input: request.toolInput
        ))
      }
    }
    if let stale = pending[requestId] {
      // 同一个编号又挂了一遍——探头的请求在路上断了、隔一会儿重试，bridge 这头旧的那条还没收走时会这样。
      // 旧的那条请求已经没人接了：放它走（回一份空话），不然它一直挂着
      stale.watchers.forEach { $0.cancel() }
      stale.continuation?.resume(returning: nil)
      options.log?("approval: \(terminal) \(requestId.prefix(8)) 又挂了一遍，之前挂着的那条请求放走")
    }
    pending[requestId] = entry
    let tool = toolName(of: prompt)
    options.log?("approval: 挂起 \(terminal) \(tool) \(requestId.prefix(8))")
    broadcast(terminal, .prompt(prompt))
    notifyPendingChange(terminal)
    if Task.isCancelled {
      // hook 的任务被取消 = 它的连接关了（打断时 Claude 给 hook 发 SIGTERM）；探头的请求被取消 = 它走了，作答从此交不回去
      if entry.fromProbe {
        carrierLost(terminal: terminal, requestId: requestId)
      } else if entry.hookRequest != nil {
        resolve(requestId, .cancelled)
      }
    }
  }

  private func toolName(of prompt: Bridge_V1_ChatPrompt) -> String {
    if case .permission(let permission)? = prompt.content { return permission.toolName }
    return AskUserQuestion.toolName
  }

  /// 关联键：transcript 里最后一个还没有 tool_result、name 和 input 与负载一致、且没被别的
  /// 挂起认领的 tool_use（负载没有 tool_use_id；hook 触发前 130–230ms 该 tool_use 通常已落盘，
  /// 偶尔晚到就短重试）。之后只读新增字节，见到它的 tool_result 即「已在电脑上作答」。
  /// 关联不上就只靠 hc 状态信号。
  private func watchToolResult(
    requestId: String, path: URL, toolName: String, input: HcJSON
  ) -> Task<Void, Never> {
    let interval = options.resultPollInterval
    let attempts = options.correlateAttempts
    let log = options.log
    return Task.detached { [weak self] in
      var claimed: (id: String, offset: Int)?
      for _ in 0..<attempts where claimed == nil && !Task.isCancelled {
        guard let self else { return }
        let taken = await self.claimedToolUseIds()
        if let found = findPendingToolUse(path: path, name: toolName, input: input, excluding: taken),
          await self.claim(found.id, for: requestId)
        {
          claimed = found
        } else {
          try? await Task.sleep(for: interval)
        }
      }
      guard let found = claimed else {
        log?("approval: \(requestId.prefix(8)) 关联不到 tool_use，只靠 hc 状态判定")
        return
      }
      var scanner = ToolResultScanner(path: path, offset: found.offset, toolUseId: found.id)
      while !Task.isCancelled {
        if scanner.sawResult() {
          await self?.resolve(requestId, .answeredElsewhere)
          return
        }
        try? await Task.sleep(for: interval)
      }
    }
  }

  private func claimedToolUseIds() -> Set<String> {
    Set(pending.values.compactMap(\.toolUseId))
  }

  /// 认领 tool_use：已被别的挂起认领（或本条已结束）→ false。
  private func claim(_ toolUseId: String, for requestId: String) -> Bool {
    guard pending[requestId] != nil, !claimedToolUseIds().contains(toolUseId) else { return false }
    pending[requestId]?.toolUseId = toolUseId
    return true
  }

  // MARK: - 设备侧

  /// 设备作答：先答者生效。已结束 / 不属于该终端 / 未知 → ABORTED，无副作用。探头送来的确认、而探头的请求已经走了
  /// → UNAVAILABLE（`answer_undelivered`）：作答交不回去，卡不撤。
  public func answer(
    terminal: String, requestId: String, answer: Bridge_V1_AnswerPromptRequest.OneOf_Answer?
  ) async throws {
    guard let entry = pending[requestId], entry.terminal == terminal else {
      throw Self.alreadyResolved(requestId)
    }
    // 按键作答的：整件事交给它（发键、等确认、撤卡、报错）；它跑的这一会儿这条确认不再收第二次作答
    if let sender = entry.answerSender {
      guard !entry.answering else { throw Self.answerInProgress(requestId) }
      pending[requestId]?.answering = true
      let token = entry.token
      defer {
        if pending[requestId]?.token == token { pending[requestId]?.answering = false }
      }
      try await sender(answer)
      return
    }
    let decision = try decision(for: entry, answer: answer)
    if entry.carrierLost { throw Self.undeliverable(requestId) }
    resolve(requestId, .answered, decision: decision)
  }

  /// 作答载荷要与卡片类型对上（权限答批准/拒绝，选择题答每题选项或文字）；对不上 → INVALID_ARGUMENT。
  private func decision(
    for entry: Entry, answer: Bridge_V1_AnswerPromptRequest.OneOf_Answer?
  ) throws -> PermissionDecision {
    switch (entry.prompt.content, answer) {
    case (.permission?, .permission(let permission)?):
      return permission.allow ? .allow : .deny(message: PermissionDecision.deviceDenyMessage)
    case (.question(let questions)?, .question(let response)?):
      // 选择题只有 hook 送来的（Claude 的 AskUserQuestion）
      guard let request = entry.hookRequest else {
        throw RPCError(code: .invalidArgument, message: "bad_request: 缺少工具权限的作答（批准或拒绝）")
      }
      return .allowWithInput(
        try AskUserQuestion.updatedInput(original: request.toolInput, questions: questions, answer: response)
      )
    case (.question?, _):
      throw RPCError(code: .invalidArgument, message: "bad_request: 缺少选择题的作答")
    default:
      throw RPCError(code: .invalidArgument, message: "bad_request: 缺少工具权限的作答（批准或拒绝）")
    }
  }

  static func alreadyResolved(_ requestId: String) -> RPCError {
    RPCError(code: .aborted, message: "prompt_resolved: 该确认已被处理（\(requestId)）")
  }

  /// 不是「已被处理」：这条确认还挂着，前一次作答还在路上（按键要一步一步发）。
  private static func answerInProgress(_ requestId: String) -> RPCError {
    RPCError(code: .unavailable, message: "answer_in_progress: 这条确认的作答正在路上，请稍等")
  }

  /// 不是「已被处理」：确认还挂着，只是作答交不到 agent 那头，可以再试。
  private static func undeliverable(_ requestId: String) -> RPCError {
    RPCError(code: .unavailable, message: "answer_undelivered: 作答没交到这条确认（\(requestId)），请重试")
  }

  // MARK: - 探头送来的确认（agent-adapters 08）

  /// 探头挂着的请求走了（omp 退出、连接断开、探头自己收走）：这条确认还挂着的话，从此手机的作答交不回去。
  public func carrierLost(terminal: String, requestId: String) {
    guard var entry = pending[requestId], entry.terminal == terminal, entry.fromProbe else { return }
    entry.carrierLost = true
    pending[requestId] = entry
    options.log?("approval: \(terminal) \(requestId.prefix(8)) 的探头请求走了，手机的作答交不回去")
  }

  /// 探头送来的、按键作答的确认在 agent 那头结束了：按 `outcome` 结束这一条。不是它们（hook 的有它自己的结束信号）、
  /// 已结束或未知 → 什么都不做。
  public func end(terminal: String, requestId: String, outcome: Bridge_V1_PromptOutcome) {
    guard let entry = pending[requestId], entry.terminal == terminal, entry.endedByAgent else { return }
    resolve(requestId, outcome)
  }

  /// 探头送来的、按键作答的确认跟着会话走了（换会话、清上下文、切换分支）或终端没了：这个终端上它们全部按同一个结局结束。
  public func endAll(terminal: String, outcome: Bridge_V1_PromptOutcome) {
    for (id, entry) in pending where entry.terminal == terminal {
      guard entry.endedByAgent else { continue }
      resolve(id, outcome)
    }
  }

  /// 这条确认还挂着吗。按键作答的每一步之前都要问：别的结束信号（在 Mac 上答了、被打断、终端没了）随时可能先到。
  public func isHeld(requestId: String) -> Bool {
    pending[requestId] != nil
  }

  /// 还开着的确认卡订阅数。internal，只为让测试断言「客户端取消流后这条流的订阅确实退了」；业务逻辑不读。
  var subscriberCount: Int {
    subscribers.values.reduce(0) { $0 + $1.count }
  }

  /// 订阅某终端的 prompt 生命周期事件：先同步补推仍挂起的 shown（按产生先后），再推增量。
  /// 返回退订闭包。
  public func subscribe(terminal: String, sink: @escaping Sink) -> @Sendable () async -> Void {
    let id = UUID()
    subscribers[terminal, default: [:]][id] = sink
    pending.values
      .filter { $0.terminal == terminal }
      .sorted { $0.prompt.createdAt < $1.prompt.createdAt }
      .forEach { sink(.prompt($0.prompt)) }
    return { [weak self] in await self?.unsubscribe(terminal: terminal, id: id) }
  }

  /// 该终端最早一条挂起审批的产生时刻（blocked 的 state_since）；没有挂起 = nil。
  public func pendingSince(terminal: String) -> Int64? {
    pending.values.filter { $0.terminal == terminal }.map(\.prompt.createdAt).min()
  }

  // MARK: - hc 状态信号

  /// 跟随 hc 终端表：每次变化都喂给 ``observe(_:)``。返回停止跟随的闭包。
  public func follow(_ hc: HcClient) async -> @Sendable () async -> Void {
    let drop = await hc.onChange { [weak self, weak hc] _, _ in
      guard let hc else { return }
      await self?.observe(await hc.terminals())
    }
    observe(await hc.terminals())
    return drop
  }

  /// hc 离开 blocked：宽限期后仍不是 blocked，就把挂起期间见过 blocked 的条目判为已在别处作答。
  public func observe(_ terminals: [HcTerminal]) {
    blockedTerminals = Set(terminals.filter { $0.status?.state == .blocked }.map(\.address))
    for terminal in Set(pending.values.map(\.terminal)) {
      if blockedTerminals.contains(terminal) {
        for (id, entry) in pending where entry.terminal == terminal {
          pending[id]?.sawBlocked = true
        }
        leaveTimers.removeValue(forKey: terminal)?.cancel()
      } else if leaveTimers[terminal] == nil,
        pending.values.contains(where: { $0.terminal == terminal && $0.sawBlocked })
      {
        let grace = options.leaveBlockedGrace
        leaveTimers[terminal] = Task { [weak self] in
          try? await Task.sleep(for: grace)
          guard !Task.isCancelled else { return }
          await self?.confirmLeftBlocked(terminal)
        }
      }
    }
  }

  private func confirmLeftBlocked(_ terminal: String) {
    leaveTimers[terminal] = nil
    guard !blockedTerminals.contains(terminal) else { return }
    for (id, entry) in pending where entry.terminal == terminal && entry.sawBlocked {
      resolve(id, .answeredElsewhere)
    }
  }

  // MARK: - 内部

  /// 原子取出并删除；已不在表里（别的信号先到）= 什么都不做。
  private func resolve(_ requestId: String, _ outcome: Bridge_V1_PromptOutcome, decision: PermissionDecision? = nil) {
    guard let entry = pending.removeValue(forKey: requestId) else { return }
    entry.watchers.forEach { $0.cancel() }
    if !pending.values.contains(where: { $0.terminal == entry.terminal }) {
      leaveTimers.removeValue(forKey: entry.terminal)?.cancel()
    }
    entry.continuation?.resume(returning: decision)
    options.log?("approval: \(entry.terminal) \(requestId.prefix(8)) 结束：\(outcome)")
    broadcast(entry.terminal, .resolved(.with {
      $0.requestID = requestId
      $0.outcome = outcome
    }))
    notifyPendingChange(entry.terminal)
  }

  private func notifyPendingChange(_ terminal: String) {
    guard let onPendingChange else { return }
    Task { await onPendingChange(terminal) }
  }

  private func broadcast(_ terminal: String, _ event: Bridge_V1_ProjectedEvent.OneOf_Kind) {
    subscribers[terminal]?.values.forEach { $0(event) }
  }

  private func unsubscribe(terminal: String, id: UUID) {
    subscribers[terminal]?[id] = nil
    if subscribers[terminal]?.isEmpty == true { subscribers[terminal] = nil }
  }
}

/// 卡片上的入参摘要：Bash = 命令全文，文件类 = 完整路径，其余 = 入参 JSON（截断）。
let permissionSummaryLimit = 600

func permissionSummary(toolName: String, input: HcJSON) -> String {
  let limit = permissionSummaryLimit
  let text: String
  if let command = input["command"]?.string {
    text = command
  } else if let path = input["file_path"]?.string ?? input["notebook_path"]?.string ?? input["path"]?.string {
    text = path
  } else if let url = input["url"]?.string {
    text = url
  } else if case .object(let fields) = input, !fields.isEmpty {
    text = String(decoding: input.encoded(), as: UTF8.self)
  } else {
    text = toolName
  }
  return text.count > limit ? String(text.prefix(limit)) + "…" : text
}
