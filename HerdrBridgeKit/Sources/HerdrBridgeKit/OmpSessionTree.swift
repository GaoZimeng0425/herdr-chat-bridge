import Foundation

/// omp 会话的树（agent-adapters 06）：omp 会话文件里的记录按 `parentId` 连成一棵树，当前分支的选择照 omp 自己读会话的算法
/// （`src/session/session-context.ts` 的 `buildSessionContext`、`src/session/session-entries.ts` 的 `resolveSessionLeafId`，
/// omp 19.4.1–19.4.4 核对）。回退（rewind）在同一句用户输入下留下被放弃的那一支；标题模型的用量记录这类旁支记录
/// 挂在别的节点下、不在当前分支上。投影只看到当前分支上的那一线中立行。
///
/// 1. 叶子 = 最后一条记录：它带 `activeLeafId`（写在旁支上的记录记下的「当时的叶子」）就用那个，没有就取它自己；
///    那个编号在文件里找不到，退到最后一条「自己选中自己」的记录；为 null（叶子被清空）= 没有叶子。
/// 2. 从叶子顺 `parentId` 往上走到根，走过的是当前分支（成环就停；父节点不在文件里，就断在那里）。
/// 3. `/clear` 写下的 `reset_boundary`：分支上最后一个之后才是 omp 现在显示的对话，之前的整段不取。
struct OmpSessionTree: Sendable {
  private struct Node: Sendable {
    var parent: String?
    var isResetBoundary: Bool
  }

  private var nodes: [String: Node] = [:]
  /// 最后一条「自己选中自己」的记录（没带 `activeLeafId`，或带的就是自己的编号）。
  private var lastSelfSelected: String?
  /// 最后一条记录：编号与它带的 `activeLeafId`（nil = 没带这个键）。
  private var last: (id: String, capturedLeaf: HcJSON?)?

  /// 记下一条记录在树上的位置。同一编号记了两遍，后一条算（omp 读的时候也是后者覆盖前者）。
  mutating func record(_ entry: OmpRowDictionary.Record) {
    guard let id = entry["id"]?.string else { return }
    let captured = entry["activeLeafId"]
    nodes[id] = Node(parent: entry["parentId"]?.string, isResetBoundary: entry["type"]?.string == "reset_boundary")
    if (captured ?? .string(id)).string == id { lastSelfSelected = id }
    last = (id, captured)
  }

  /// 当前分支上的记录编号；空集 = 没有对话（叶子被清空，或哪一条都当不成叶子）；
  /// nil = 没有可选的（文件里没有带编号的记录），照收。
  func currentBranch() -> Set<String>? {
    guard let last else { return nil }
    var leaf = (last.capturedLeaf ?? .string(last.id)).string
    if let picked = leaf, picked != last.id, nodes[picked] == nil { leaf = lastSelfSelected }
    guard let leaf, nodes[leaf] != nil else { return [] }
    var path: [String] = []
    var seen: Set<String> = []
    var current: String? = leaf
    while let id = current, !seen.contains(id) {
      seen.insert(id)
      path.append(id)
      current = nodes[id]?.parent
    }
    // path 是从叶子往根走的，先转回文件先后，再砍掉最后一个重置边界及其之前的
    path.reverse()
    if let boundary = path.lastIndex(where: { nodes[$0]?.isResetBoundary == true }) {
      path.removeSubrange(...boundary)
    }
    return Set(path)
  }
}
