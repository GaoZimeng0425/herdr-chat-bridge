import Foundation

/// 读屏兜底的选项解析（stateless-bridge 12；技术方案 §6）。
///
/// hook 覆盖不到的终端弹框（如信任文件夹）只能读屏：从可见屏幕里找出 Claude Code 的选择框，
/// 得到选项文字与光标位置，作答时由服务端翻译成「上下移到目标 + 回车」。
/// 依赖 Claude Code 当前界面样式，属易碎逻辑（AGENTS.md）：认不出的格式一律返回 nil，
/// 调用方退回到只显示屏幕原文，不报错。
///
/// 认的形状（实测样本在 Tests/.../Fixtures/screens/）：
/// ```
///  ❯ No, exit                     ❯ 1. Yes
///    Yes, I trust this folder       2. Yes, and don't ask again for …
///                                      /折行续行（缩进更深，跳过）
///                                   3. No, and tell Claude …
/// ```
/// - 取屏幕上**最靠下**的「❯ 文字」行为光标项（上方历史里的用户消息、空输入框不算：
///   它们凑不出 ≥2 项的列表）；
/// - 同列起头的相邻行是兄弟项，缩进更深的行是折行或说明（跳过），空行或缩进更浅即列表结束；
/// - 带编号时必须全部带、且从 1 连续，否则视为不认识；
/// - 盒线 `│` 包边时先剥掉。

public struct ScreenChoices: Equatable, Sendable {
  public let labels: [String]
  /// 光标（❯）所在选项的下标。
  public let cursor: Int

  public init(labels: [String], cursor: Int) {
    self.labels = labels
    self.cursor = cursor
  }

  /// 从当前光标移到 `index` 再回车的按键序列（hc terminal.keys 的键名）。
  public func keys(toSelect index: Int) -> [String] {
    let delta = index - cursor
    let move = delta > 0 ? "down" : "up"
    return Array(repeating: move, count: abs(delta)) + ["enter"]
  }
}

private let cursorMark: Character = "❯"
private let boxEdge: Character = "│"

/// 屏幕原文 → 选择框；认不出 = nil。
public func parseScreenChoices(_ screen: String) -> ScreenChoices? {
  let lines = screen.split(separator: "\n", omittingEmptySubsequences: false).map(normalizedLine)
  guard let cursorRow = lines.lastIndex(where: { cursorText(in: $0) != nil }),
    let (column, _) = cursorText(in: lines[cursorRow])
  else { return nil }

  var rows: [Int] = []
  for row in stride(from: cursorRow - 1, through: 0, by: -1) {
    guard let role = classify(lines[row], column: column) else { break }
    if role == .sibling { rows.insert(row, at: 0) }
  }
  let cursorIndex = rows.count
  rows.append(cursorRow)
  for row in (cursorRow + 1)..<lines.count {
    guard let role = classify(lines[row], column: column) else { break }
    if role == .sibling { rows.append(row) }
  }
  guard rows.count >= 2 else { return nil }

  let texts = rows.map { String(lines[$0].dropFirst(column)) }
  guard let labels = stripNumbering(texts) else { return nil }
  return ScreenChoices(labels: labels, cursor: cursorIndex)
}

// MARK: - 内部

private enum RowRole { case sibling, continuation }

/// 去尾空白、剥盒线包边。
private func normalizedLine(_ raw: Substring) -> [Character] {
  var line = Array(raw)
  while let last = line.last, last.isWhitespace { line.removeLast() }
  if line.last == boxEdge { line.removeLast() }
  while let last = line.last, last.isWhitespace { line.removeLast() }
  if line.first == boxEdge { line[0] = " " }
  return line
}

/// 「❯ 文字」行 → (文字起始列, 文字)；不是这种行 = nil。
private func cursorText(in line: [Character]) -> (Int, String)? {
  guard let mark = line.firstIndex(where: { !$0.isWhitespace }), line[mark] == cursorMark else { return nil }
  guard let start = line[(mark + 1)...].firstIndex(where: { !$0.isWhitespace }), start > mark + 1 else { return nil }
  return (start, String(line[start...]))
}

/// 相对光标项文字列的角色：同列起头 = 兄弟项，更深 = 续行，其他（空行、更浅、别的符号起头）= 列表结束。
private func classify(_ line: [Character], column: Int) -> RowRole? {
  guard let first = line.firstIndex(where: { !$0.isWhitespace }) else { return nil }
  if first == column { return .sibling }
  if first > column { return .continuation }
  return nil
}

/// 编号要么全无，要么全有且从 1 连续；不符 = nil。
private func stripNumbering(_ texts: [String]) -> [String]? {
  let numbered = texts.map(splitNumber)
  if numbered.allSatisfy({ $0 == nil }) { return texts }
  var labels: [String] = []
  for (i, item) in numbered.enumerated() {
    guard let (number, label) = item, number == i + 1 else { return nil }
    labels.append(label)
  }
  return labels
}

/// "2. Beta" → (2, "Beta")。
private func splitNumber(_ text: String) -> (Int, String)? {
  guard let dot = text.firstIndex(of: "."), let number = Int(text[..<dot]) else { return nil }
  let rest = text[text.index(after: dot)...]
  guard rest.first?.isWhitespace == true else { return nil }
  return (number, rest.trimmingCharacters(in: .whitespaces))
}

/// 推给设备的屏幕原文：去每行尾空白、去首尾空行（hc 的可见屏是整块 rows×cols，下半截常空）。
public func tidyScreen(_ screen: String) -> String {
  let lines = screen.split(separator: "\n", omittingEmptySubsequences: false).map {
    String($0.reversed().drop(while: \.isWhitespace).reversed())
  }
  guard let first = lines.firstIndex(where: { !$0.isEmpty }), let last = lines.lastIndex(where: { !$0.isEmpty })
  else { return "" }
  return lines[first...last].joined(separator: "\n")
}
