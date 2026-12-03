import Foundation
import GRPCCore
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// message-model 05 主缝：你说的话的占位（发送中 / 等待中）。
/// 手机发送（gRPC Send）与 Mods 上报（prompt / row）→ 实时会话台 → 进程内 bridge → 真实 gRPC 客户端的 OpenProjected 流。
/// 事件序列照 spec「实施记录 / 01」的实测顺序造：
/// - 插入：prompt.submit（带 turnId）→ queue（入队）→ delivery（composer）→ queue（吸收后的移除）；
/// - 转成下一轮：prompt.submit（带 turnId）→ queue（入队）→ turn_done → prompt 门同文用户行（没有新的 prompt.submit）；
/// - 撤回：prompt.submit（带 turnId）→ queue（入队）→ queue（popAll）。
@Suite
struct ProjectedPlaceholderTests {

  let mods = ModsLiveChannelTests()
  let base = HcChatSourceTests()

  typealias View = ProjectedInProgressTests.ClientView

  /// 进行中区域里的占位：`发送中:原文` / `等待中:原文`（编号由服务端定，不比）。
  static func placeholders(_ view: View) -> [String] {
    view.liveBlocks.compactMap { block in
      guard case .user(let user) = block.kind else { return nil }
      return (user.waiting ? "等待中:" : "发送中:") + user.text
    }
  }

  static func entries(_ view: View) -> [String] {
    view.entries.map(ProjectedOpenTests.shape)
  }

  /// Mods 的 prompt 上报（prompt.submit 的原文）；`queued` = 事件带着 turnId（回复进行中说的）。
  /// `agentId`（Mods 0.11.0 起）：子代理的输入带它。
  static func prompt(
    _ world: ModsLiveChannelTests.World, _ text: String, queued: Bool, agentId: String? = nil
  ) -> ModsReport {
    world.report([
      "v": 1, "ev": "prompt", "sid": .string(world.sessionId), "term": "t1", "t": 1, "agentId": world.str(agentId),
      "prompt": .string(UUID().uuidString), "text": .string(text), "queued": .bool(queued),
    ])
  }

  static func send(_ world: ModsLiveChannelTests.World, _ text: String) async throws {
    _ = try await world.chat.send(.with {
      $0.terminal = "t1"
      $0.text = text
    })
  }

  /// 等到客户端镜像满足条件（最多 5 秒），交出那一刻的镜像。
  static func view(_ stream: ProjectedLiveTests.Stream, until done: @escaping @Sendable (View) -> Bool) async -> View {
    _ = await awaitUntil { done(View.apply(await stream.box.events)) }
    return View.apply(await stream.box.events)
  }

  static func turnStep(_ world: ModsLiveChannelTests.World, _ text: String, turn: String = "turn-1") -> ModsReport {
    world.delta(text, step: ModsStep(turn: turn, index: 0), block: 1, kind: .text)
  }

  // MARK: - 手机发送

  /// 手机点发送：两条打开会话的流都出「发送中」占位；那一行用户记录落盘后，占位撤掉、历史里追加正式那条（只一条）。
  @Test func phoneSendShowsOnEveryStreamUntilItsRowLands() async throws {
    try await mods.withWorld(lines: [base.userMsg("在吗", "0001")]) { world in
      await world.ingest([world.hello()])
      let phone = ProjectedLiveTests.open(world)
      let pad = ProjectedLiveTests.open(world)
      _ = await phone.events(1)
      _ = await pad.events(1)

      try await Self.send(world, "帮我看看日志")
      for stream in [phone, pad] {
        let sending = await Self.view(stream) { !Self.placeholders($0).isEmpty }
        #expect(Self.placeholders(sending) == ["发送中:帮我看看日志"])
      }

      await world.ingest([
        Self.prompt(world, "帮我看看日志", queued: false),
        ProjectedLiveTests.userRow(world, "u2", [ProjectedLiveTests.text("帮我看看日志")]),
      ])
      for stream in [phone, pad] {
        let landed = await Self.view(stream) { Self.entries($0).count == 2 && Self.placeholders($0).isEmpty }
        #expect(Self.entries(landed) == ["user u000 在吗", "user u2 帮我看看日志"])
        #expect(Self.placeholders(landed).isEmpty)
      }
      phone.close()
      pad.close()
    }
  }

  /// 同一句连发两次：两个占位，落盘一行只换掉先发的那个。
  @Test func sameTextSentTwicePairsOneByOne() async throws {
    try await mods.withWorld(lines: [base.userMsg("在吗", "0001")]) { world in
      await world.ingest([world.hello()])
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      try await Self.send(world, "好")
      // 末尾带个换行：终端里落盘的那行没有它，照样对得上
      try await Self.send(world, "好\n")
      let two = await Self.view(stream) { Self.placeholders($0).count == 2 }
      #expect(Self.placeholders(two) == ["发送中:好", "发送中:好\n"])

      await world.ingest([ProjectedLiveTests.userRow(world, "u2", [ProjectedLiveTests.text("好")])])
      let one = await Self.view(stream) { Self.entries($0).count == 2 }
      #expect(Self.placeholders(one) == ["发送中:好\n"])

      await world.ingest([ProjectedLiveTests.userRow(world, "u3", [ProjectedLiveTests.text("好")])])
      let none = await Self.view(stream) { Self.entries($0).count == 3 }
      #expect(Self.placeholders(none).isEmpty)
      stream.close()
    }
  }

  /// 发送没送到 hc：占位撤掉（手机自己的那句标失败、可重试）。
  @Test func failedSendLeavesNoPlaceholder() async throws {
    try await mods.withWorld(lines: [base.userMsg("在吗", "0001")], hcEnv: ["FAKE_FAIL_METHODS": "terminal.send"]) { world in
      await world.ingest([world.hello()])
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      await #expect(throws: RPCError.self) { try await Self.send(world, "发不出去") }
      // 整串、占位出现、送不到撤回——等三条都到了再看（只等一条会赶上「出现」那一拍）
      let events = await stream.events(3)
      #expect(events.count == 3)
      #expect(Self.placeholders(View.apply(events)).isEmpty)
      stream.close()
    }
  }

  /// 手机上发的命令（`/compact` 等）不出占位：它不落成一句话，挂上就再也撤不掉。
  @Test func commandFromPhoneMakesNoPlaceholder() async throws {
    try await mods.withWorld(lines: [base.userMsg("在吗", "0001")]) { world in
      await world.ingest([world.hello()])
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      try await Self.send(world, "/compact")
      await world.ingest([ProjectedLiveTests.response(world, "a1", [ProjectedLiveTests.text("压缩好了")])])
      let view = await Self.view(stream) { Self.entries($0).count == 2 }
      #expect(Self.entries(view).count == 2)
      #expect(Self.placeholders(view).isEmpty)
      stream.close()
    }
  }

  /// Mods 没为这条会话报到（没装、没 reload）：不记占位——没有 Mods 就等不到它落盘，占位会一直挂着。
  @Test func noPlaceholderWithoutMods() async throws {
    try await mods.withWorld(lines: [base.userMsg("在吗", "0001")]) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      try await Self.send(world, "有人吗")
      await world.ingest([ProjectedLiveTests.response(world, "a1", [ProjectedLiveTests.text("在")])])
      let view = await Self.view(stream) { Self.entries($0).count == 2 }
      #expect(Self.placeholders(view).isEmpty)
      stream.close()
    }
  }

  /// 后打开的流（另一台设备、或重开）：首条整串里就带着占位。
  @Test func streamOpenedLaterCarriesThePlaceholder() async throws {
    try await mods.withWorld(lines: [base.userMsg("在吗", "0001")]) { world in
      await world.ingest([world.hello()])
      let first = ProjectedLiveTests.open(world)
      _ = await first.events(1)
      try await Self.send(world, "稍等我一下")
      _ = await Self.view(first) { !Self.placeholders($0).isEmpty }

      let later = ProjectedLiveTests.open(world)
      let events = await later.events(1)
      guard case .list(let list) = events.first?.kind else {
        Issue.record("首条应是整串：\(events)")
        return
      }
      #expect(Self.placeholders(View.apply([.with { $0.list = list }])) == ["发送中:稍等我一下"])
      first.close()
      later.close()
    }
  }

  // MARK: - 回复中途说的（等待中）

  /// 插入（01 实测顺序）：等待中挂在末尾 → delivery 到达后占位撤掉、正式气泡出现在插入的位置；之后吸收后的移除不影响。
  @Test func steerWaitsThenAppearsWhereItWasInserted() async throws {
    try await mods.withWorld(lines: [base.userMsg("跑一下测试", "0001")]) { world in
      await world.ingest([world.hello()])
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      await world.ingest([
        Self.turnStep(world, "好的，我先跑"),
        Self.prompt(world, "顺便看下覆盖率", queued: true),
        ProjectedLiveTests.queue(world, "顺便看下覆盖率"),
      ])
      let waiting = await Self.view(stream) { !Self.placeholders($0).isEmpty }
      #expect(Self.placeholders(waiting) == ["等待中:顺便看下覆盖率"])
      // 等待中排在进行中区域最后（Claude 正在说的那段之后）；光标仍贴着 Claude 正在写的正文，不被占位挡掉
      if case .user = waiting.liveBlocks.last?.kind {} else { Issue.record("占位应在末尾：\(waiting.liveBlocks)") }
      #expect(ProjectedInProgressTests.cursorShape(waiting.cursor) == "reply@live:\(waiting.liveBlocks.first?.id ?? "")")

      await world.ingest([
        ProjectedInProgressTests.stepResponse(world, "a1", [ProjectedLiveTests.text("好的，我先跑")]),
        ProjectedLiveTests.delivery(world, "q1", rendered: ProjectedLiveTests.steerRendering("顺便看下覆盖率")),
      ])
      let inserted = await Self.view(stream) { Self.entries($0).count == 3 && Self.placeholders($0).isEmpty }
      #expect(Self.entries(inserted) == ["user u000 跑一下测试", "ai a1 好的，我先跑", "user q1 顺便看下覆盖率"])
      #expect(Self.placeholders(inserted).isEmpty)
      // 吸收后的移除（插入后约 20 毫秒同文的 queue 门事件）：什么都不变
      await world.ingest([ProjectedLiveTests.queue(world, "顺便看下覆盖率"), Self.turnStep(world, "，覆盖率也看")])
      let after = await Self.view(stream) { $0.liveBlocks.count == 1 }
      #expect(Self.entries(after) == Self.entries(inserted))
      #expect(Self.placeholders(after).isEmpty)
      stream.close()
    }
  }

  /// 同一句插话说了两次：第一句被插入后，它那条「吸收后的移除」不会把还在等的第二句当撤回去掉。
  @Test func absorbedRemovalDoesNotWithdrawTheSecondSameSteer() async throws {
    try await mods.withWorld(lines: [base.userMsg("跑一下测试", "0001")]) { world in
      await world.ingest([world.hello()])
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      await world.ingest([
        Self.turnStep(world, "在跑"),
        Self.prompt(world, "继续", queued: true),
        ProjectedLiveTests.queue(world, "继续"),
        Self.prompt(world, "继续", queued: true),
        ProjectedLiveTests.queue(world, "继续"),
        ProjectedLiveTests.delivery(world, "q1", rendered: ProjectedLiveTests.steerRendering("继续")),
        ProjectedLiveTests.queue(world, "继续"),
      ])
      let view = await Self.view(stream) { Self.entries($0).count == 2 }
      #expect(Self.placeholders(view) == ["等待中:继续"])
      stream.close()
    }
  }

  /// 手机上回复中途发的：先「发送中」，prompt.submit（带 turnId）到了变「等待中」，插入后同样换成正式气泡。
  @Test func phoneSteerGoesFromSendingToWaitingToInserted() async throws {
    try await mods.withWorld(lines: [base.userMsg("跑一下测试", "0001")]) { world in
      await world.ingest([world.hello(), Self.turnStep(world, "在跑")])
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      try await Self.send(world, "跑完告诉我")
      let sending = await Self.view(stream) { !Self.placeholders($0).isEmpty }
      #expect(Self.placeholders(sending) == ["发送中:跑完告诉我"])

      // prompt.submit 带着 turnId 一到就是等待中（不等 queue 门的入队）
      await world.ingest([Self.prompt(world, "跑完告诉我", queued: true)])
      let waiting = await Self.view(stream) { Self.placeholders($0) == ["等待中:跑完告诉我"] }
      #expect(Self.placeholders(waiting) == ["等待中:跑完告诉我"])
      await world.ingest([ProjectedLiveTests.queue(world, "跑完告诉我")])

      await world.ingest([ProjectedLiveTests.delivery(world, "q1", rendered: ProjectedLiveTests.steerRendering("跑完告诉我"))])
      let inserted = await Self.view(stream) { Self.placeholders($0).isEmpty }
      #expect(Self.placeholders(inserted).isEmpty)
      #expect(Self.entries(inserted).last == "user q1 跑完告诉我")
      stream.close()
    }
  }

  /// 转成下一轮（01 实测顺序）：这一轮结束时占位还在；turn_done 之后 prompt 门同文的用户行到了才取代。
  @Test func steerThatBecomesTheNextTurnStaysUntilItsRowLands() async throws {
    try await mods.withWorld(lines: [base.userMsg("写首诗", "0001")]) { world in
      await world.ingest([world.hello()])
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      await world.ingest([
        Self.turnStep(world, "春眠不觉晓"),
        Self.prompt(world, "再写一首", queued: true),
        ProjectedLiveTests.queue(world, "再写一首"),
        ProjectedInProgressTests.stepResponse(world, "a1", [ProjectedLiveTests.text("春眠不觉晓")]),
        world.turnDone(),
      ])
      let ended = await Self.view(stream) { $0.cursor.replying == false && Self.entries($0).count == 2 }
      #expect(Self.placeholders(ended) == ["等待中:再写一首"])

      await world.ingest([ProjectedLiveTests.userRow(world, "u2", [ProjectedLiveTests.text("再写一首")])])
      let next = await Self.view(stream) { Self.placeholders($0).isEmpty }
      #expect(Self.entries(next) == ["user u000 写首诗", "ai a1 春眠不觉晓", "user u2 再写一首"])
      stream.close()
    }
  }

  /// 排队的两句一起转成下一轮、合成一行落盘（按换行拼）：两个占位一起撤。
  @Test func queuedLinesLandingAsOneRowReplaceTheirPlaceholdersTogether() async throws {
    try await mods.withWorld(lines: [base.userMsg("写首诗", "0001")]) { world in
      await world.ingest([world.hello()])
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      await world.ingest([
        Self.turnStep(world, "春眠不觉晓"),
        Self.prompt(world, "再写一首", queued: true),
        ProjectedLiveTests.queue(world, "再写一首"),
        Self.prompt(world, "要七言", queued: true),
        ProjectedLiveTests.queue(world, "要七言"),
        world.turnDone(),
      ])
      _ = await Self.view(stream) { Self.placeholders($0).count == 2 && !$0.cursor.replying }
      await world.ingest([ProjectedLiveTests.userRow(world, "u2", [ProjectedLiveTests.text("再写一首\n要七言")])])
      let next = await Self.view(stream) { Self.placeholders($0).isEmpty }
      #expect(Self.placeholders(next).isEmpty)
      #expect(Self.entries(next).last == "user u2 再写一首\n要七言")
      stream.close()
    }
  }

  /// 撤回（01 实测顺序）：还在等待中又来一条同文的 queue 门事件（popAll）→ 立刻去掉，不等这一轮结束。
  @Test func withdrawnSteerDisappearsAtOnce() async throws {
    try await mods.withWorld(lines: [base.userMsg("写首诗", "0001")]) { world in
      await world.ingest([world.hello()])
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      await world.ingest([
        Self.turnStep(world, "春眠不觉晓"),
        Self.prompt(world, "算了别写了", queued: true),
        ProjectedLiveTests.queue(world, "算了别写了"),
      ])
      _ = await Self.view(stream) { !Self.placeholders($0).isEmpty }
      await world.ingest([ProjectedLiveTests.queue(world, "算了别写了")])
      let withdrawn = await Self.view(stream) { Self.placeholders($0).isEmpty }
      #expect(Self.placeholders(withdrawn).isEmpty)
      #expect(withdrawn.cursor.replying)
      #expect(Self.entries(withdrawn) == ["user u000 写首诗"])
      stream.close()
    }
  }

  /// 兜底：这一轮结束后一直没配上的占位，下一轮开始时去掉。
  @Test func unmatchedPlaceholderIsDroppedWhenTheNextTurnStarts() async throws {
    try await mods.withWorld(lines: [base.userMsg("写首诗", "0001")]) { world in
      await world.ingest([world.hello()])
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      await world.ingest([
        Self.turnStep(world, "春眠不觉晓"),
        Self.prompt(world, "对不上的那句", queued: true),
        ProjectedLiveTests.queue(world, "对不上的那句"),
        world.turnDone(),
      ])
      let ended = await Self.view(stream) { $0.cursor.replying == false && !Self.placeholders($0).isEmpty }
      #expect(Self.placeholders(ended) == ["等待中:对不上的那句"])

      await world.ingest([Self.turnStep(world, "下一轮", turn: "turn-2")])
      let next = await Self.view(stream) { Self.placeholders($0).isEmpty }
      #expect(Self.placeholders(next).isEmpty)
      stream.close()
    }
  }

  /// 引擎自己的排队（任务通知、REPL 事件）不出占位；空闲时在 Mac 上敲的（不带 turnId）也不出——它马上就落盘。
  @Test func engineQueueAndIdleTypingMakeNoPlaceholder() async throws {
    try await mods.withWorld(lines: [base.userMsg("写首诗", "0001")]) { world in
      await world.ingest([world.hello()])
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      await world.ingest([
        Self.prompt(world, "空闲时敲的", queued: false),
        Self.turnStep(world, "春眠不觉晓"),
        ProjectedLiveTests.queue(world, "<task-notification>done</task-notification>"),
        ProjectedLiveTests.queue(world, "<event kind=\"repl-status\">ok</event>"),
        ProjectedInProgressTests.stepResponse(world, "a1", [ProjectedLiveTests.text("春眠不觉晓")]),
      ])
      let view = await Self.view(stream) { Self.entries($0).count == 2 }
      #expect(Self.placeholders(view).isEmpty)
      stream.close()
    }
  }

  /// 回复中途 Mods 报来的输入与历史同一口径（mods-live-channel 05 迁来）：后台任务通知、剥掉系统标签后只剩空白的，
  /// 都不是你说的话，不出「等待中」；随后一句真话照常出。
  @Test func promptsThatAreNotSpeechMakeNoPlaceholder() async throws {
    try await mods.withWorld(lines: [base.userMsg("跑一下测试", "0001")]) { world in
      await world.ingest([world.hello()])
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      await world.ingest([
        Self.turnStep(world, "好的，我先跑"),
        Self.prompt(world, "[SYSTEM NOTIFICATION]\n<task-notification>完成</task-notification>", queued: true),
        Self.prompt(world, "<system-reminder>x</system-reminder> \n", queued: true),
        Self.prompt(world, "留下", queued: true),
      ])
      let waiting = await Self.view(stream) { !Self.placeholders($0).isEmpty }
      #expect(Self.placeholders(waiting) == ["等待中:留下"])
      stream.close()
    }
  }
}
