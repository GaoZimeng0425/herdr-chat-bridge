import Foundation

/// 当前分支（message-model 06，照 Claude Code 自己的读法）：会话文件是一棵树——改写 / 回退留下被放弃的那支，
/// 并行或流式的工具结果挂在各自那行调用下、不在主干上。投影只取当前分支：
///
/// 1. 叶子 = 文件里最后一行用户 / 助手行（Claude Code 取最新的用户 / 助手叶子）；从它顺 `parentUuid` 往上走，
///    压缩边界（`parentUuid` 为 null）改走 `logicalParentUuid` 接上压缩前的内容。
/// 2. 叶子之后写的行（附件、系统行，例如刚插进这一轮的排队附件）祖先是叶子的也算。
/// 3. 补回兄弟行：与主干上的助手行同一 `message.id` 的助手行（同一条回复拆成的多行），以及回答这些行里工具调用的工具结果行。
/// 4. 链断了（父行不在文件里）：断点之前的行全部保留（按文件先后兜底）；成环就停。整行没有 `parentUuid` 键的
///    （不是真实形状）当作接在文件里上一行后面。
///
/// 顺序仍是文件先后（链序本来就是文件序的子序列），这里只给「哪些行在当前分支上」。没有 uuid 的行不在树上，投影也不认。
struct TranscriptBranch: Sendable {

  private struct Node: Sendable {
    var parent: String?
    var logicalParent: String?
    var order: Int
    var isTurn: Bool
    var messageId: String?
    var toolUses: [String]
    var toolResults: [String]
  }

  private var nodes: [String: Node] = [:]
  private var order: [String] = []

  /// 记下一行（整行解析过的）。同一 uuid 只认第一次（与投影同一口径）。
  mutating func record(_ row: [String: HcJSON]) {
    guard row["isSidechain"]?.bool != true, let uuid = row["uuid"]?.string else { return }
    let type = row["type"]?.string
    let blocks = row["message"]?["content"]?.array ?? []
    // 真实会话里每一行都带 parentUuid（根是 null）；整个键都没有的行（手写的、更老的格式）当作接在上一行后面
    let parent = row.keys.contains("parentUuid") ? row["parentUuid"]?.string : order.last
    record(
      uuid: uuid, parent: parent, logicalParent: row["logicalParentUuid"]?.string,
      isTurn: type == "user" || type == "assistant",
      messageId: type == "assistant" ? row["message"]?["id"]?.string : nil,
      toolUses: blocks.compactMap { $0["type"]?.string == "tool_use" ? $0["id"]?.string : nil },
      toolResults: blocks.compactMap { $0["type"]?.string == "tool_result" ? $0["tool_use_id"]?.string : nil })
  }

  /// 记下一行（只扫了顶层字段的：投影不认的附件、系统行，只需要它们在树上的位置）。
  mutating func record(uuid: String, parent: String?, logicalParent: String?) {
    record(uuid: uuid, parent: parent, logicalParent: logicalParent, isTurn: false, messageId: nil, toolUses: [], toolResults: [])
  }

  private mutating func record(
    uuid: String, parent: String?, logicalParent: String?, isTurn: Bool, messageId: String?,
    toolUses: [String], toolResults: [String]
  ) {
    guard nodes[uuid] == nil else { return }
    nodes[uuid] = Node(
      parent: parent, logicalParent: logicalParent, order: order.count, isTurn: isTurn, messageId: messageId,
      toolUses: toolUses, toolResults: toolResults)
    order.append(uuid)
  }

  /// 当前分支上的行；nil = 没有可选的（文件里没有用户 / 助手行），全部照收。
  func currentBranch() -> Set<String>? {
    guard let leaf = order.last(where: { nodes[$0]?.isTurn == true }), let leafNode = nodes[leaf] else { return nil }
    var kept: Set<String> = []
    var current: String? = leaf
    while let uuid = current, !kept.contains(uuid) {
      guard let node = nodes[uuid] else {
        // 链断了：断点之前的行按文件先后全收
        let cut = kept.compactMap { nodes[$0]?.order }.min() ?? order.count
        kept.formUnion(order[..<cut])
        break
      }
      kept.insert(uuid)
      current = node.parent ?? node.logicalParent
    }
    for uuid in order[(leafNode.order + 1)...] {
      guard let node = nodes[uuid], let up = node.parent ?? node.logicalParent, kept.contains(up) else { continue }
      kept.insert(uuid)
    }
    let replies = Set(kept.compactMap { nodes[$0]?.messageId })
    for uuid in order where !kept.contains(uuid) {
      if let id = nodes[uuid]?.messageId, replies.contains(id) { kept.insert(uuid) }
    }
    let calls = Set(kept.flatMap { nodes[$0]?.toolUses ?? [] })
    for uuid in order where !kept.contains(uuid) {
      if nodes[uuid]?.toolResults.contains(where: calls.contains) == true { kept.insert(uuid) }
    }
    return kept
  }
}
