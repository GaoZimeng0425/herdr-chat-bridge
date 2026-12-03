import Foundation
import GRPCCore
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// message-model 08 主缝：图片。会话文件 + Mods 上报 → 进程内 bridge → 真实 gRPC 客户端：整串里只有图片引用（哪一行、第几块、
/// 格式、大小），客户端拿引用调 ImageProjected 取回图片原始字节；引用失效有明确的失败。
@Suite
struct ProjectedImagesTests {

  let mods = ModsLiveChannelTests()

  /// 夹具里三张图的原始数据（base64）：Poll 结果里那张、你粘贴的那张、普通 Read 结果里那张。
  static func fixtureImage(_ row: String) throws -> Data {
    let line = try #require(ProjectionFixture.images.first { $0.contains("\"uuid\":\"\(row)") })
    let start = try #require(line.range(of: "\"data\":\"")).upperBound
    let end = try #require(line[start...].firstIndex(of: "\""))
    return try #require(Data(base64Encoded: String(line[start..<end])))
  }

  func firstList(_ stream: ProjectedLiveTests.Stream) async -> Bridge_V1_ProjectedList? {
    guard case .list(let list) = await stream.events(1).first?.kind else { return nil }
    return list
  }

  /// 首条整串里的图片引用。
  func firstRefs(_ stream: ProjectedLiveTests.Stream) async -> [Bridge_V1_ImageRef] {
    Self.refs(await firstList(stream)?.entries ?? [])
  }

  func fetch(_ world: ModsLiveChannelTests.World, _ ref: Bridge_V1_ImageRef, terminal: String = "t1")
    async throws -> Bridge_V1_ProjectedImageReply
  {
    try await world.chat.imageProjected(.with { $0.terminal = terminal; $0.ref = ref }, options: CallOptions.defaults)
  }

  /// 整串里全部图片引用（按出现先后）。
  static func refs(_ entries: [Bridge_V1_ProjectedEntry]) -> [Bridge_V1_ImageRef] {
    entries.flatMap { entry -> [Bridge_V1_ImageRef] in
      switch entry.kind {
      case .user(let user): return user.images
      case .assistant(let ai): return ai.parts.compactMap { if case .image(let ref) = $0.kind { ref } else { nil } }
      default: return []
      }
    }
  }

  func expectUnavailable(_ body: () async throws -> Void) async {
    do {
      try await body()
      Issue.record("应当回 image_unavailable")
    } catch let error as RPCError {
      #expect(error.code == .failedPrecondition)
      #expect(error.message.hasPrefix("image_unavailable"))
    } catch {
      Issue.record("意外的错误 \(error)")
    }
  }

  // MARK: - 测试

  /// 打开会话：工具看的图（Poll 结果里面一层、普通 Read 结果里）各自一条只有图的 AI 条目，接在那次工具调用之后；你粘贴的图挂在你那句话上。
  /// 整串里只有引用，不带图片数据。
  @Test func openingGivesImageReferencesNotData() async throws {
    try await mods.withWorld(lines: ProjectionFixture.images) { world in
      let stream = ProjectedLiveTests.open(world)
      let list = try #require(await firstList(stream))
      #expect(list.entries.map(ProjectedOpenTests.shape) == [
        "user i001 截个图看看",
        "ai i004 [Read shot.png ok:]",
        "ai i007 [img i007 0.1 image/png 72]",
        "ai i008 截图里有一个按钮。",
        "user i009 [Image #1] 这张呢 [img i009 1.- image/jpeg 93]",
        "ai i011 [Read b.png ok:]",
        "ai i012 [img i012 0.0 image/png 72]",
        "ai i013 两张都看到了。",
      ])
      let wire = try list.serializedBytes() as Data
      for row in ["i007", "i009", "i012"] {
        #expect(wire.range(of: try Self.fixtureImage(row).base64EncodedData()) == nil, "整串里不该有 \(row) 的图片数据")
      }
      stream.close()
    }
  }

  /// 拿引用取图：回来的是会话文件里那张图的原始字节与格式。
  @Test func referenceFetchesTheImageBytes() async throws {
    try await mods.withWorld(lines: ProjectionFixture.images) { world in
      let stream = ProjectedLiveTests.open(world)
      let refs = await firstRefs(stream)
      #expect(refs.count == 3)
      for ref in refs {
        let reply = try await fetch(world, ref)
        #expect(reply.data == (try Self.fixtureImage(String(ref.rowID.prefix(4)))))
        #expect(reply.mediaType == ref.mediaType)
      }
      stream.close()
    }
  }

  /// 实时：Mods 送来的行图片数据已省略（只留格式与原长度），引用照样给出；那一行写进会话文件后就取得到图。
  @Test func liveRowsGiveReferencesAndFetchAfterTheFileIsWritten() async throws {
    try await mods.withWorld(lines: Array(ProjectionFixture.images.prefix(8))) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await firstList(stream)
      let pasted = try #require(HcJSON.parse(Data(ProjectionFixture.images[8].utf8))?.object)
      let blocks = try #require(pasted["message"]?["content"]?.array).map(ModsDoorSimulator.omitImageData)
      await world.ingest([ProjectedLiveTests.userRow(world, "i009-0000-4000-8000-000000000000", blocks)])
      let shown = ProjectedLiveTests.applied(await stream.events(2))
      #expect(shown.last.map(ProjectedOpenTests.shape) == "user i009 [Image #1] 这张呢 [img i009 1.- image/jpeg 93]")
      let ref = try #require(Self.refs(shown).last)

      // 会话文件还没写到这一行：明确的失败（手机显示失败、可重试）
      await expectUnavailable { _ = try await fetch(world, ref) }
      let handle = try FileHandle(forWritingTo: world.jsonl)
      try handle.seekToEnd()
      try handle.write(contentsOf: Data((ProjectionFixture.images[8] + "\n").utf8))
      try handle.close()
      #expect(try await fetch(world, ref).data == (try Self.fixtureImage("i009")))
      stream.close()
    }
  }

  /// 引用对不上（不是这条会话里的行、那一块不是图片）：image_unavailable。
  @Test func wrongReferenceIsUnavailable() async throws {
    try await mods.withWorld(lines: ProjectionFixture.images) { world in
      let stream = ProjectedLiveTests.open(world)
      let ref = try #require(await firstRefs(stream).first)
      var otherRow = ref
      otherRow.rowID = "not-in-this-session"
      await expectUnavailable { _ = try await fetch(world, otherRow) }
      var textBlock = ref
      textBlock.inner = 0
      await expectUnavailable { _ = try await fetch(world, textBlock) }
      stream.close()
    }
  }

  /// 会话换号（/clear、/resume）后拿旧引用来取、或这个终端上没有开着的新路流：image_unavailable（重开会话拿新的整串）。
  @Test func referenceExpiresWithTheStream() async throws {
    try await mods.withWorld(lines: ProjectionFixture.images) { world in
      let stream = ProjectedLiveTests.open(world)
      let ref = try #require(await firstRefs(stream).first)
      let newSid = "sess-new-\(UUID().uuidString.prefix(6))"
      try world.makePidFile(pid: world.base.pid, sid: newSid)
      await world.ingest([world.hello(sid: newSid)])
      #expect(await awaitUntil { stream.ended.value != nil })
      await expectUnavailable { _ = try await fetch(world, ref) }
      stream.close()
    }
  }

  /// 打开后会话文件被改写（位置全挪了）：按记下的位置读到的行对不上就不认，明确失败，绝不给出别的图。
  @Test func rewrittenFileIsUnavailableNeverAnotherImage() async throws {
    try await mods.withWorld(lines: ProjectionFixture.images) { world in
      let stream = ProjectedLiveTests.open(world)
      let ref = try #require(await firstRefs(stream).first)
      #expect(ref.rowID.hasPrefix("i007"))
      // 改写成另一份：i007 原来的位置上正好是另一行，结构相同（同一处有一张图），只是 uuid 与图不同
      let lines = ProjectionFixture.images
      let index = try #require(lines.firstIndex { $0.contains("\"uuid\":\"i007") })
      let other = lines[index].replacingOccurrences(of: "\"uuid\":\"i007", with: "\"uuid\":\"x007")
      let rewritten = (lines[..<index] + [other]).joined(separator: "\n") + "\n"
      try Data(rewritten.utf8).write(to: world.jsonl)
      await expectUnavailable { _ = try await fetch(world, ref) }
      stream.close()
    }
  }

  /// 未知终端 → NOT_FOUND。
  @Test func unknownTerminalIsNotFound() async throws {
    try await mods.withWorld(lines: []) { world in
      do {
        _ = try await fetch(world, .with { $0.rowID = "x" }, terminal: "nope")
        Issue.record("应当 NOT_FOUND")
      } catch let error as RPCError {
        #expect(error.code == .notFound)
      }
    }
  }
}
