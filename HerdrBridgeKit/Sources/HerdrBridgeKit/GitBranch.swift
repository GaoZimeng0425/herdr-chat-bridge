import Foundation

/// 会话 cwd 所在 git 仓库的当前分支（session-info 01）。不跑 git，只读文件：
/// 从 cwd 往上找 `.git`——是目录就读其中的 `HEAD`；是文件（worktree / 子模块，内容
/// `gitdir: …`，相对路径相对 `.git` 文件所在目录）就跟到那个目录读 `HEAD`。
/// `ref: refs/heads/<名>` → 分支名；裸提交号（分离 HEAD）→ 前 7 位；找不到 / 读不了 / 认不出 → 空串。
/// 途经的某层目录进不去（不存在 / 无权限）即判「读不了」返回空，不越过它去报外层仓库的分支。
func readGitBranch(cwd: String) -> String {
  guard !cwd.isEmpty else { return "" }
  let fm = FileManager.default
  var dir = (cwd as NSString).standardizingPath
  while true {
    guard fm.isExecutableFile(atPath: dir) else { return "" }
    let dotGit = (dir as NSString).appendingPathComponent(".git")
    var isDir: ObjCBool = false
    if fm.fileExists(atPath: dotGit, isDirectory: &isDir) {
      let gitDir = isDir.boolValue ? dotGit : followGitFile(dotGit, base: dir)
      guard let gitDir,
        let head = try? String(
          contentsOfFile: (gitDir as NSString).appendingPathComponent("HEAD"), encoding: .utf8)
      else { return "" }
      return parseGitHead(head)
    }
    let parent = (dir as NSString).deletingLastPathComponent
    if parent == dir || parent.isEmpty { return "" }
    dir = parent
  }
}

/// `.git` 文件（`gitdir: <路径>`）→ 真正的 git 目录；格式不对返回 nil。
private func followGitFile(_ path: String, base: String) -> String? {
  guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
  let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
  guard line.hasPrefix("gitdir:") else { return nil }
  let target = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
  guard !target.isEmpty else { return nil }
  let full = target.hasPrefix("/") ? target : (base as NSString).appendingPathComponent(target)
  return (full as NSString).standardizingPath
}

/// HEAD 文件内容 → 显示用分支名。指向 refs/heads/ 以外的 ref（罕见）时原样显示完整 ref。
func parseGitHead(_ content: String) -> String {
  let head = content.trimmingCharacters(in: .whitespacesAndNewlines)
  if head.hasPrefix("ref:") {
    let ref = head.dropFirst("ref:".count).trimmingCharacters(in: .whitespaces)
    let prefix = "refs/heads/"
    return ref.hasPrefix(prefix) ? String(ref.dropFirst(prefix.count)) : ref
  }
  guard head.count >= 7, head.allSatisfy(\.isHexDigit) else { return "" }
  return String(head.prefix(7))
}
