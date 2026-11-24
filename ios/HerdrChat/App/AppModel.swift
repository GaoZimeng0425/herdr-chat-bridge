import Foundation
import Observation
import SwiftUI
import HerdrChatClient

/// app 的粘合层：ChatStore（渲染状态）+ BridgeClientService（连接），全 UI 唯一
/// 数据源。生命周期 = app 进程；连接配置存 UserDefaults（Android DataStore 同位）。
@MainActor
@Observable
final class AppModel {

  let store = ChatStore()

  /// 目标地址原文（host:port；容忍 ws:// 前缀）与 token。
  private(set) var savedTarget: String
  private(set) var savedToken: String

  private(set) var state: BridgeState = .disconnected
  /// 引导页/设置页的错误回显（连接失败原因等）。
  var lastConnectError: String?

  private let service: BridgeClientService
  private let defaults: UserDefaults

  private static let targetKey = "connection.target"
  private static let tokenKey = "connection.token"

  /// 闭包挂回点：service 的回调在 self 完成初始化前构造，用盒子延迟挂钩
  /// （Swift 6 不允许初始化表达式捕获未完成初始化的 self）。
  private final class Hooks: @unchecked Sendable {
    weak var model: AppModel?
  }

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    self.savedTarget = defaults.string(forKey: Self.targetKey) ?? ""
    self.savedToken = defaults.string(forKey: Self.tokenKey) ?? ""
    let hooks = Hooks()
    self.service = BridgeClientService(
      onEvent: { event in
        await MainActor.run { hooks.model?.store.onEvent(event) }
      },
      onState: { state in
        await MainActor.run {
          hooks.model?.state = state
          if state == .ready { hooks.model?.lastConnectError = nil }
        }
      },
      onReady: {
        // watch 从死亡中恢复：自动重开当前会话（spec 用户故事 2）
        await MainActor.run { hooks.model?.reopenCurrentSession() }
      },
      onNotice: { message in
        // 连接层失败回显（IA ①「失败时红字原因」）；ready 后上面清
        await MainActor.run { hooks.model?.lastConnectError = message }
      }
    )
    hooks.model = self
    // 已配置过的目标开机即连
    if parseTarget(savedTarget) != nil, !savedToken.isEmpty {
      connect(target: savedTarget, token: savedToken)
    }
  }

  var hasConnection: Bool {
    parseTarget(savedTarget) != nil && !savedToken.isEmpty
  }

  // MARK: 连接

  func connect(target: String, token: String) {
    guard let parsed = parseTarget(target) else {
      lastConnectError = "地址看不懂：要 host:port（如 100.119.43.15:7790）"
      return
    }
    lastConnectError = nil
    savedTarget = target
    savedToken = token
    defaults.set(target, forKey: Self.targetKey)
    defaults.set(token, forKey: Self.tokenKey)
    Task { await service.connect(host: parsed.host, port: parsed.port, token: token) }
  }

  func disconnect() {
    savedTarget = ""
    savedToken = ""
    defaults.removeObject(forKey: Self.targetKey)
    defaults.removeObject(forKey: Self.tokenKey)
    store.close()
    Task { await service.disconnect() }
  }

  // MARK: 会话

  var currentAgent: Agent? {
    store.agents.first { $0.terminal == store.openTerminal }
  }

  func openChat(terminal: String) {
    store.open(terminal: terminal)
    Task { [weak self] in
      guard let self else { return }
      do {
        try await self.service.openSession(terminal: terminal)
        // 服务端正常收流而快照未到（或流空关闭）：无声转圈改错误态。
        // 只管自己发起的会话（切换/重开取消旧流时 loading 属于新会话，不连坐）
        if self.store.openTerminal == terminal, self.store.loading {
          self.store.markOpenFailed()
        }
      } catch is CancellationError {
        // 切换会话/重开/断开取消旧流：不是失败（Android 侧同款重抛纪律）
      } catch {
        if self.store.openTerminal == terminal, self.store.loading {
          self.store.markOpenFailed()
        }
      }
    }
  }

  func closeChat() {
    store.close()
    Task { await service.closeSession() }
  }

  func retryOpen() {
    if let terminal = store.openTerminal { openChat(terminal: terminal) }
  }

  private func reopenCurrentSession() {
    guard let terminal = store.openTerminal else { return }
    openChat(terminal: terminal)
  }

  // MARK: 写路径（unary，回执驱动占位状态）

  func send(_ text: String) {
    guard let terminal = store.openTerminal, !text.isEmpty else { return }
    store.send(text: text)
    Task { [weak self] in
      let ok = (try? await self?.service.sendText(terminal: terminal, text: text)) != nil
      await MainActor.run { self?.store.markSendResult(text: text, ok: ok) }
    }
  }

  func retrySend(_ text: String) {
    guard let terminal = store.openTerminal else { return }
    store.retry(text: text)
    Task { [weak self] in
      let ok = (try? await self?.service.sendText(terminal: terminal, text: text)) != nil
      await MainActor.run { self?.store.markSendResult(text: text, ok: ok) }
    }
  }

  func interrupt() {
    guard let terminal = store.openTerminal else { return }
    Task { [weak self] in
      _ = try? await self?.service.interrupt(terminal: terminal)
    }
  }

  /// 回答工具权限。requestId 取自用户点的那张卡（不读 store 的当前卡：点击与换卡之间
  /// 不能把作答串到下一条确认上）；撤卡等服务端 resolved，失败给提示。
  func answerPermission(requestId: String, allow: Bool) {
    answer(requestId) { service, terminal in
      try await service.answerPermission(terminal: terminal, requestId: requestId, allow: allow)
    }
  }

  /// 回答选择题（每题选项或文字）；requestId 同上取自卡片。
  func answerQuestion(requestId: String, _ responses: [QuestionResponse]) {
    answer(requestId) { service, terminal in
      try await service.answerQuestion(terminal: terminal, requestId: requestId, responses: responses)
    }
  }

  /// 回答读屏兜底卡：选第 option 个选项（服务端重读屏幕核对后按键）；requestId 同上取自卡片。
  func answerScreen(requestId: String, option: Int) {
    answer(requestId) { service, terminal in
      try await service.answerScreen(terminal: terminal, requestId: requestId, option: option)
    }
  }

  private func answer(
    _ requestId: String, send: @escaping @Sendable (BridgeClientService, String) async throws -> Void
  ) {
    guard let terminal = store.openTerminal else { return }
    store.markAnswering()
    let service = service
    Task { [weak self] in
      do {
        try await send(service, terminal)
      } catch {
        let handled = isPromptResolved(error)
        await MainActor.run { self?.store.markAnswerFailed(requestId: requestId, alreadyHandled: handled) }
      }
    }
  }

  /// 看板分类（IA ④ 会话页 ⋯ 菜单；nil = 清除）。设置成功由 Watch 流的
  /// updated 事件跨端可见，本地不抢跑。
  func setIndex(_ index: String?) {
    guard let terminal = store.openTerminal else { return }
    Task { [weak self] in
      _ = try? await self?.service.setIndex(terminal: terminal, index: index)
    }
  }
}
