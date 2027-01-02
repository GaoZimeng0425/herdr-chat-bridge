import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// 在会话里换模型与 effort（model-effort-picker 03 / 04）：经 hc 往终端发 `/model <别名>`、`/effort <档>`。换模型时终端里的
/// 确认框由 `PreModelSwitch` 钩子放行（记号在 `ModelSwitches`），以 `PostModelSwitch` 的上报确认。
extension HcChatSource {

  /// 多久看一次换成了没有。
  private static let confirmPoll: Duration = .milliseconds(50)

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
      let id = "claude-" + current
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
    let confirmed: Bool
    switch change {
    case .model(let alias): confirmed = try await switchModel(terminal: terminal, alias: alias)
    case .effort(let level): confirmed = try await switchEffort(terminal: terminal, level: level)
    case nil: throw RPCError(code: .invalidArgument, message: "bad_request: 没说换什么")
    }
    return .with { $0.confirmed = confirmed }
  }

  private func switchModel(terminal: String, alias: String) async throws -> Bool {
    guard let target = ModelCatalog.models.first(where: { $0.alias == alias }) else {
      throw RPCError(code: .invalidArgument, message: "bad_request: 不认识的模型 \(alias)")
    }
    let row = try await switchableRow(terminal)
    return try await holding(terminal, .model(alias: alias)) {
      if await currentModel(of: row) != shortModelName(target.id) {
        let deadline = ContinuousClock.now + switchLimit
        try await send(terminal: terminal, command: "/model \(alias)")
        try await wait(terminal: terminal, until: deadline) {
          await live.switches.isConfirmed(terminal: terminal)
        }
      }
      return true
    }
  }

  /// 换 effort（model-effort-picker 04）。确认依据：空闲时看命令的输出行；回复中没有输出行，看默认设置里这个模型的
  /// 档位；回复中切 `max`（只对当前会话、不写默认设置）两样都没有，发出去就回「未确认」。
  private func switchEffort(terminal: String, level: String) async throws -> Bool {
    guard ModelCatalog.allEfforts.contains(level) else {
      throw RPCError(code: .invalidArgument, message: "bad_request: 不认识的档位 \(level)")
    }
    let row = try await switchableRow(terminal)
    let replying = row.status?.state == .working
    return try await holding(terminal, .effort(level: level)) {
      let before = await adapterRegistry.adapter(for: row).cardFacts(for: row).tail
      let claudeDir = live.claudeDir
      let deadline = ContinuousClock.now + switchLimit
      try await send(terminal: terminal, command: "/effort \(level)")
      // 回复中看不到命令的输出行，而默认设置照样会被改写：环境变量锁着就直接按没换成说
      if replying, let lock = await live.effortLock(terminal: terminal, pid: row.foreground?.pid ?? 0), lock != level {
        throw RPCError(
          code: .failedPrecondition,
          message: "effort_refused: CLAUDE_CODE_EFFORT_LEVEL=\(lock) 锁住了这个会话的档位，\(level) 没有生效")
      }
      if replying && level == "max" { return false }
      try await wait(terminal: terminal, until: deadline) {
        switch await live.switches.effortOutcome(terminal: terminal) {
        case .applied: true
        case .refused(let reason):
          throw RPCError(code: .failedPrecondition, message: "effort_refused: \(reason)")
        case nil:
          replying && !before.model.isEmpty && savedEffort(forModel: "claude-" + before.model, claudeDir: claudeDir) == level
        }
      }
      await live.noteEffort(terminal: terminal, level: level, model: before.model, replaced: before.effort)
      return true
    }
  }

  /// 占住这个终端做一次切换，做完（成败都）放开。
  private func holding(
    _ terminal: String, _ change: SettingChange, _ body: () async throws -> Bool
  ) async throws -> Bool {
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
    guard let row = await terminals.get(terminal) else { throw ChatSourceError.noSuchTerminal(terminal) }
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
    await adapterRegistry.adapter(for: row).cardFacts(for: row).tail.model
  }

  private func send(terminal: String, command: String) async throws {
    try await terminals.passthrough(
      "terminal.send", params: ["terminal": .string(terminal), "text": .string(command)], failPrefix: "hc send",
      timeout: switchLimit)
  }

  /// 等到 `confirmed` 为真；到点如实报没能确认。
  private func wait(
    terminal: String, until deadline: ContinuousClock.Instant, _ confirmed: () async throws -> Bool
  ) async throws {
    while !(try await confirmed()) {
      guard ContinuousClock.now < deadline else {
        let outdated = await live.modsCurrent(terminal: terminal)
          ? "" : "这条会话里的 Mods 是旧版，在那边 /reload-plugins 后才能确认。"
        throw RPCError(
          code: .deadlineExceeded, message: "switch_unconfirmed: 没能确认换成没有。\(outdated)到 Mac 上看一眼")
      }
      try await Task.sleep(for: Self.confirmPoll)
    }
  }
}
