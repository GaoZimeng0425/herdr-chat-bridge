import Foundation

/// 关标签页的下游缝：和新建会话一样，结构操作交给 Mac 上的 Herdr 窗口程序（ADR 0002），不经 hc。
/// 唯一真实现是 ``HerdrAppTabCloser``；测试注入假的可执行文件。
public protocol TabCloser: Sendable {
  /// 这个终端所在的标签页现在是什么样（手机确认框上写的就是它）。
  func inspect(terminal: String) async throws -> TabSnapshot
  /// 关掉用户确认过的那个标签页。和确认时看到的不一样了就拒绝，不关。
  func close(terminal: String, confirmed: TabConfirmation) async throws
}

/// 标签页里的一个终端。`app` 空串 = 普通程序（shell），不是 agent。
public struct TabTerminal: Sendable, Equatable {
  public let terminal: String
  public let app: String
  public let status: String
}

public struct TabSnapshot: Sendable, Equatable {
  public let tab: String
  public let tabName: String
  public let spaceName: String
  public let terminals: [TabTerminal]
  /// 这些终端派出的子任务数（它们跟着一起结束）。
  public let subAgents: Int
  /// 是空间里最后一个标签页：关掉它，空间也一起关。
  public let closesSpace: Bool
}

/// 用户在确认框上看到并同意的东西：哪个标签页、里面是哪几个终端、会不会连空间一起关。
public struct TabConfirmation: Sendable, Equatable {
  public let tab: String
  public let terminals: Set<String>
  public let closesSpace: Bool

  public init(tab: String, terminals: Set<String>, closesSpace: Bool) {
    self.tab = tab
    self.terminals = terminals
    self.closesSpace = closesSpace
  }
}

/// 失败原因，每种都带一句能给人看的话。
public enum TabCloserError: Error, CustomStringConvertible, Sendable {
  case noTab(subAgent: Bool)
  case changed
  case herdrNotRunning
  case failed(detail: String)
  /// 查标签页时超时：还没动手。
  case timedOut
  /// 关的命令发出去了、没等到回复，再查也没见它没了。
  case unconfirmed

  public var description: String {
    switch self {
    case .noTab(true): return "这是别的会话派出的子任务，没有自己的标签页"
    case .noTab(false): return "Mac 上找不到这个会话所在的标签页"
    case .changed: return "标签页和刚才确认时不一样了，什么都没关；请再长按看一次"
    case .herdrNotRunning: return "Mac 上的 Herdr 没开"
    case .failed(let detail): return "Herdr 没能关掉（\(detail)）"
    case .timedOut: return "Herdr 超过限时没回复，什么都没关"
    case .unconfirmed: return "Herdr 超过限时没回复，不确定关没关，到 Mac 上看一眼"
    }
  }
}

/// `herdr-app ls` 定位，`herdr-app do tab.close '{"id":…,"confirmed":true}'` 关。
/// id 绝不省略：省略的话 Herdr 关的是 Mac 上当前那个标签页。
public struct HerdrAppTabCloser: TabCloser {
  public let executable: String
  public let socketPath: String
  public let timeout: Duration

  public init(
    executable: String,
    socketPath: String = NSString(string: "~/.config/herdr-app/herdr-app.sock").expandingTildeInPath,
    timeout: Duration = .seconds(5)
  ) {
    self.executable = executable
    self.socketPath = socketPath
    self.timeout = timeout
  }

  public func inspect(terminal: String) async throws -> TabSnapshot {
    let stdout = try await run(["ls"])
    guard let spaces = HcJSON.parse(Data(stdout.utf8))?["spaces"]?.array else {
      throw TabCloserError.failed(detail: "herdr-app ls 的回复看不懂")
    }
    return try Self.locate(terminal, in: spaces)
  }

  public func close(terminal: String, confirmed: TabConfirmation) async throws {
    let now = try await inspect(terminal: terminal)
    guard !now.tab.isEmpty, now.tab == confirmed.tab, Set(now.terminals.map(\.terminal)) == confirmed.terminals,
      now.closesSpace == confirmed.closesSpace
    else { throw TabCloserError.changed }
    // 确认已经在手机上做过：带 confirmed，免得 Mac 上再弹一个没人看的框
    let fields: HcJSON = ["id": .string(now.tab), "confirmed": true]
    let stdout: String
    do {
      stdout = try await run(["do", "tab.close", String(decoding: fields.encoded(), as: UTF8.self)])
    } catch TabCloserError.timedOut {
      // 命令可能已经生效、只是没回话：再查一遍，确实没了才算关成
      guard await isGone(terminal) else { throw TabCloserError.unconfirmed }
      return
    }
    if let error = HcJSON.parse(Data(stdout.utf8))?["error"]?.string {
      throw TabCloserError.failed(detail: error)
    }
  }

  private func isGone(_ terminal: String) async -> Bool {
    do {
      _ = try await inspect(terminal: terminal)
      return false
    } catch TabCloserError.noTab {
      return true
    } catch {
      return false
    }
  }

  static func locate(_ terminal: String, in spaces: [HcJSON]) throws -> TabSnapshot {
    var isSubAgent = false
    for space in spaces {
      let tabs = space["tabs"]?.array ?? []
      for tab in tabs {
        let rows = tab["terminals"]?.array ?? []
        let subs = rows.flatMap { $0["sub_agents"]?.array ?? [] }
        if subs.contains(where: { ($0["terminal"]?.string ?? $0.string) == terminal }) { isSubAgent = true }
        guard rows.contains(where: { $0["terminal"]?.string == terminal }),
          let id = tab["id"]?.string, !id.isEmpty
        else { continue }
        return TabSnapshot(
          tab: id,
          tabName: tab["name"]?.string ?? "",
          spaceName: space["name"]?.string ?? "",
          terminals: rows.compactMap { row in
            row["terminal"]?.string.map {
              TabTerminal(terminal: $0, app: row["app"]?.string ?? "", status: row["status"]?.string ?? "")
            }
          },
          subAgents: subs.count,
          closesSpace: tabs.count == 1)
      }
    }
    throw TabCloserError.noTab(subAgent: isSubAgent)
  }

  /// 跑一次子命令拿 stdout；失败定因的办法同新建会话（套接字没人听 = 窗口程序不在）。
  private func run(_ arguments: [String]) async throws -> String {
    switch await HerdrAppSessionCreator.run([executable] + arguments, timeout: timeout) {
    case .succeeded(let stdout, _):
      return stdout
    case .spawnFailed(let reason):
      throw TabCloserError.failed(detail: reason)
    case .timedOut:
      throw TabCloserError.timedOut
    case .exited(let stdout, let stderr):
      guard await HerdrAppSessionCreator.socketReachable(socketPath) else { throw TabCloserError.herdrNotRunning }
      let lastLine = stderr.split(separator: "\n").last.map { String($0.prefix(300)) }
      throw TabCloserError.failed(
        detail: HcJSON.parse(Data(stdout.utf8))?["error"]?.string ?? lastLine ?? "没给出原因")
    }
  }
}
