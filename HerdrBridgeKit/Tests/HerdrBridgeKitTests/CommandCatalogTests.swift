import Foundation
import HerdrBridgeKit
import Testing

/// CommandCatalog（command-palette 01）：TTL 缓存三性——命中不打后端、过期重拉、
/// 失败不进缓存（重试要真的会重试）；并发合并为一次后端调用。
/// 缓存键 = 工作目录（stateless-bridge 08），条目数有上限。
@Suite
struct CommandCatalogTests {

  /// 计数假后端：可编排延迟/失败。
  actor CountingLister: CommandLister {
    private var calls: [String] = []
    private var failNext = false
    let delay: Duration

    init(delay: Duration = .zero) {
      self.delay = delay
    }

    func list(workspace: String?) async throws -> [CatalogCommand] {
      try? await Task.sleep(for: delay)
      let shouldFail = failNext
      failNext = false
      calls.append("\(workspace ?? "")")
      if shouldFail { throw CatalogTestError.boom }
      return [CatalogCommand(name: "c-\(workspace ?? "none")", description: "")]
    }

    func recordedCalls() -> [String] { calls }

    func failOnce() { failNext = true }
  }

  enum CatalogTestError: Error { case boom }

  @Test func ttlWindowCachesAndExpiryRefetches() async throws {
    let lister = CountingLister()
    let catalog = CommandCatalog(lister: lister, ttl: .milliseconds(120))

    _ = try await catalog.list(workspace: "/ws")
    _ = try await catalog.list(workspace: "/ws")
    #expect(await lister.recordedCalls() == ["/ws"], "TTL 窗口内重复 List 不打后端")

    try await Task.sleep(for: .milliseconds(200))  // 过 TTL
    _ = try await catalog.list(workspace: "/ws")
    #expect(await lister.recordedCalls() == ["/ws", "/ws"], "过期后重拉")
  }

  @Test func failureIsNotCachedSoRetryReinvokes() async throws {
    let lister = CountingLister()
    let catalog = CommandCatalog(lister: lister, ttl: .seconds(60))

    await lister.failOnce()
    do {
      _ = try await catalog.list(workspace: nil)
      Issue.record("应抛错")
    } catch let error as CatalogTestError {
      _ = error  // 预期失败
    }
    // 失败不进缓存：重试真的再打一次后端
    let retry = try await catalog.list(workspace: nil)
    #expect(retry.first?.name == "c-none")
    #expect(await lister.recordedCalls().count == 2)
  }

  @Test func concurrentSameKeyCoalescesIntoOneBackendCall() async throws {
    let lister = CountingLister(delay: .milliseconds(150))
    let catalog = CommandCatalog(lister: lister, ttl: .seconds(60))

    // 用 task group 并发两个同 key List
    let result = try await withThrowingTaskGroup(of: [CatalogCommand].self) { group in
      group.addTask { try await catalog.list(workspace: "/ws") }
      group.addTask { try await catalog.list(workspace: "/ws") }
      var first: [CatalogCommand]?
      for try await result in group { first = first ?? result }
      return first!
    }
    #expect(result.first?.name == "c-/ws")
    #expect(await lister.recordedCalls() == ["/ws"], "并发同 key 合并为一次后端调用")
  }

  @Test func nilAndEmptyWorkspaceAreTheSameCacheKey() async throws {
    let lister = CountingLister()
    let catalog = CommandCatalog(lister: lister, ttl: .seconds(60))

    _ = try await catalog.list(workspace: nil)
    _ = try await catalog.list(workspace: "")
    #expect(await lister.recordedCalls() == [""], "nil 与空串同一缓存 key")
  }

  @Test func differentWorkspacesHaveSeparateCacheEntries() async throws {
    let lister = CountingLister()
    let catalog = CommandCatalog(lister: lister, ttl: .seconds(60))

    _ = try await catalog.list(workspace: "/ws")
    _ = try await catalog.list(workspace: "/other")
    #expect(await lister.recordedCalls() == ["/ws", "/other"])
  }

  @Test func capacityEvictsOldestWorkspace() async throws {
    let lister = CountingLister()
    let catalog = CommandCatalog(lister: lister, ttl: .seconds(60), capacity: 2)

    _ = try await catalog.list(workspace: "/a")
    _ = try await catalog.list(workspace: "/b")
    _ = try await catalog.list(workspace: "/c")  // 超上限：挤掉最早的 /a
    _ = try await catalog.list(workspace: "/b")  // 仍在缓存
    _ = try await catalog.list(workspace: "/a")  // 已被挤掉 → 重扫
    #expect(await lister.recordedCalls() == ["/a", "/b", "/c", "/a"])
    #expect(await catalog.cachedCount <= 2, "缓存条目不超过上限")
  }
}
