import Foundation

/// 卸载时 Claude Code 在它的全局状态文件（`~/.claude.json`）的 `declinedPlugins` 里记一条「用户拒装过」。用户要求
/// 卸载不留残留（2026-12-01），卸载器把这一条去掉。
///
/// 这个文件几百 KB、键的顺序是 Claude Code 自己的，运行中的每个会话都随时在改写它。所以不整份解析再写回，只在原文里
/// 精确去掉这一个元素，其余字节原样；写之前确认结果与「原文去掉这一条」等价，并再读一次确认这期间没人改过（改过就
/// 重来）；原子写（权限不变）。
extension ModsInstaller {

  /// 整次卸载里最多重来几次（别的会话恰好在这几微秒里写了它）。
  private static let declineAttempts = 3

  func forgetDecline() throws {
    let url = globalStateURL
    for _ in 0..<Self.declineAttempts {
      guard FileManager.default.fileExists(atPath: url.path) else { return }
      let current: Data
      do {
        current = try Data(contentsOf: url)
      } catch {
        throw Failure.io("读 \(url.path)", error.localizedDescription)
      }
      guard let text = String(data: current, encoding: .utf8),
        let cleaned = Self.removingDecline(from: text)
      else { return }
      guard Self.isSameApartFromDecline(original: current, cleaned: Data(cleaned.utf8)) else {
        throw Failure.io("从 \(url.path) 的 declinedPlugins 里去掉 \(Self.pluginId)", "格式认不出，没改")
      }
      // 再读一次：这期间别的会话写过就重来，别把它刚写的东西盖掉
      guard (try? Data(contentsOf: url)) == current else { continue }
      // 原子写替换时 Foundation 保留原文件的权限（测试守着）
      do {
        try Data(cleaned.utf8).write(to: url, options: .atomic)
      } catch {
        throw Failure.io("改写 \(url.path)", error.localizedDescription)
      }
      log("mods 安装器：已从 \(url.lastPathComponent) 的 declinedPlugins 里去掉 \(Self.pluginId)")
      return
    }
    throw Failure.io("从 \(url.path) 的 declinedPlugins 里去掉 \(Self.pluginId)", "文件一直在被改写，没改")
  }

  /// 在 JSON 原文里去掉 `declinedPlugins` 数组里的我们那一条，别的字节不动；数组只剩空时写成 `[]`。
  /// 没有这个键、或数组里没有我们，返回 nil。
  static func removingDecline(from text: String) -> String? {
    guard let key = text.range(of: "\"declinedPlugins\""),
      let open = text[key.upperBound...].firstIndex(of: "["),
      text[key.upperBound..<open].allSatisfy({ $0 == ":" || $0.isWhitespace }),
      let close = text[open...].firstIndex(of: "]")
    else { return nil }
    let body = text[text.index(after: open)..<close]
    let ours = "\"\(pluginId)\""
    let items = body.split(separator: ",", omittingEmptySubsequences: false)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    guard items.contains(ours) else { return nil }
    let kept = items.filter { $0 != ours }
    return String(text[..<open]) + "[" + layout(kept, like: body) + "]" + String(text[text.index(after: close)...])
  }

  /// 按原来的排法摆剩下的元素：原来分行就照它的缩进分行，原来一行就一行。
  private static func layout(_ items: [String], like body: Substring) -> String {
    guard !items.isEmpty else { return "" }
    guard body.contains("\n") else { return items.joined(separator: ", ") }
    let lines = body.split(separator: "\n", omittingEmptySubsequences: false)
    let itemIndent = lines.dropFirst().first.map { String($0.prefix { $0 == " " || $0 == "\t" }) } ?? ""
    let closingIndent = lines.last.map(String.init) ?? ""
    return "\n" + items.map { itemIndent + $0 }.joined(separator: ",\n") + "\n" + closingIndent
  }

  /// `cleaned` 与 `original` 去掉我们那一条之后的样子，作为 JSON 完全相同。
  private static func isSameApartFromDecline(original: Data, cleaned: Data) -> Bool {
    guard case .object(var fields) = HcJSON.parse(original),
      case .array(let declined) = fields["declinedPlugins"],
      let after = HcJSON.parse(cleaned)
    else { return false }
    fields["declinedPlugins"] = .array(declined.filter { $0 != .string(pluginId) })
    return after == .object(fields)
  }

}
