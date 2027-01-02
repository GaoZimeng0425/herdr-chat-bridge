import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// 在会话里换模型（model-effort-picker 03）：经 hc 往终端发 `/model <别名>`，终端里的确认框由
/// `PreModelSwitch` 钩子放行（记号在 `ModelSwitches`），以 `PostModelSwitch` 的上报确认。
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
    let alias: String
    switch change {
    case .model(let value): alias = value
    case .effort: throw RPCError(code: .unimplemented, message: "switchSetting: 还不能换 effort")
    case nil: throw RPCError(code: .invalidArgument, message: "bad_request: 没说换什么")
    }
    guard let target = ModelCatalog.models.first(where: { $0.alias == alias }) else {
      throw RPCError(code: .invalidArgument, message: "bad_request: 不认识的模型 \(alias)")
    }
    let row = try await switchableRow(terminal)
    guard await live.switches.begin(terminal: terminal, alias: alias, limit: switchLimit) else {
      throw RPCError(code: .aborted, message: "switch_in_progress: 这个会话正在切换，等它完成再试")
    }
    do {
      if await currentModel(of: row) != shortModelName(target.id) {
        try await sendAndConfirm(terminal: terminal, command: "/model \(alias)")
      }
    } catch {
      await live.switches.end(terminal: terminal)
      throw error
    }
    await live.switches.end(terminal: terminal)
    return .with { $0.confirmed = true }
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

  private func sendAndConfirm(terminal: String, command: String) async throws {
    let deadline = ContinuousClock.now + switchLimit
    try await terminals.passthrough(
      "terminal.send", params: ["terminal": .string(terminal), "text": .string(command)], failPrefix: "hc send",
      timeout: switchLimit)
    while !(await live.switches.isConfirmed(terminal: terminal)) {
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
