import Foundation
import GRPCCore

/// 打开刚新建的会话时怎么等（手机建完立刻打开，Claude Code 要几秒才报状态）。
public struct FreshSessionWait: Sendable {
  /// 最多等多久；到点给一句人话的错。手机对刚建出来的会话，首条整串的限时要比它长。
  public var limit: Duration
  /// 多久看一次。
  public var poll: Duration
  /// 建出来多久之内算「刚建的」（过了就按普通终端回）。
  public var freshFor: Duration

  public init(limit: Duration = .seconds(45), poll: Duration = .milliseconds(250), freshFor: Duration = .seconds(600)) {
    self.limit = limit
    self.poll = poll
    self.freshFor = freshFor
  }
}

/// 刚由 CreateSession 建出来、还没打开成过的终端。AgentsService 记，ChatService 查：这样的终端打开时
/// 「hc 表里还没有」「还不是 agent」都不算错，等它就绪。
actor FreshSessions {
  private let wait: FreshSessionWait
  private var born: [String: ContinuousClock.Instant] = [:]

  /// 等这么久还没就绪时看几行屏幕找原因。
  private static let screenLines = 30

  init(wait: FreshSessionWait = FreshSessionWait()) {
    self.wait = wait
  }

  func note(_ terminal: String) {
    let now = ContinuousClock.now
    born = born.filter { now - $0.value < wait.freshFor }
    born[terminal] = now
  }

  private func isFresh(_ terminal: String) -> Bool {
    guard let at = born[terminal] else { return false }
    return ContinuousClock.now - at < wait.freshFor
  }

  /// 打开会话；刚建出来的终端等到就绪为止（限时 `wait.limit`）。不是刚建的照 source 原样回。
  /// 到点 / 认出信任目录的确认框 / 启动后就退出了 → FAILED_PRECONDITION（`session_not_ready`）。
  /// `cancelled`：这次 RPC 被取消了没有——gRPC 不取消处理任务（见 ``CancellableEventStream``），手机退出会话页
  /// 之后要靠它停下，不然每重进一次就多一个等到点的循环。
  func open(
    terminal: String, limit: Int, source: any ChatSource, cancelled: @Sendable () -> Bool = { false }
  ) async throws -> ProjectedSubscription? {
    guard isFresh(terminal) else { return try await source.openProjected(terminal: terminal, limit: limit) }
    let deadline = ContinuousClock.now.advanced(by: wait.limit)
    /// 见过它在 hc 表里：之后又没了是退出了，不是还没建好。
    var seen = false
    var screen: String?
    while true {
      do {
        if let subscription = try await source.openProjected(terminal: terminal, limit: limit) {
          born[terminal] = nil
          return subscription
        }
        if seen { throw exited(terminal, screen: screen) }
      } catch ChatSourceError.notAnAgent {
        // 还在启动；一时读不到屏幕就留着上一次的
        seen = true
        screen = (try? await source.readScreen(terminal: terminal, lines: Self.screenLines)) ?? screen
      } catch ChatSourceError.finished {
        let last = try? await source.readScreen(terminal: terminal, lines: Self.screenLines)
        throw exited(terminal, screen: last ?? screen)
      }
      if let screen, Self.isTrustDialog(screen) {
        throw Self.notReady("Claude Code 停在「信任这个文件夹」的确认框。到 Mac 上这个标签页里选信任，再点重试")
      }
      guard ContinuousClock.now < deadline else {
        throw Self.notReady(Self.timeoutReason(known: seen, screen: screen, waited: wait.limit))
      }
      try await Task.sleep(for: wait.poll)
      if cancelled() { throw RPCError(code: .unavailable, message: "stream_cancelled: 等会话就绪时连接断了") }
    }
  }

  /// 启动后就退出了：不用等到点。之后再打开它按普通终端回。
  private func exited(_ terminal: String, screen: String?) -> RPCError {
    born[terminal] = nil
    return Self.notReady("Claude Code 启动后就退出了，到 Mac 上看一眼" + Self.lastLines(screen))
  }

  private static func notReady(_ reason: String) -> RPCError {
    RPCError(code: .failedPrecondition, message: "session_not_ready: \(reason)")
  }

  /// Claude Code 信任目录确认框上的字（新旧两种问法）。
  static func isTrustDialog(_ screen: String) -> Bool {
    ["Do you trust the files", "trust this folder", "one you trust"].contains { screen.contains($0) }
  }

  static func timeoutReason(known: Bool, screen: String?, waited: Duration) -> String {
    let seconds = waited.components.seconds
    guard known else {
      return "等了 \(seconds) 秒，Mac 上还是找不到这个新终端（可能启动就退出了，或标签页已经关掉）"
    }
    return "等了 \(seconds) 秒，Claude Code 还没就绪。到 Mac 上看一眼，好了点重试" + lastLines(screen)
  }

  /// 屏幕上最后几行有字的，另起一段；没有就是空串。
  private static func lastLines(_ screen: String?) -> String {
    let tail = (screen ?? "")
      .split(separator: "\n")
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
      .suffix(3)
      .map { String($0.prefix(120)) }
      .joined(separator: "\n")
    return tail.isEmpty ? "" : "\n终端最后几行：\n\(tail)"
  }
}
