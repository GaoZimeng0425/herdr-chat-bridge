import Foundation
import GRPCCore
import HerdrBridgeKit
import Testing

/// ZcodeSkillLister（command-palette 01）：假 CLI 子进程回放录制的清单 JSON
/// （照 ZcodeWriterTests 的假 CLI 先例）；验收：解析（含同名去重/缺 name 跳过）、
/// spawn argv/env 配方（skills list --json + 四 env）、超时快败、非零退出、
/// 坏 JSON 明确报错——不吞成空清单。
@Suite
struct ZcodeSkillListerTests {

  /// 样本清单 JSON（形状 = spike 08 实测：cwd/diagnostics/skills[{name,
  /// description, scope, source, path…}]）。
  static let sampleJSON = """
    {
      "cwd": "/tmp/fake-ws",
      "diagnostics": [],
      "skills": [
        {"name": "archify", "description": "画图", "scope": "user", "source": "agents",
         "path": "/Users/x/.agents/skills/archify/SKILL.md"},
        {"name": "architect", "description": "项目级同名", "scope": "project", "source": "agents",
         "path": "/tmp/fake-ws/.agents/skills/architect/SKILL.md"},
        {"name": "architect", "description": "用户级同名（应被压掉）", "scope": "user", "source": "agents",
         "path": "/Users/x/.agents/skills/architect/SKILL.md"},
        {"name": "system-thing", "description": "系统级", "scope": "system", "source": "bundled",
         "path": "/Applications/ZCode.app/…"},
        {"description": "缺 name 的条目跳过", "scope": "user"},
        {"name": "no-desc-no-scope", "source": "plugin"}
      ]
    }
    """

  /// 把样本写进临时文件给假 CLI 回放（FAKE_ZCODE_STDOUT_FILE）。
  private func withDumpFile(_ json: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("zc-skills-\(UUID().uuidString).json")
    try json.write(to: url, atomically: true, encoding: .utf8)
    return url
  }

  @Test func parsesReplayedCatalogWithDedupAndSorting() async throws {
    let dump = try withDumpFile(Self.sampleJSON)
    let (lister, scaffold) = try ZcodeWriteScaffold.buildLister(
      extraCliEnv: ["FAKE_ZCODE_STDOUT_FILE": dump.path]
    )
    let commands = try await lister.list(workspace: scaffold.root.path)

    #expect(commands.map(\.name) == ["archify", "architect", "no-desc-no-scope", "system-thing"])
    let byName = Dictionary(uniqueKeysWithValues: commands.map { ($0.name, $0) })
    // 同名去重：project 压过 user（深路径优先，与 Claude 扫描器同口径）
    #expect(byName["architect"]?.description == "项目级同名")
    // 缺 name 条目跳过；缺 description/scope → 空串/nil
    #expect(byName["no-desc-no-scope"]?.description == "")
    #expect(byName["no-desc-no-scope"]?.scope == nil)
    #expect(byName["system-thing"]?.scope == "system")
  }

  @Test func spawnCarriesSkillsListArgvAndFourEnvRecipe() async throws {
    let dump = try withDumpFile(Self.sampleJSON)
    let (lister, scaffold) = try ZcodeWriteScaffold.buildLister(
      extraCliEnv: ["FAKE_ZCODE_STDOUT_FILE": dump.path]
    )
    _ = try await lister.list(workspace: scaffold.root.path)

    // argv：skills list --json（不是写路径的 --resume）
    #expect(scaffold.argvLines().suffix(3) == ["skills", "list", "--json"])
    // 四 env 配方齐活（复用 04 写路径的 ZcodeTurnEnvFactory）
    let envLines = scaffold.envLines()
    for name in [
      "ZCODE_CREDENTIALS_FILE", "ZCODE_CREDENTIAL_SECRET",
      "ZCODE_BUILTIN_PROVIDER_CONFIG_FILE", "ZCODE_PERSONAL_PROVIDER_CONFIG_FILE",
    ] {
      #expect(envLines.contains { $0.hasPrefix("\(name)=set") }, "缺 \(name)")
    }
  }

  @Test func timeoutIsDeadlineExceededNotSilentEmpty() async throws {
    let (lister, _) = try ZcodeWriteScaffold.buildLister(
      extraCliEnv: ["FAKE_ZCODE_HANG": "1"],
      timeout: .milliseconds(600)
    )
    do {
      _ = try await lister.list(workspace: "/tmp")
      Issue.record("挂死的 CLI 应超时报错，不吞成空清单")
    } catch let error as RPCError {
      #expect(error.code == .deadlineExceeded)
    }
  }

  @Test func nonZeroExitIsUnavailableWithStderr() async throws {
    let (lister, _) = try ZcodeWriteScaffold.buildLister(
      extraCliEnv: ["FAKE_ZCODE_EXIT": "3", "FAKE_ZCODE_STDERR": "Select a model"]
    )
    do {
      _ = try await lister.list(workspace: "/tmp")
      Issue.record("非零退出应报错")
    } catch let error as RPCError {
      #expect(error.code == .unavailable)
      #expect(error.message.contains("exit 3"))
      #expect(error.message.contains("Select a model"))
    }
  }

  @Test func malformedJSONIsExplicitParseError() async throws {
    let dump = try withDumpFile("not-json at all")
    let (lister, _) = try ZcodeWriteScaffold.buildLister(
      extraCliEnv: ["FAKE_ZCODE_STDOUT_FILE": dump.path]
    )
    do {
      _ = try await lister.list(workspace: "/tmp")
      Issue.record("坏 JSON 应报解析失败")
    } catch let error as RPCError {
      #expect(error.code == .unavailable)
      #expect(error.message.contains("解析失败"))
    }
  }

  @Test func missingEnvFactoryIsUnavailable() async throws {
    let lister = ZcodeSkillLister(config: .init(command: ["/usr/bin/true"]))
    do {
      _ = try await lister.list(workspace: "/tmp")
      Issue.record("未配置凭据工厂应报不可用")
    } catch let error as RPCError {
      #expect(error.code == .unavailable)
    }
  }

  @Test func nonexistentWorkspaceIsInvalidArgument() async throws {
    // 评审 P2：workspace 不存在要报错，不能静默落 bridge cwd 拉错清单
    let (lister, _) = try ZcodeWriteScaffold.buildLister()
    do {
      _ = try await lister.list(workspace: "/nonexistent-\(UUID().uuidString)")
      Issue.record("workspace 不存在应返回 INVALID_ARGUMENT")
    } catch let error as RPCError {
      #expect(error.code == .invalidArgument)
    }
  }

  @Test func bigOutputBeyondPipeBufferIsFullyRead() async throws {
    // 排干纪律回归：stdout 超 pipe 缓冲（64KB）也不能卡死/截断（skills 100KB+ 实况）
    // 名字补零：字典序 == 数值序，断言首尾即边界
    var skills = ""
    for i in 0..<900 {
      skills += """
        {"name": "skill-\(String(format: "%04d", i))", "description": "\(String(repeating: "x", count: 96))", "scope": "user"},
        """
    }
    let json = "{\"cwd\":\"/tmp\",\"diagnostics\":[],\"skills\":[" + String(skills.dropLast()) + "]}"
    #expect(json.utf8.count > 128 * 1024)
    let dump = try withDumpFile(json)
    let (lister, _) = try ZcodeWriteScaffold.buildLister(
      extraCliEnv: ["FAKE_ZCODE_STDOUT_FILE": dump.path]
    )
    let commands = try await lister.list(workspace: "/tmp")
    #expect(commands.count == 900)
    #expect(commands.first?.name == "skill-0000")
    #expect(commands.last?.name == "skill-0899")
  }

  // MARK: - 解析纯逻辑

  @Test func parsePureLogic() throws {
    let parsed = try ZcodeSkillLister.parse(stdout: Data(Self.sampleJSON.utf8))
    #expect(parsed.count == 4)
    #expect(parsed.map(\.name).sorted() == parsed.map(\.name), "输出按 name 排序")
    // 顶层数组：JSON 合法但缺 skills 对象键 → 解析失败
    #expect((try? ZcodeSkillLister.parse(stdout: Data("[]".utf8))) == nil)
    #expect((try? ZcodeSkillLister.parse(stdout: Data("{}".utf8))) == nil, "缺 skills 数组应抛解析错误")
  }
}
