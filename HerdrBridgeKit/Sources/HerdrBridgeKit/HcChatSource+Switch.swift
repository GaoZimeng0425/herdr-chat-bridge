import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// 在会话里换模型与 effort（model-effort-picker 03 / 04）：经 hc 往终端发 `/model <别名>`、`/effort <档>`。换模型时终端里的
/// 确认框由 `PreModelSwitch` 钩子放行（记号在 `ModelSwitches`），以 `PostModelSwitch` 的上报确认。
extension HcChatSource {

  /// 多久看一次换成了没有。
  private static let confirmPoll: Duration = .milliseconds(50)
  /// 「现在就是它」没把握时，发出命令后等 Claude 报换成的时长。
  private static let unchangedWait: Duration = .seconds(5)

  public func switchOptions(terminal: String) async throws -> Bridge_V1_SwitchOptionsReply {
    let current = try await currentModel(of: switchableRow(terminal))
    let claudeDir = live.claudeDir
    var choices = ModelCatalog.models.map { model -> Bridge_V1_ModelChoice in
      .with {
        $0.alias = model.alias
        $0.model = shortModelName(model.id)
        $0.name = modelDisplayName(model.id)
        $0.efforts = model.efforts
        $0.savedEffort = savedEffort(forModel: model.id, claudeDir: claudeDir)
        $0.defaultEffort = measuredDefaultEffort(forModel: model.id)
      }
    }
    if !current.isEmpty, !choices.contains(where: { $0.model == current }) {
      let id = fullModelId(current)
      choices.insert(
        .with {
          $0.model = current
          $0.name = modelDisplayName(id)
        }, at: 0)
    }
    return .with { $0.models = choices }
  }

  public func switchSetting(
    terminal: String, change: Bridge_V1_SwitchSettingRequest.OneOf_Change?
  ) async throws -> Bridge_V1_SwitchSettingReply {
    // 客户端取消请求不会取消这个任务（grpc-swift 只发取消信号，这里没有订它）：命令可能已经在终端里，放行记号要留到
    // 做完或到时限。由 `cancelledRequestKeepsTheAllowance` 钉着
    let confirmed: Bridge_V1_SwitchSettingReply
    switch change {
    case .model(let alias): confirmed = try await switchModel(terminal: terminal, alias: alias)
    case .effort(let level): confirmed = try await switchEffort(terminal: terminal, level: level)
    case nil: throw RPCError(code: .invalidArgument, message: "bad_request: 没说换什么")
    }
    return confirmed
  }

  private func switchModel(terminal: String, alias: String) async throws -> Bridge_V1_SwitchSettingReply {
    guard let target = ModelCatalog.models.first(where: { $0.alias == alias }) else {
      throw RPCError(code: .invalidArgument, message: "bad_request: 不认识的模型 \(alias)")
    }
    let row = try await switchableRow(terminal)
    return try await holding(terminal, .model(alias: alias)) {
      let model = shortModelName(target.id)
      let current = await currentModel(of: row)
      let reported = await live.reportedModel(terminal: terminal, pid: row.foreground?.pid ?? 0)
      // 只有 Mods 实时报到的当前值可以不发命令：回复记录里的可能早过期了
      if current == model, reported == model { return reply(confirmed: true) }
      let deadline = ContinuousClock.now + switchLimit
      let sentAt = try await send(terminal: terminal, command: "/model \(alias)")
      let switched = { [self] in await live.switches.isConfirmed(terminal: terminal) }
      // 记录说已经是它：换成原样时 Claude 报不报没有把握，只等一小段，没动静按「未确认」
      if current == model {
        let soon = min(deadline, ContinuousClock.now + Self.unchangedWait)
        return reply(confirmed: try await poll(until: soon, switched), sentAt: sentAt)
      }
      try await wait(terminal: terminal, until: deadline, switched)
      return reply(confirmed: true, sentAt: sentAt)
    }
  }

  /// 换 effort（model-effort-picker 04）。确认依据：空闲时看命令的输出行；回复中没有输出行，看默认设置里这个模型的
  /// 档位变成它。回复中切 `max`（不写默认设置）、或默认设置本来就是它，没有可看的，发出去就回「未确认」。
  private func switchEffort(terminal: String, level: String) async throws -> Bridge_V1_SwitchSettingReply {
    guard ModelCatalog.allEfforts.contains(level) else {
      throw RPCError(code: .invalidArgument, message: "bad_request: 不认识的档位 \(level)")
    }
    let row = try await switchableRow(terminal)
    let replying = row.status?.state == .working
    return try await holding(terminal, .effort(level: level)) {
      let before = await adapters.adapter(for: row).cardFacts(for: row).tail
      let claudeDir = live.claudeDir
      let saved = { [self] in savedEffort(forModel: fullModelId(before.model), claudeDir: claudeDir) }
      // 发之前读：本来就是它的话，之后读到它说明不了什么
      let blind = replying && (level == "max" || before.model.isEmpty || saved() == level)
      let deadline = ContinuousClock.now + switchLimit
      let sentAt = try await send(terminal: terminal, command: "/effort \(level)")
      // 回复中看不到命令的输出行，而默认设置照样会被改写：环境变量锁着就直接按没换成说
      if replying, let lock = await live.effortLock(terminal: terminal, pid: row.foreground?.pid ?? 0), lock != level {
        throw RPCError(
          code: .failedPrecondition,
          message: "effort_refused: CLAUDE_CODE_EFFORT_LEVEL=\(lock) 锁住了这个会话的档位，\(level) 没有生效")
      }
      if blind { return reply(confirmed: false, sentAt: sentAt) }
      try await wait(terminal: terminal, until: deadline) {
        switch await live.switches.effortOutcome(terminal: terminal) {
        case .applied: true
        case .refused(let reason):
          throw RPCError(code: .failedPrecondition, message: "effort_refused: \(reason)")
        case nil:
          replying && saved() == level
        }
      }
      await live.noteEffort(terminal: terminal, level: level, model: before.model, replaced: before.effort)
      return reply(confirmed: true, sentAt: sentAt)
    }
  }

  private func reply(confirmed: Bool, sentAt: Int64 = 0) -> Bridge_V1_SwitchSettingReply {
    .with {
      $0.confirmed = confirmed
      $0.sentAtMs = sentAt
    }
  }

  /// 占住这个终端做一次切换，做完（成败都）放开。
  private func holding<T>(
    _ terminal: String, _ change: SettingChange, _ body: () async throws -> T
  ) async throws -> T {
    guard await live.switches.begin(terminal: terminal, change: change, limit: switchLimit) else {
      throw RPCError(code: .aborted, message: "switch_in_progress: 这个会话正在切换，等它完成再试")
    }
    do {
      let result = try await body()
      await live.switches.end(terminal: terminal)
      return result
    } catch {
      await live.switches.end(terminal: terminal)
      throw error
    }
  }

  /// 能切的终端；别的情形各有明确的错误。
  private func switchableRow(_ terminal: String) async throws -> HcTerminal {
    guard let row = await hc.get(terminal) else { throw ChatSourceError.noSuchTerminal(terminal) }
    func refuse(_ reason: String) -> RPCError { RPCError(code: .failedPrecondition, message: reason) }
    guard row.state != .finished else { throw refuse("session_ended: 会话已经结束") }
    let starting = refuse("session_not_ready: Claude Code 还在启动，稍等再试")
    guard row.isAgent else {
      throw row.foreground?.name == "claude" ? starting : refuse("not_claude: 这个终端里不是 Claude Code")
    }
    guard agentKind(of: row) == "claude-code" else { throw refuse("not_claude: 这个终端里不是 Claude Code") }
    guard resolveSession(pid: row.foreground?.pid ?? 0, claudeDir: live.claudeDir) != nil else { throw starting }
    if await approvals.pendingSince(terminal: terminal) != nil || row.status?.state == .blocked {
      throw refuse("prompt_pending: 有确认卡等着，先处理它再切换")
    }
    return row
  }

  /// 此刻用的模型（与 Agent.model 同形）；还不知道为空。
  private func currentModel(of row: HcTerminal) async -> String {
    await adapters.adapter(for: row).cardFacts(for: row).tail.model
  }

  /// 返回发出的时刻（epoch 毫秒）。
  private func send(terminal: String, command: String) async throws -> Int64 {
    let at = Int64(Date().timeIntervalSince1970 * 1000)
    try await hc.passthrough(
      "terminal.send", params: ["terminal": .string(terminal), "text": .string(command)], failPrefix: "hc send",
      timeout: switchLimit)
    return at
  }

  /// 等到 `confirmed` 为真；到点如实报没能确认。
  private func wait(
    terminal: String, until deadline: ContinuousClock.Instant, _ confirmed: () async throws -> Bool
  ) async throws {
    guard try await poll(until: deadline, confirmed) else {
      let outdated = await live.modsCurrent(terminal: terminal)
        ? "" : "这条会话里的 Mods 是旧版，在那边 /reload-plugins 后才能确认。"
      throw RPCError(
        code: .deadlineExceeded, message: "switch_unconfirmed: 没能确认换成没有。\(outdated)到 Mac 上看一眼")
    }
  }

  /// 反复看到 `confirmed` 为真或到点；到点返回 false。
  private func poll(
    until deadline: ContinuousClock.Instant, _ confirmed: () async throws -> Bool
  ) async throws -> Bool {
    while !(try await confirmed()) {
      guard ContinuousClock.now < deadline else { return false }
      try await Task.sleep(for: Self.confirmPoll)
    }
    return true
  }
}
