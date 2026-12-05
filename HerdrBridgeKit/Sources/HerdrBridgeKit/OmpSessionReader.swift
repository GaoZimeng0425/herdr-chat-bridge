import Foundation

/// 一次性读完整份 omp 会话文件，逐条经 omp 词典翻成中立行、喂投影层（agent-adapters 06），交出整份投影（打开会话后它跟着
/// 流留在内存，实时一侧接着 apply）。只取当前分支（`OmpSessionTree`，分支的选择归 omp 词典这一侧）。
///
/// 与 Claude 的读法（`readProjectionRead`）同一个套路：边读边按文件先后喂投影，同时让树记下每一条记录的位置；读完若喂过的
/// 都在当前分支上（没回退过、没 `/clear` 过的会话），结果就是它；有记录落在被放弃的分支上或重置边界之前，再读一遍、
/// 只喂当前分支上的。
///
/// 解析不了的行（omp 正在写的半行、不是对象的行）与词典不认的记录跳过。文件还不存在 = 会话还没落盘（omp 落盘前给的是
/// 「已分配但没写出来」的路径）→ 空会话。文件在却打不开、或读到一半读不下去，抛 `TranscriptReadError`。
func readOmpProjectionRead(path: String) throws -> TranscriptProjection {
  guard FileManager.default.fileExists(atPath: path) else { return TranscriptProjection() }
  var projection = TranscriptProjection()
  var tree = OmpSessionTree()
  var fed: [String] = []
  try forEachTranscriptLine(path: path) { bytes, _ in
    autoreleasepool {
      guard let entry = HcJSON.parse(Data(bytes))?.object else { return }
      tree.record(entry)
      if let id = entry["id"]?.string, feed(&projection, entry) { fed.append(id) }
    }
  }
  guard let kept = tree.currentBranch(), !fed.allSatisfy(kept.contains) else { return projection }
  var current = TranscriptProjection()
  try forEachTranscriptLine(path: path) { bytes, _ in
    autoreleasepool {
      guard let entry = HcJSON.parse(Data(bytes))?.object, let id = entry["id"]?.string, kept.contains(id) else { return }
      _ = feed(&current, entry)
    }
  }
  return current
}

/// 一条记录的中立行喂给投影；这一条有没有出过行。
private func feed(_ projection: inout TranscriptProjection, _ entry: OmpRowDictionary.Record) -> Bool {
  let rows = OmpRowDictionary.rows(for: entry)
  for row in rows { projection.apply(row) }
  return !rows.isEmpty
}
