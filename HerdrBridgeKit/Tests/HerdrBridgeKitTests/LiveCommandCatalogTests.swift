import Foundation
import HerdrBridgeKit
import Testing

/// command-palette 01 验收项「拉一次清单，条目数与 name 抽查对得上磁盘实况」：
/// 默认跳过，`CMDPAL_LIVE=1 swift test --filter LiveCommandCatalogTests` 才跑。
/// Claude = 真目录扫描（本仓 workspace + 真 home）。zcode live 清单已随 zcode
/// 支持移除（2026-11-23）。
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

}
