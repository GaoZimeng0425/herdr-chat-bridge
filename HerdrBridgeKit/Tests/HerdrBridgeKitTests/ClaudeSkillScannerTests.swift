import Foundation
import HerdrBridgeKit
import Testing

/// ClaudeSkillScanner（command-palette 01）：仓内 fixture 树驱动——正常/缺
/// frontmatter/坏 frontmatter/引号值/空 name/同名去重/项目+用户级混合。
/// fixture 缺失要大声死（AGENTS.md：Tests/Fixtures 是仓内输入，不静默空数组）。
@Suite
struct ClaudeSkillScannerTests {

  static let fixtureRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/claude-skills", isDirectory: true)

  func scanFixture(workspace: Bool = true) throws -> [CatalogCommand] {
    let proj = Self.fixtureRoot.appendingPathComponent("proj", isDirectory: true)
    let home = Self.fixtureRoot.appendingPathComponent("home", isDirectory: true)
    #expect(FileManager.default.fileExists(atPath: proj.path), "fixture 缺失：\(proj.path)")
    #expect(FileManager.default.fileExists(atPath: home.path), "fixture 缺失：\(home.path)")
    return ClaudeSkillScanner().scan(
      workspacePath: workspace ? proj.path : "", home: home
    )
  }

  @Test func fullCatalogMixedProjectAndUserSortedByName() throws {
    let commands = try scanFixture()
    #expect(commands.map(\.name) == [
      "agents-user", "alpha-full", "broken", "cmd-one-alias", "empty-name",
      "no-frontmatter", "plain-cmd", "quoted-name", "shared", "user-cmd", "user-only",
    ])
    // scope 词表：项目级混合（skills+commands）与用户级各自标注
    let byName = Dictionary(uniqueKeysWithValues: commands.map { ($0.name, $0) })
    #expect(byName["alpha-full"]?.scope == "project")
    #expect(byName["plain-cmd"]?.scope == "project")  // .claude/commands 也是项目级
    #expect(byName["agents-user"]?.scope == "user")   // ~/.agents/skills
  }

  @Test func frontmatterShapes() throws {
    let commands = try scanFixture()
    let byName = Dictionary(uniqueKeysWithValues: commands.map { ($0.name, $0) })
    // 完整 frontmatter：name+description 都取到（allowed-tools 未知键忽略）
    #expect(byName["alpha-full"]?.description == "完整 frontmatter 的项目级 skill")
    // 无 frontmatter：name 兜底目录名，description 空
    #expect(byName["no-frontmatter"]?.description == "")
    // 未闭合 frontmatter：整段按无 frontmatter 兜底（name ← 目录名 broken）
    #expect(byName["broken"]?.description == "")
    // 引号值剥一层（双引号 name、单引号 description）
    #expect(byName["quoted-name"]?.description == "单引号描述要剥掉")
    // name 空值：兜底目录名，description 照常取
    #expect(byName["empty-name"]?.description == "name 为空值，兜底目录名")
    // 无 description：空串
    #expect(byName["agents-user"]?.description == "")
  }

  @Test func commandsDirUsesAliasAndFileStemFallback() throws {
    let commands = try scanFixture()
    let byName = Dictionary(uniqueKeysWithValues: commands.map { ($0.name, $0) })
    #expect(byName["cmd-one-alias"]?.description == "commands 目录的带名命令")
    #expect(byName["plain-cmd"] != nil)  // 无 frontmatter 的 command 用文件主干
  }

  @Test func sameNameDedupPrefersProjectOverUser() throws {
    let commands = try scanFixture()
    let shared = commands.filter { $0.name == "shared" }
    #expect(shared.count == 1)
    #expect(shared.first?.scope == "project")
    #expect(shared.first?.description == "项目级同名（应压过用户级）")
  }

  @Test func emptyWorkspaceScansUserLevelOnly() throws {
    let commands = try scanFixture(workspace: false)
    #expect(commands.map(\.name) == ["agents-user", "shared", "user-cmd", "user-only"])
    #expect(commands.allSatisfy { $0.scope == "user" })
  }

  @Test func nonexistentWorkspaceFallsBackToUserLevelOnly() throws {
    // workspace 路径不存在：目录列举失败 → 跳过不报错，用户级照常
    let commands = ClaudeSkillScanner().scan(
      workspacePath: "/nonexistent-\(UUID().uuidString)",
      home: Self.fixtureRoot.appendingPathComponent("home", isDirectory: true)
    )
    #expect(commands.map(\.name) == ["agents-user", "shared", "user-cmd", "user-only"])
  }

  @Test func hiddenAndNonSkillEntriesSkipped() throws {
    let commands = try scanFixture()
    #expect(commands.first { $0.name == "hidden-skill" } == nil)   // .hidden 目录
    #expect(commands.first { $0.name == "no-skill-md" } == nil)    // 目录无 SKILL.md
    #expect(commands.first { $0.name == "notes" } == nil)          // 非 .md 文件
    #expect(commands.first { $0.name == "should-not-count" } == nil)  // 未闭合段的 name 不采信
  }
}
