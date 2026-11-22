import Foundation

// command-palette 01：Claude 清单源 = 磁盘目录扫描（无清单 CLI，spike 06/08 实测）。
// 易碎解析纪律（AGENTS.md 硬规则，transcriptReader 同款）：frontmatter 只认宽松子集
// （首行 ---、单行 `key: value`、值剥一层配对引号），认不出来就兜底——name ← 目录/
// 文件名、description ← 空串——绝不抛错。skill 发现时机 = 会话启动扫描，清单是磁盘
// 实况，新装 skill 对运行中会话不可用（spec 决策 7，UI 空态文案职责）。
//
// 扫描根（优先级序，同名先见者赢 = 项目级压过用户级）：
//   项目：<ws>/.claude/skills/*/SKILL.md、<ws>/.claude/commands/*.md、<ws>/.agents/skills/*/SKILL.md
//   用户：~/.claude/skills/、~/.claude/commands/、~/.agents/skills/（同形）

/// 扫 6 个根目录产出命令清单。无状态，扫描本身即「重新拉取」——新鲜度由上层
/// ``CommandCatalog`` 的 TTL 缓存管理。
public struct ClaudeSkillScanner: Sendable {

  public init() {}

  /// workspacePath 空串 = 仅扫用户级；home 注入测试假家目录。
  public func scan(
    workspacePath: String,
    home: URL = FileManager.default.homeDirectoryForCurrentUser
  ) -> [CatalogCommand] {
    let fm = FileManager.default
    // (根, 形态, scope)；序即优先级（同名先见者赢）
    enum Shape { case skillDirs; case commandFiles }
    var roots: [(url: URL, shape: Shape, scope: String)] = []
    if !workspacePath.isEmpty {
      let ws = URL(fileURLWithPath: workspacePath, isDirectory: true)
      roots += [
        (ws.appendingPathComponent(".claude/skills"), .skillDirs, "project"),
        (ws.appendingPathComponent(".claude/commands"), .commandFiles, "project"),
        (ws.appendingPathComponent(".agents/skills"), .skillDirs, "project"),
      ]
    }
    roots += [
      (home.appendingPathComponent(".claude/skills"), .skillDirs, "user"),
      (home.appendingPathComponent(".claude/commands"), .commandFiles, "user"),
      (home.appendingPathComponent(".agents/skills"), .skillDirs, "user"),
    ]

    var byName: [String: CatalogCommand] = [:]
    for root in roots {
      guard let entries = try? fm.contentsOfDirectory(atPath: root.url.path) else { continue }
      for entry in entries.sorted() where !entry.hasPrefix(".") {
        switch root.shape {
        case .skillDirs:
          let dir = root.url.appendingPathComponent(entry)
          let skillMd = dir.appendingPathComponent("SKILL.md")
          var isDir: ObjCBool = false
          guard fm.fileExists(atPath: skillMd.path, isDirectory: &isDir), !isDir.boolValue,
            let text = try? String(contentsOf: skillMd, encoding: .utf8)
          else { continue }  // 无 SKILL.md / 读不动 → 跳过不报错
          let frontmatter = SkillFrontmatter.parse(text)
          add(
            CatalogCommand(
              name: frontmatter.name ?? entry,
              description: frontmatter.description ?? "",
              scope: root.scope
            ),
            to: &byName)
        case .commandFiles:
          let file = root.url.appendingPathComponent(entry)
          var isDir: ObjCBool = false
          guard entry.hasSuffix(".md"), fm.fileExists(atPath: file.path, isDirectory: &isDir),
            !isDir.boolValue,
            let text = try? String(contentsOf: file, encoding: .utf8)
          else { continue }
          let frontmatter = SkillFrontmatter.parse(text)
          add(
            CatalogCommand(
              name: frontmatter.name ?? String(entry.dropLast(3)),  // 剥 .md 后缀
              description: frontmatter.description ?? "",
              scope: root.scope
            ),
            to: &byName)
        }
      }
    }
    return byName.values.sorted { $0.name < $1.name }
  }

  private func add(_ command: CatalogCommand, to byName: inout [String: CatalogCommand]) {
    guard byName[command.name] == nil else { return }  // 同名先见者赢（根序即优先级）
    byName[command.name] = command
  }
}

/// skill markdown 的 frontmatter 宽松子集解析：只认 `---` 包夹的单行 `key: value`。
/// 不认的形状（无起始线、未闭合、多行折叠值）整体按「无 frontmatter」处理（nil 兜底），
/// 嵌套键/未知键忽略。
enum SkillFrontmatter {

  static func parse(_ text: String) -> (name: String?, description: String?) {
    var lines = text.split(separator: "\n", omittingEmptySubsequences: false).makeIterator()
    guard let first = lines.next(), trim(first) == "---" else { return (nil, nil) }
    var name: String?
    var description: String?
    var closed = false
    loop: for raw in lines {
      let line = trim(raw)
      switch line {
      case "---":
        closed = true
        break loop
      case "":
        continue
      default:
        guard let colon = line.firstIndex(of: ":") else { continue }  // 非 key: value 行忽略
        let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
        let value = stripPairedQuotes(
          String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces))
        if key == "name", name == nil, !value.isEmpty { name = value }
        if key == "description", description == nil { description = value }
      }
    }
    guard closed else { return (nil, nil) }  // 未闭合 = 形状不认，整段兜底
    return (name, description)
  }

  private static func trim(_ line: Substring) -> String {
    line.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// 剥一层配对引号（"…" 或 '…'）；不配对原样返回。
  private static func stripPairedQuotes(_ value: String) -> String {
    guard value.count >= 2,
      let first = value.first, let last = value.last,
      (first == "\"" && last == "\"") || (first == "'" && last == "'")
    else { return value }
    return String(value.dropFirst().dropLast())
  }
}
