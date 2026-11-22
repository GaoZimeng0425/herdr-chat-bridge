import Foundation
import HerdrBridgeKit
import Testing

/// command-palette 01 验收项「拉一次两端清单，条目数与 name 抽查对得上磁盘实况」：
/// 默认跳过，`CMDPAL_LIVE=1 swift test --filter LiveCommandCatalogTests` 才跑。
/// Claude = 真目录扫描（本仓 workspace + 真 home）；ZCode = 真 CLI spawn（真凭据
/// 四 env 配方）。跑完把打印的条目数记进工单。
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CMDPAL_LIVE"] == "1"))
struct LiveCommandCatalogTests {

  static let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // Tests/HerdrBridgeKitTests/
    .deletingLastPathComponent()  // Tests/
    .deletingLastPathComponent()  // HerdrBridgeKit/
    .deletingLastPathComponent()  // 仓根（worktree 内即 herdr-cmdpal-01/）
    .path

  @Test func claudeScanMatchesDiskReality() {
    let commands = ClaudeSkillScanner().scan(workspacePath: Self.repoRoot)

    #expect(!commands.isEmpty, "仓内 .claude/skills + .agents/skills 至少几十条")
    #expect(commands.map(\.name) == commands.map(\.name).sorted(), "按 name 排序")
    #expect(Set(commands.map(\.name)).count == commands.count, "同名去重后无重复")

    let byName = Dictionary(uniqueKeysWithValues: commands.map { ($0.name, $0) })
    // 磁盘实况抽查（2026-11-23 摸底：repo .claude/skills 5+、.agents/skills 88、
    // ~/.claude/skills 14、~/.agents/skills 22）
    #expect(byName["code-review"]?.scope == "project", "repo .claude/skills/code-review")
    #expect(byName["grill-with-docs"]?.scope == "project", "repo .agents/skills/grill-with-docs")
    #expect(byName["herdr-core"]?.scope == "user", "~/.agents/skills/herdr-core")
    #expect(byName["code-review"]?.description.isEmpty == false, "frontmatter description 取到")
    let scopes = Set(commands.compactMap(\.scope))
    #expect(scopes.isSubset(of: ["project", "user"]), "Claude 侧只有 project/user 两档")

    print("claude 清单：\(commands.count) 条（project \(commands.filter { $0.scope == "project" }.count) / user \(commands.filter { $0.scope == "user" }.count)）")
  }

  @Test func zcodeListerRunsRealCli() async throws {
    guard let node = ZcodeCliLocator.nodePath() else {
      Issue.record("找不到 node 解释器（本机应有 fnm v24）")
      return
    }
    let support = FileManager.default.temporaryDirectory
      .appendingPathComponent("zc-cmdpal-live-\(UUID().uuidString)", isDirectory: true)
    let lister = ZcodeSkillLister(config: .init(
      command: [node, ZcodeCliLocator.cliPath],
      envFactory: ZcodeTurnEnvFactory(
        deps: ZcodeTurnEnvFactory.liveDeps(supportDirectory: support)
      ),
      timeout: .seconds(30)
    ))
    let commands = try await lister.list(workspace: Self.repoRoot)

    #expect(!commands.isEmpty)
    #expect(commands.map(\.name) == commands.map(\.name).sorted(), "按 name 排序")
    #expect(Set(commands.map(\.name)).count == commands.count)
    let byName = Dictionary(uniqueKeysWithValues: commands.map { ($0.name, $0) })
    // 2026-11-23 直接跑 CLI 摸底：主仓 cwd 下 87 project / 45 user / 11 system
    // （worktree 只含已跟踪文件，project 数相应少）。抽查两条钉 scope 语义——
    // 注意选已跟踪的 skill（architect 等未跟踪目录在 worktree 不存在）
    #expect(byName["code-review"]?.scope == "project", "repo .claude/skills/code-review")
    #expect(byName["archify"]?.scope == "user", "~/.agents/skills/archify")
    let scopes = Set(commands.compactMap(\.scope))
    #expect(scopes.isSubset(of: ["project", "user", "system"]))

    let counts = Dictionary(grouping: commands, by: { $0.scope ?? "none" }).mapValues(\.count)
    print("zcode 清单：\(commands.count) 条 \(counts)（cwd=\(Self.repoRoot)）")
  }
}
