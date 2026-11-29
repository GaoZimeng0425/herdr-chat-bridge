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
/// **读屏兜底**（stateless-bridge 12）：hc 报 blocked、该终端却没有任何挂起（hook 覆盖不到的
/// 弹框，如信任文件夹；或 hook 已超时 / bridge 重启丢了 hook 连接）且持续 `screenFallbackDelay`，
/// 就读屏挂一条屏幕兜底类：屏幕原文 + 能解析出的选项（``parseScreenChoices``）。
/// 作答 = 重读屏幕核对选项未变 → 按键（上下移 + 回车）；hc 离开 blocked = 已在别处作答；
/// 该终端随后来了 hook 请求 = 让位（cancelled），以 hook 的结构化卡为准。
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
    /// blocked 却无挂起持续多久才读屏兜底：hook 在弹框后约百毫秒才到，先等它。
    public var screenFallbackDelay: Duration
    /// 屏幕兜底答完后多久内不再读屏兜底（按键与 hc 状态更新都有延迟，屏幕上还是旧框）；
    /// 期间 hc 离开 blocked 就作罢，按键没生效则到点重新兜底。
    public var screenAnswerCooldown: Duration
    /// 读屏失败后多久再试。
    public var screenReadRetry: Duration
    public var log: (@Sendable (String) -> Void)?

    public init(
      timeout: Duration = .seconds(PermissionHookSettings.timeoutSeconds - 10),
      resultPollInterval: Duration = .milliseconds(250),
      correlateAttempts: Int = 8,
      leaveBlockedGrace: Duration = .milliseconds(1500),
      screenFallbackDelay: Duration = .seconds(2),
      screenAnswerCooldown: Duration = .seconds(8),
      screenReadRetry: Duration = .seconds(10),
      log: (@Sendable (String) -> Void)? = nil
    ) {
      self.timeout = timeout
      self.resultPollInterval = resultPollInterval
      self.correlateAttempts = correlateAttempts
      self.leaveBlockedGrace = leaveBlockedGrace
      self.screenFallbackDelay = screenFallbackDelay
      self.screenAnswerCooldown = screenAnswerCooldown
      self.screenReadRetry = screenReadRetry
      self.log = log
    }
  }

  public typealias Sink = @Sendable (Bridge_V1_ChatEvent.OneOf_Kind) -> Void

  private enum Kind {
    /// hook 阻塞中，结束时把 decision（或 nil）交回它。
    case hook(CheckedContinuation<PermissionDecision?, Never>)
    /// 读屏兜底（选项文字在 prompt.screen.options，作答前与重读的屏幕核对）。
    case screen
  }

  private struct Entry {
    let terminal: String
    let prompt: Bridge_V1_ChatPrompt
    /// hook 负载里的原入参（选择题作答要原样带回，再加 answers）；屏幕兜底为空。
    let toolInput: HcJSON
    let kind: Kind
    /// 挂起期间见过 hc 报 blocked（离开 blocked 这个信号只对它们算数）。
    var sawBlocked: Bool
    /// 关联上的 tool_use（同终端两条同款请求不能认领同一个）。
    var toolUseId: String?
    var watchers: [Task<Void, Never>] = []
    /// 屏幕兜底正在按键（这期间别的设备作答 → ABORTED，离开 blocked 不抢判）。
    var answering = false
  }

  private let options: Options
  private var pending: [String: Entry] = [:]
  private var subscribers: [String: [UUID: Sink]] = [:]
  private var blockedTerminals: Set<String> = []
  private var leaveTimers: [String: Task<Void, Never>] = [:]
  private var terminalScreen: (any TerminalScreen)?
  private var screenTimers: [String: Task<Void, Never>] = [:]
  private var onPendingChange: (@Sendable (String) async -> Void)?

  public init(options: Options = Options()) {
    self.options = options
  }

  /// 某终端的挂起集合变了（新增或结束）就回调：Watch 据此重推该终端（blocked 的 state_since）。
  public func setOnPendingChange(_ callback: @escaping @Sendable (String) async -> Void) {
    onPendingChange = callback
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
        insert(requestId, request: request, prompt: prompt, continuation: continuation)
      }
    } onCancel: {
      Task { await self.resolve(requestId, .cancelled) }
    }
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
    _ requestId: String, request: PermissionHookRequest, prompt: Bridge_V1_ChatPrompt,
    continuation: CheckedContinuation<PermissionDecision?, Never>
  ) {
    // 插入时 hc 已报 blocked 就算见过：hook 在终端弹框之后才 POST，hc 的 blocked 往往先到，
    // 一律从 false 起会让最常见的情况失去这个信号。继承上一条请求残留的 blocked 时，
    // 由 leaveBlockedGrace 兜住（本条的框已弹出，它的 blocked 会在宽限内到）。
    var entry = Entry(
      terminal: request.terminal, prompt: prompt, toolInput: request.toolInput, kind: .hook(continuation),
      sawBlocked: blockedTerminals.contains(request.terminal)
    )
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
    supersedeScreenPrompts(request.terminal)
    pending[requestId] = entry
    options.log?("approval: 挂起 \(request.terminal) \(request.toolName) \(requestId.prefix(8))")
    broadcast(request.terminal, .prompt(prompt))
    notifyPendingChange(request.terminal)
    if Task.isCancelled { resolve(requestId, .cancelled) }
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

  /// 设备作答：先答者生效。已结束 / 不属于该终端 / 未知 → ABORTED，无副作用。
  public func answer(
    terminal: String, requestId: String, answer: Bridge_V1_AnswerPromptRequest.OneOf_Answer?
  ) async throws {
    guard let entry = pending[requestId], entry.terminal == terminal, !entry.answering else {
      throw Self.alreadyResolved(requestId)
    }
    if case .screen(let shown)? = entry.prompt.content {
      guard case .screen(let choice)? = answer else {
        throw RPCError(code: .invalidArgument, message: "bad_request: 缺少屏幕兜底的作答（选项下标）")
      }
      try await answerScreen(
        requestId, terminal: terminal, labels: shown.options.map(\.label), option: Int(choice.option)
      )
      return
    }
    resolve(requestId, .answered, decision: try decision(for: entry, answer: answer))
  }

  /// 作答载荷要与卡片类型对上（权限答批准/拒绝，选择题答每题选项或文字）；对不上 → INVALID_ARGUMENT。
  private func decision(
    for entry: Entry, answer: Bridge_V1_AnswerPromptRequest.OneOf_Answer?
  ) throws -> PermissionDecision {
    switch (entry.prompt.content, answer) {
    case (.permission?, .permission(let permission)?):
      return permission.allow ? .allow : .deny(message: PermissionDecision.deviceDenyMessage)
    case (.question(let questions)?, .question(let response)?):
      return .allowWithInput(
        try AskUserQuestion.updatedInput(original: entry.toolInput, questions: questions, answer: response)
      )
    case (.question?, _):
      throw RPCError(code: .invalidArgument, message: "bad_request: 缺少选择题的作答")
    default:
      throw RPCError(code: .invalidArgument, message: "bad_request: 缺少工具权限的作答（批准或拒绝）")
    }
  }

  /// 屏幕兜底作答：重读屏幕，选项与展示时一致才按键（光标以重读为准：电脑上可能动过）；
  /// 已变 = 电脑上处理过或换了别的框 → 判已在别处作答并 ABORTED，不按键。
  private func answerScreen(_ requestId: String, terminal: String, labels: [String], option: Int) async throws {
    guard labels.indices.contains(option) else {
      throw RPCError(code: .invalidArgument, message: "bad_request: 选项下标越界（\(option)，共 \(labels.count) 项）")
    }
    guard let terminalScreen else { throw RPCError(code: .unavailable, message: "hc read: 未连接 hc") }
    pending[requestId]?.answering = true
    do {
      let fresh = parseScreenChoices(try await terminalScreen.readScreen(terminal: terminal, lines: 0))
      guard pending[requestId] != nil else { throw Self.alreadyResolved(requestId) }
      guard let fresh, fresh.labels == labels else {
        resolve(requestId, .answeredElsewhere)
        throw Self.alreadyResolved(requestId)
      }
      try await terminalScreen.pressKeys(terminal: terminal, keys: fresh.keys(toSelect: option))
    } catch {
      pending[requestId]?.answering = false
      // 按键期间 hc 已离开 blocked（离开计时跳过了按键中的条目）→ 现在补判
      if !blockedTerminals.contains(terminal) { resolve(requestId, .answeredElsewhere) }
      throw error
    }
    resolve(requestId, .answered)
    screenTimers.removeValue(forKey: terminal)?.cancel()
    scheduleScreenFallback(terminal, after: options.screenAnswerCooldown)
  }

  private static func alreadyResolved(_ requestId: String) -> RPCError {
    RPCError(code: .aborted, message: "prompt_resolved: 该确认已被处理（\(requestId)）")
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
    terminalScreen = hc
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
    for terminal in screenTimers.keys where !blockedTerminals.contains(terminal) {
      screenTimers.removeValue(forKey: terminal)?.cancel()
    }
    for terminal in blockedTerminals { scheduleScreenFallback(terminal) }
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
    for (id, entry) in pending where entry.terminal == terminal && entry.sawBlocked && !entry.answering {
      resolve(id, .answeredElsewhere)
    }
  }

  // MARK: - 读屏兜底

  /// 终端 blocked 且没有任何挂起 → 等 `after`（缺省 `screenFallbackDelay`）后读屏
  /// （期间 hook 到了、或离开 blocked 就不用）。已有计时则不动。
  private func scheduleScreenFallback(_ terminal: String, after: Duration? = nil) {
    guard terminalScreen != nil, screenTimers[terminal] == nil, blockedTerminals.contains(terminal),
      !hasPending(terminal)
    else { return }
    let delay = after ?? options.screenFallbackDelay
    screenTimers[terminal] = Task { [weak self] in
      try? await Task.sleep(for: delay)
      guard !Task.isCancelled else { return }
      await self?.raiseScreenPrompt(terminal)
    }
  }

  private func raiseScreenPrompt(_ terminal: String) async {
    screenTimers[terminal] = nil
    guard let terminalScreen, blockedTerminals.contains(terminal), !hasPending(terminal) else { return }
    let text: String
    do {
      text = try await terminalScreen.readScreen(terminal: terminal, lines: 0)
    } catch {
      options.log?("approval: \(terminal) 读屏失败，稍后重试：\(error)")
      scheduleScreenFallback(terminal, after: options.screenReadRetry)
      return
    }
    // 读屏期间 hook 到了、或终端已离开 blocked → 不用兜底
    guard blockedTerminals.contains(terminal), !hasPending(terminal) else { return }
    let choices = parseScreenChoices(text)
    let requestId = UUID().uuidString.lowercased()
    let prompt = Bridge_V1_ChatPrompt.with {
      $0.requestID = requestId
      $0.createdAt = Int64((Date().timeIntervalSince1970 * 1000).rounded())
      $0.screen = .with {
        $0.screen = tidyScreen(text)
        $0.options = (choices?.labels ?? []).map { label in .with { $0.label = label } }
      }
    }
    pending[requestId] = Entry(
      terminal: terminal, prompt: prompt, toolInput: [:], kind: .screen, sawBlocked: true
    )
    options.log?("approval: 读屏兜底 \(terminal) \(requestId.prefix(8))，选项 \(choices?.labels.count ?? 0) 个")
    broadcast(terminal, .prompt(prompt))
    notifyPendingChange(terminal)
  }

  /// hook 请求到了：同终端的屏幕兜底卡让位给结构化卡（按键中的也撤：作答方重读屏幕后
  /// 发现条目已不在即 ABORTED，不再按键）。
  private func supersedeScreenPrompts(_ terminal: String) {
    screenTimers.removeValue(forKey: terminal)?.cancel()
    for (id, entry) in pending where entry.terminal == terminal {
      if case .screen = entry.kind { resolve(id, .cancelled) }
    }
  }

  private func hasPending(_ terminal: String) -> Bool {
    pending.values.contains { $0.terminal == terminal }
  }

  // MARK: - 内部

  /// 原子取出并删除；已不在表里（别的信号先到）= 什么都不做。
  private func resolve(_ requestId: String, _ outcome: Bridge_V1_PromptOutcome, decision: PermissionDecision? = nil) {
    guard let entry = pending.removeValue(forKey: requestId) else { return }
    entry.watchers.forEach { $0.cancel() }
    if !pending.values.contains(where: { $0.terminal == entry.terminal }) {
      leaveTimers.removeValue(forKey: entry.terminal)?.cancel()
    }
    if case .hook(let continuation) = entry.kind { continuation.resume(returning: decision) }
    options.log?("approval: \(entry.terminal) \(requestId.prefix(8)) 结束：\(outcome)")
    broadcast(entry.terminal, .resolved(.with {
      $0.requestID = requestId
      $0.outcome = outcome
    }))
    notifyPendingChange(entry.terminal)
    scheduleScreenFallback(entry.terminal)  // 仍 blocked（如 hook 超时交回终端）→ 读屏接手
  }

  private func notifyPendingChange(_ terminal: String) {
    guard let onPendingChange else { return }
    Task { await onPendingChange(terminal) }
  }

  private func broadcast(_ terminal: String, _ event: Bridge_V1_ChatEvent.OneOf_Kind) {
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
