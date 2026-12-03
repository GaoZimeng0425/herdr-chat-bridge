import Foundation
import HerdrBridgeKitProto

/// 按引用从会话文件取行（message-model 08 取图、tool-detail 取工具调用详情）。打开会话那次整读时记下要按引用取的行
/// 在文件里的位置（`offsets`：带图片的行、带工具调用 / 结果的行）；之后才写进文件的行（Mods 实时送来的）从那次读到的末尾
/// （`endOffset`）往后找。不缓存行的内容：每次现读那一行。
struct ProjectedFileSource: Sendable {
  let path: String
  /// 打开时读到的、按引用取的行：uuid → 这一行在文件里的字节偏移
  let offsets: [String: Int]
  /// 打开时读到哪儿
  let endOffset: Int

  /// 取回引用的那张图（原始字节 + 格式）。那一行 / 那一块不在或不是图片 → nil；文件读不了 → 抛出。
  func image(_ ref: Bridge_V1_ImageRef) throws -> (data: Data, mediaType: String)? {
    guard let row = try row(ref.rowID), let blocks = row["message"]?["content"]?.array,
      blocks.indices.contains(Int(ref.block))
    else { return nil }
    var block = blocks[Int(ref.block)]
    if ref.hasInner {
      guard let inner = block["content"]?.array, inner.indices.contains(Int(ref.inner)) else { return nil }
      block = inner[Int(ref.inner)]
    }
    guard let source = ImageRefValue.base64Source(block), let encoded = source["data"]?.string,
      let data = Data(base64Encoded: encoded)
    else { return nil }
    return (data, source["media_type"]?.string ?? "")
  }

  /// 找到这一行（按 uuid 认）：先按打开时记下的位置读，对不上（文件被改写）或没记过就从打开时的末尾往后找。
  func row(_ uuid: String) throws -> [String: HcJSON]? {
    if let offset = offsets[uuid], let line = try readTranscriptLine(path: path, at: offset),
      let row = HcJSON.parse(line)?.object, row["uuid"]?.string == uuid
    {
      return row
    }
    let needle = Data(uuid.utf8)
    var found: [String: HcJSON]?
    try forEachTranscriptLine(path: path, from: endOffset) { bytes, _ in
      guard found == nil, bytes.range(of: needle) != nil, topLevelStringFields(["uuid"], in: bytes)["uuid"] == uuid
      else { return }
      found = HcJSON.parse(Data(bytes))?.object
    }
    return found
  }
}
