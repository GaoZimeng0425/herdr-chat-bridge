import Foundation
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// message-model 06 主缝：会话文件（真实形状的夹具，Claude Code 2.1.333）→ 进程内 bridge → OpenProjected 首条整串。
/// 当前分支（从最新叶子顺 parentUuid 往上、补回兄弟行、被放弃的分支不进结果）、压缩衔接与提示行。
@Suite
struct ProjectedBranchesTests {

  let base = HcChatSourceTests()
  let open = ProjectedOpenTests()

  func shapes(_ lines: [String]) async throws -> [String] {
    try await base.withServer(lines: lines) { server, _, _ in
      try await open.openList(server)?.entries.map(ProjectedOpenTests.shape) ?? []
    }
  }

  /// 改写 / 回退过的会话只显示当前分支：被放弃的那支（提问、回复、工具卡）与发出后马上改写掉的那句都不出；顺序是文件先后。
  @Test func rewrittenSessionShowsOnlyTheCurrentBranch() async throws {
    let got = try await shapes(ProjectionFixture.rewind)
    #expect(got == [
      "user r002 给报表页加一个导出按钮",
      "ai r003 好，我加一个导出按钮。",
      "user r010 导出成 Excel",
      "ai r011 好，改成导出 Excel。",
      "user r014 好",
      "ai r015 收到。",
    ])
  }

  /// 刚插进这一轮的排队附件在文件末尾、还没有回复（叶子之后写的行，祖先是叶子）：照样在当前分支上。
  @Test func steerJustInsertedAtTheEndIsOnTheBranch() async throws {
    let got = try await shapes(Array(ProjectionFixture.lines.prefix(20)))
    #expect(got.last == "user p016 顺便把颜色也换成主题色")
  }

  /// 链断了（父行不在文件里，例如从别处接续的会话）：断点之前的行按文件先后全收，断点之后照常只取当前分支。
  @Test func brokenChainFallsBackToFileOrderBeforeTheBreak() async throws {
    let lines = ProjectionFixture.rewind.map {
      $0.contains("\"uuid\":\"r010-") ? $0.replacingOccurrences(of: "\"parentUuid\":\"r004-", with: "\"parentUuid\":\"gone-") : $0
    }
    let got = try await shapes(lines)
    #expect(got == [
      "user r002 给报表页加一个导出按钮",
      "ai r003 好，我加一个导出按钮。",
      "user r005 导出成 CSV",
      "ai r006 [Bash 导出 CSV ok:wrote report.csv]",
      "ai r008 已导出成 CSV。",
      "user r010 导出成 Excel",
      "ai r011 好，改成导出 Excel。",
      "user r014 好",
      "ai r015 收到。",
    ])
  }

  /// 并行工具：同一条回复拆成多行、结果挂在各自那行调用下（不在叶子往上的那条链上）——结果一个不丢；
  /// 打断（正文中途、工具调用中途）与 API 出错各出一行提示。
  @Test func parallelToolResultsAndNotices() async throws {
    let got = try await shapes(ProjectionFixture.notices)
    #expect(got == [
      "user n001 看看这三个文件",
      "ai n002 我并行看三个文件。|[Bash 看 a ok:a 的内容]|[Bash 看 b ok:b 的内容]|[Bash 看 c ok:c 的内容]",
      "ai n008 [Grep . ok:No matches found]",
      "ai n013 三个文件都看完了。",
      "user n015 写一份总结",
      "ai n016 总结如下：第一",
      "notice n017 interrupted",
      "user n018 跑一下测试",
      "ai n019 [Bash 跑测试 error:[Request interrupted by user for tool use]]",
      "notice n021 interrupted",
      "user n023 继续",
      "notice n024 apiError API Error: Connection lost mid-response. The response above may be incomplete.",
      "user n025 再试一次",
      "ai n026 重试成功，测试全过。",
    ])
  }

  /// 实时一侧：打断标记、API 出错（Mods 转发的行不带 isApiErrorMessage，认合成的纯文字行）各接一行提示；
  /// 合成的「No response requested.」照常是 AI 正文。
  @Test func liveInterruptAndApiErrorAreNotices() async throws {
    let mods = ModsLiveChannelTests()
    try await mods.withWorld(lines: []) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      await world.ingest([
        ProjectedLiveTests.response(world, "a1", [ProjectedLiveTests.text("总结如下：第一")]),
        ProjectedLiveTests.userRow(world, "i1", [ProjectedLiveTests.text("[Request interrupted by user]")]),
        ProjectedLiveTests.userRow(world, "u1", [ProjectedLiveTests.text("继续")]),
        Self.synthetic(world, "e1", "API Error: Connection lost mid-response. The response above may be incomplete."),
        ProjectedLiveTests.userRow(world, "u2", [ProjectedLiveTests.text("")]),
        Self.synthetic(world, "n1", "No response requested."),
      ])
      let got = await stream.shapes(6)
      #expect(got == [
        "list[]", "+ai a1 总结如下：第一", "+notice i1 interrupted", "+user u1 继续",
        "+notice e1 apiError API Error: Connection lost mid-response. The response above may be incomplete.",
        "+ai n1 No response requested.",
      ])
      stream.close()
    }
  }

  /// 提示行是历史末条、Claude 又开始回复（正文还没出字）：光标单独一行，不贴在提示行上。
  @Test func cursorAfterANoticeStandsAlone() async throws {
    let mods = ModsLiveChannelTests()
    try await mods.withWorld(lines: []) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      await world.ingest([
        ProjectedLiveTests.userRow(world, "i1", [ProjectedLiveTests.text("[Request interrupted by user]")]),
        world.delta(""),
      ])
      let got = await stream.shapes(3)
      #expect(got == ["list[]", "+notice i1 interrupted", "live[]@reply@alone"])
      stream.close()
    }
  }

  /// 斜杠命令那一行（用户拍板 2026-12-03）：显示成「/命令名 参数」的用户气泡，没参数就只有命令名；
  /// 命令的 caveat 说明与本地命令的回显不出。
  @Test func slashCommandsShowAsNameAndArgs() async throws {
    let mods = ModsLiveChannelTests()
    try await mods.withWorld(lines: []) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      await world.ingest([
        ProjectedLiveTests.userRow(world, door: "command", "c1", [ProjectedLiveTests.text("<local-command-caveat>Caveat: …</local-command-caveat>")]),
        ProjectedLiveTests.userRow(world, door: "command", "m1", [ProjectedLiveTests.text("<command-name>/status</command-name>\n            <command-message>status</command-message>\n            <command-args></command-args>")]),
        ProjectedLiveTests.userRow(world, door: "command", "o1", [ProjectedLiveTests.text("<local-command-stdout>Status dialog dismissed</local-command-stdout>")]),
        ProjectedLiveTests.userRow(world, door: "command", "r1", [ProjectedLiveTests.text("<command-message>review</command-message>\n<command-name>/review</command-name>\n<command-args>123  </command-args>")]),
      ])
      #expect(await stream.shapes(3) == ["list[]", "+user m1 /status", "+user r1 /review 123"])
      try await Task.sleep(for: .milliseconds(100))
      #expect(await stream.box.count == 3)
      stream.close()
    }
  }

  /// Mods 转发的合成助手行（response 门，origin.model 是 <synthetic>）。
  static func synthetic(_ world: ModsLiveChannelTests.World, _ uuid: String, _ text: String) -> ModsReport {
    ProjectedLiveTests.row(
      world, door: "response", uuid: uuid,
      message: ["type": "assistant", "role": "assistant", "content": [ProjectedLiveTests.text(text)]],
      origin: ["model": "<synthetic>"])
  }

  /// 手动压缩（实时）：command 门送来 `/compact` 那一行（压缩已完成）时，bridge 等会话文件写出后去尾部补读
  /// Mods 看不到的行——边界处接一行「已压缩上下文」，摘要、命令两行、回显都不出；之后的行照常接上。文件晚写也等得到。
  @Test(arguments: [0, 400])
  func manualCompactionCatchesUpFromTheFileTail(fileDelayMs: Int) async throws {
    let lines = ProjectionFixture.compaction
    let mods = ModsLiveChannelTests()
    try await mods.withWorld(lines: Array(lines.prefix(6))) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      // Mods 看得到的只有命令两行（caveat、/compact），在压缩完成那一刻
      let doors = ModsDoorSimulator.reports(for: Array(lines[6..<13]), world: world)
      let writer = Task {
        try await Task.sleep(for: .milliseconds(fileDelayMs))
        try world.appendFile(Array(lines[6..<13]))
      }
      await world.ingest(doors)
      try await writer.value
      await world.ingest(ModsDoorSimulator.reports(for: [lines[13]], world: world))
      let got = await stream.shapes(4)
      #expect(got == [
        "list[user c001 先做 A / ai c002 A 做完了。 / user c004 再做 B / ai c005 B 做完了。]",
        "+notice c007 compacted",
        "+user c010 /compact",
        "+user c013 接着做 C",
      ])
      try await Task.sleep(for: .milliseconds(100))
      #expect(await stream.box.count == 4)
      stream.close()
    }
  }

  /// 手动压缩后文件迟迟没写出（等完了也没读到 `/compact` 那一行）：之后的行照常接上、不卡住，提示行等重开会话时出现。
  @Test func compactionTailThatNeverArrivesDoesNotStallTheFeed() async throws {
    let lines = ProjectionFixture.compaction
    let mods = ModsLiveChannelTests()
    try await mods.withWorld(lines: Array(lines.prefix(6)), compactionTailWaits: [.zero, .milliseconds(50)]) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      await world.ingest(ModsDoorSimulator.reports(for: Array(lines[6..<14]), world: world))
      let got = await stream.shapes(2)
      #expect(got == [
        "list[user c001 先做 A / ai c002 A 做完了。 / user c004 再做 B / ai c005 B 做完了。]",
        "+user c013 接着做 C",
      ])
      stream.close()

      try world.appendFile(Array(lines[6..<14]))
      let reopened = ProjectedLiveTests.open(world)
      let list = await reopened.shapes(1)
      #expect(list == [
        "list[user c001 先做 A / ai c002 A 做完了。 / user c004 再做 B / ai c005 B 做完了。 / notice c007 compacted / user c010 /compact / user c013 接着做 C]",
      ])
      reopened.close()
    }
  }

  /// 补读只接最后一道压缩边界起的行：打开之后、边界之前 Mods 没送来的行不在这一刻补（接在末尾位置就错了，
  /// 例如打开后发生过的自动压缩边界），重开时照文件出现。
  @Test func compactionTailStartsAtTheLastBoundary() async throws {
    let lines = ProjectionFixture.compaction
    let mods = ModsLiveChannelTests()
    try await mods.withWorld(lines: Array(lines.prefix(4))) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      try world.appendFile(Array(lines[4..<13]))
      await world.ingest(ModsDoorSimulator.reports(for: Array(lines[6..<14]), world: world))
      let got = await stream.shapes(4)
      #expect(got == [
        "list[user c001 先做 A / ai c002 A 做完了。 / user c004 再做 B]",
        "+notice c007 compacted",
        "+user c010 /compact",
        "+user c013 接着做 C",
      ])
      stream.close()
    }
  }

  /// command 门的 `/compact` 行没带 uuid（认不出文件里是哪一行）：不去补读——等也等不到，只会白白攒住之后的输入。
  @Test func compactCommandWithoutUuidDoesNotAskForTheTail() {
    let content = HcJSON.string("<command-name>/compact</command-name>\n            <command-message>compact</command-message>")
    var projection = TranscriptProjection()
    var dictionary = ClaudeRowDictionary()
    func send(_ uuid: String?) {
      for event in dictionary.events(from: ModsReport(sessionId: "s", event: .row(
        ModsRow(door: "command", uuid: uuid, message: ["type": "user", "role": "user", "content": content])))) {
        projection.apply(event)
      }
    }
    send(nil)
    #expect(projection.tailWanted == nil)
    send("c010")
    #expect(projection.tailWanted == "c010")
  }

  /// 压缩：边界经 logicalParentUuid 接上压缩前的内容，边界处出一行「已压缩上下文」；摘要、命令两行与 Compacted 回显不出。
  /// 自动压缩时这一轮的用户行在边界之前，照样接得上。
  @Test func compactionBoundariesShowOneNoticeAndKeepEarlierHistory() async throws {
    let got = try await shapes(ProjectionFixture.compaction)
    #expect(got == [
      "user c001 先做 A",
      "ai c002 A 做完了。",
      "user c004 再做 B",
      "ai c005 B 做完了。",
      "notice c007 compacted",
      "user c010 /compact",
      "user c013 接着做 C",
      "ai c014 C 做完了。",
      "user c016 再做 D",
      "notice c017 compacted",
      "ai c020 D 做完了。",
    ])
  }
}
