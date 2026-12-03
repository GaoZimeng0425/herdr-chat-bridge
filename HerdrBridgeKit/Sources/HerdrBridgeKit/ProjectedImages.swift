import Foundation
import HerdrBridgeKitProto

/// 图片引用（message-model 08）：整串里不带图片数据，只说它在会话文件的哪一行、第几块，以及格式与大小。
/// 两种位置（01 实测）：你粘贴的图在用户行正文的顶层块（`inner == nil`）；工具看的图在工具结果块里面一层
/// （`block` = 工具结果块的下标，`inner` = 它 content 里的下标）。读文件与 Mods 实时两条路给出的引用相同：
/// Mods 把图片数据省略、留下 `length`（原 base64 长度），文件里是 `data` 本身。
public struct ImageRefValue: Equatable, Sendable {
  let rowId: String
  let block: Int
  let inner: Int?
  let mediaType: String
  /// 约略字节数：base64 长度 × 3 / 4（Mods 那一路只知道长度，不知道末尾补了几个 =）
  let bytes: Int

  /// base64 来源的图片块的 source（文件里带 `data`，Mods 送来的带 `length`）；别的块 → nil。
  static func base64Source(_ block: HcJSON) -> HcJSON? {
    guard block["type"]?.string == "image", let source = block["source"], source["type"]?.string == "base64" else {
      return nil
    }
    return source
  }

  /// 这一块是不是 base64 来源的图片块；是就给出引用。
  static func of(_ block: HcJSON, rowId: String, block index: Int, inner: Int? = nil) -> ImageRefValue? {
    guard let source = base64Source(block) else { return nil }
    let length = source["data"]?.string?.utf8.count ?? source["length"]?.double.map { Int($0) } ?? 0
    return ImageRefValue(
      rowId: rowId, block: index, inner: inner, mediaType: source["media_type"]?.string ?? "", bytes: length * 3 / 4)
  }

  /// 用户行正文顶层的图片（你粘贴的）。
  static func topLevel(_ blocks: [HcJSON], rowId: String) -> [ImageRefValue] {
    blocks.enumerated().compactMap { of($0.element, rowId: rowId, block: $0.offset) }
  }

  /// 工具结果块里面一层的图片（工具看的：Code Mode 下在 Poll 的结果里，普通 Read 的结果里直接是图片块）。
  static func inToolResults(_ blocks: [HcJSON], rowId: String) -> [ImageRefValue] {
    blocks.enumerated().flatMap { index, block -> [ImageRefValue] in
      guard block["type"]?.string == "tool_result", let inner = block["content"]?.array else { return [] }
      return inner.enumerated().compactMap { of($0.element, rowId: rowId, block: index, inner: $0.offset) }
    }
  }

  /// 这一行（文件里的样子）带不带图片：建取图索引用。
  static func rowHasImages(_ row: [String: HcJSON]) -> Bool {
    guard let uuid = row["uuid"]?.string, let blocks = row["message"]?["content"]?.array else { return false }
    return !topLevel(blocks, rowId: uuid).isEmpty || !inToolResults(blocks, rowId: uuid).isEmpty
  }
}

func toProto(_ ref: ImageRefValue) -> Bridge_V1_ImageRef {
  .with {
    $0.rowID = ref.rowId
    $0.block = Int32(clamping: ref.block)
    if let inner = ref.inner { $0.inner = Int32(clamping: inner) }
    $0.mediaType = ref.mediaType
    $0.bytes = Int64(ref.bytes)
  }
}
