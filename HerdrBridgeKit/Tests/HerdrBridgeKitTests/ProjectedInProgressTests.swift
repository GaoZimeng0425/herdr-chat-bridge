import Foundation
import GRPCCore
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// message-model 04 主缝：新路（OpenProjected）的进行中块与光标。
/// Mods 上报（delta / tool / hello / turn_done / row）→ 实时会话台 → 进程内 bridge → 真实 gRPC 客户端。
/// 断言外部可见的协议事件（list.live / live_delta / live_reset / appended / updated）和客户端应用后的状态。
@Suite
struct ProjectedInProgressTests {

  let mods = ModsLiveChannelTests()
  let base = HcChatSourceTests()

  // MARK: - 读事件序列与客户端镜像

  /// 镜像客户端（与手机同规则）：应用整串与四种操作后，手上的历史条目、进行中块与光标。
  struct ClientView: Equatable {
    var entries: [Bridge_V1_ProjectedEntry] = []
    var liveBlocks: [Bridge_V1_ProjectedLiveBlock] = []
    var cursor: Bridge_V1_ProjectedCursor = .init()

    static func apply(_ events: [Bridge_V1_ProjectedEvent]) -> ClientView {
      var view = ClientView()
      for event in events {
        switch event.kind {
        case .list(let list):
          view.entries = list.entries
          view.liveBlocks = list.live.blocks
          view.cursor = list.live.cursor
        case .appended(let entry):
          if let i = view.entries.firstIndex(where: { $0.id == entry.id }) {
            view.entries[i] = entry
          } else {
            view.entries.append(entry)
          }
        case .updated(let entry):
          if let i = view.entries.firstIndex(where: { $0.id == entry.id }) {
            view.entries[i] = entry
          }
        case .liveDelta(let delta):
          if let i = view.liveBlocks.firstIndex(where: { $0.id == delta.id }) {
            switch view.liveBlocks[i].kind {
            case .text(let s): view.liveBlocks[i].text = s + delta.text
            case .thinking(let s): view.liveBlocks[i].thinking = s + delta.text
            default: break
            }
          }
        case .liveReset(let state):
          view.liveBlocks = state.blocks
          view.cursor = state.cursor
        default:
          break
        }
      }
      return view
    }
  }

  static func liveShape(_ block: Bridge_V1_ProjectedLiveBlock) -> String {
    switch block.kind {
    case .text(let s): return "\(block.id):text(\(s))"
    case .thinking(let s): return "\(block.id):thinking(\(s))"
    case .tool(let t): return "\(block.id):tool(\(t.name),\(t.summary))"
    case .user(let u): return "\(block.id):user(\(u.text),\(u.waiting ? "waiting" : "sending"))"
    case .none: return "\(block.id):none"
    }
  }

  static func cursorShape(_ cursor: Bridge_V1_ProjectedCursor) -> String {
    guard cursor.replying else { return "idle" }
    switch cursor.anchor {
    case .entryID(let id): return "reply@entry:\(id)"
    case .liveBlockID(let id): return "reply@live:\(id)"
    case .standalone(true): return "reply@alone"
    default: return "reply@none"
    }
  }

  static func stepResponse(
    _ world: ModsLiveChannelTests.World, _ uuid: String, _ blocks: [HcJSON],
    step: ModsStep? = ModsStep(turn: "turn-1", index: 0), synthetic: Bool = false
  ) -> ModsReport {
    var fields: [String: HcJSON] = [
      "v": 1, "ev": "row", "sid": .string(world.sessionId), "term": "t1", "t": 1_764_666_000_000,
      "agentId": .null, "door": "response",
      "origin": ["model": .string(synthetic ? "<synthetic>" : "claude-opus-5-5")],
      "uuid": .string(uuid),
      "message": ["type": "assistant", "role": "assistant", "content": .array(blocks)],
    ]
    if let step, !synthetic {
      fields["step"] = ["turn": .string(step.turn), "index": .number(Double(step.index))]
    }
    return world.report(.object(fields))
  }

  // MARK: - 1. 冒字、进行中接字、落盘行取代进行中的块与光标锚定

  /// 首段 delta 开出进行中正文块并锚定光标；续段走轻量 live_delta 接字；
  /// 落盘行到达后进行中的块被它取代、不出两遍，光标无缝移到已落盘条目；turn_done 熄灭光标。
  @Test func streamingDraftIsReplacedByLandedRowAndCursorFollows() async throws {
    try await mods.withWorld(lines: [base.userMsg("在吗", "0001")]) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      let step = ModsStep(turn: "turn-1", index: 0)
      await world.ingest([
        world.delta("你好", step: step, block: 1, kind: .text),
        world.delta("，世界", step: step, block: 1, kind: .text),
      ])
      let streamingEvents = await stream.events(3)
      // 第 2 条是 live_reset（新块出现 + 光标移上），第 3 条是 live_delta（轻量接字）
      if case .liveReset(let state) = streamingEvents[1].kind {
        #expect(state.blocks.map(Self.liveShape) == ["b1:text(你好)"])
        #expect(Self.cursorShape(state.cursor) == "reply@live:b1")
      } else {
        Issue.record("首段正文应发 live_reset，实际：\(streamingEvents[1])")
      }
      if case .liveDelta(let delta) = streamingEvents[2].kind {
        #expect(delta.id == "b1" && delta.text == "，世界")
      } else {
        Issue.record("续段正文应发 live_delta，实际：\(streamingEvents[2])")
      }
      let mid = ClientView.apply(streamingEvents)
      #expect(mid.liveBlocks.map(Self.liveShape) == ["b1:text(你好，世界)"])
      #expect(Self.cursorShape(mid.cursor) == "reply@live:b1")

      // 落盘行到达：历史追加 a1，进行中的块 b1 撤掉，光标移到已落盘条目 a1
      await world.ingest([Self.stepResponse(world, "a1", [ProjectedLiveTests.text("你好，世界")], step: step)])
      let landedEvents = await stream.events(5)
      let landed = ClientView.apply(landedEvents)
      #expect(landed.entries.map(ProjectedOpenTests.shape) == ["user u000 在吗", "ai a1 你好，世界"])
      #expect(landed.liveBlocks.isEmpty)
      #expect(Self.cursorShape(landed.cursor) == "reply@entry:a1")

      // 一轮结束：光标熄灭
      await world.ingest([world.turnDone()])
      let done = ClientView.apply(await stream.events(6))
      #expect(done.liveBlocks.isEmpty)
      #expect(Self.cursorShape(done.cursor) == "idle")
      stream.close()
    }
  }

  /// 片段丢失（只收到部分 delta）：落盘行到达后进行中的块被撤掉，历史内容是完整的落盘行。
  @Test func landedRowHealsMissingDeltas() async throws {
    try await mods.withWorld(lines: []) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      let step = ModsStep(turn: "turn-1", index: 0)
      await world.ingest([
        world.delta("第一", step: step, block: 1, kind: .text),
        // 模拟中间丢了几段「段、第二段、」
        world.delta("最后", step: step, block: 1, kind: .text),
        Self.stepResponse(world, "a1", [ProjectedLiveTests.text("第一段、第二段、最后")], step: step),
      ])
      let view = ClientView.apply(await stream.events(5))
      #expect(view.entries.map(ProjectedOpenTests.shape) == ["ai a1 第一段、第二段、最后"])
      #expect(view.liveBlocks.isEmpty)
      #expect(Self.cursorShape(view.cursor) == "reply@entry:a1")
      stream.close()
    }
  }

  /// 不同请求（step）各自配对：请求 0 的落盘行不撤请求 1 正在冒字的进行中的块。
  @Test func draftReplacementIsScopedToMatchingStep() async throws {
    try await mods.withWorld(lines: []) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      let s0 = ModsStep(turn: "turn-1", index: 0)
      let s1 = ModsStep(turn: "turn-1", index: 1)
      await world.ingest([
        world.delta("旧段", step: s0, block: 1, kind: .text),
        world.delta("新段", step: s1, block: 1, kind: .text),
        Self.stepResponse(world, "a1", [ProjectedLiveTests.text("旧段")], step: s0),
      ])
      let view = ClientView.apply(await stream.events(5))
      #expect(view.entries.map(ProjectedOpenTests.shape) == ["ai a1 旧段"])
      #expect(view.liveBlocks.map(Self.liveShape) == ["b2:text(新段)"])
      #expect(Self.cursorShape(view.cursor) == "reply@live:b2")
      stream.close()
    }
  }

  // MARK: - 2. 思考中与正在跑的工具卡

  /// 思考块即使内容为空也立刻上屏（Opus 5.5 实测）、不画打字光标（reply@none）；
  /// 思考行落盘只撤思考块、不撤正在冒字的正文；工具卡按调用号配对，合成行（无 step）取代对应工具卡。
  @Test func thinkingAndRunningToolsShowAndAreReplacedByLandedRows() async throws {
    try await mods.withWorld(lines: []) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      let step = ModsStep(turn: "turn-1", index: 0)

      // 空思考立刻占位，光标 replying=true 但 anchor 为空（思考块自带微光）
      await world.ingest([world.delta("", step: step, block: 0, kind: .thinking)])
      let thinking = ClientView.apply(await stream.events(2))
      #expect(thinking.liveBlocks.map(Self.liveShape) == ["b1:thinking()"])
      #expect(Self.cursorShape(thinking.cursor) == "reply@none")

      // 思考续字走 live_delta；正文开出后光标跳到正文
      await world.ingest([
        world.delta("先看看", step: step, block: 0, kind: .thinking),
        world.delta("我查一下", step: step, block: 1, kind: .text),
      ])
      let both = ClientView.apply(await stream.events(4))
      #expect(both.liveBlocks.map(Self.liveShape) == ["b1:thinking(先看看)", "b2:text(我查一下)"])
      #expect(Self.cursorShape(both.cursor) == "reply@live:b2")

      // 思考行先落盘：只收思考块，正文块 b2 照旧留着且光标仍在 b2
      await world.ingest([
        Self.stepResponse(world, "a1", [["type": "thinking", "thinking": "先看看"]], step: step),
      ])
      let afterThink = ClientView.apply(await stream.events(6))
      #expect(afterThink.entries.map(ProjectedOpenTests.shape) == ["ai a1 [think 先看看]"])
      #expect(afterThink.liveBlocks.map(Self.liveShape) == ["b2:text(我查一下)"])
      #expect(Self.cursorShape(afterThink.cursor) == "reply@live:b2")

      // 正文落盘 + 工具开始（同调用号连报两次只开一张卡）
      await world.ingest([
        Self.stepResponse(world, "a2", [ProjectedLiveTests.text("我查一下")], step: step),
        world.tool("repl_1", "Bash", ["command": "ls", "description": "列文件"]),
        world.tool("repl_1", "Bash", ["command": "ls", "description": "列文件"]),
      ])
      let runningTool = ClientView.apply(await stream.events(9))
      #expect(runningTool.liveBlocks.map(Self.liveShape) == ["b3:tool(Bash,列文件)"])
      #expect(Self.cursorShape(runningTool.cursor) == "reply@none")

      // 合成行（无 step）落盘：正式工具卡接进 a1，进行中工具卡 b3 撤掉
      await world.ingest([
        Self.stepResponse(world, "s1", [ProjectedLiveTests.toolUse("repl_1", "Bash", ["command": "ls", "description": "列文件"])], step: nil, synthetic: true),
      ])
      let landedTool = ClientView.apply(await stream.events(11))
      #expect(landedTool.entries.map(ProjectedOpenTests.shape) == ["ai a1 [think 先看看]|我查一下|[Bash 列文件]"])
      #expect(landedTool.liveBlocks.isEmpty)
      #expect(Self.cursorShape(landedTool.cursor) == "reply@none")
      stream.close()
    }
  }

  /// 工具调用行已经先于 tool.call 落盘（不经 REPL 的环境）：后到的 tool.call 不重复开进行中卡。
  @Test func toolCallAfterLandedRowDoesNotOpenDuplicateCard() async throws {
    try await mods.withWorld(lines: []) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      await world.ingest([
        Self.stepResponse(world, "a1", [ProjectedLiveTests.toolUse("toolu_1", "Read", ["file_path": "/tmp/a.swift"])]),
        world.tool("toolu_1", "Read", ["file_path": "/tmp/a.swift"]),
      ])
      let view = ClientView.apply(await stream.events(3))
      #expect(view.entries.map(ProjectedOpenTests.shape) == ["ai a1 [Read a.swift]"])
      #expect(view.liveBlocks.isEmpty)
      #expect(Self.cursorShape(view.cursor) == "reply@none")
      // 实时会话台留着补发的那份（同一个值类型，自己记落盘的调用号）也不开卡
      #expect(await world.live.inProgress(sessionId: world.sessionId).blocks == 0)
      stream.close()
    }
  }

  // MARK: - 3. 打开会话时补发进行中全文与光标

  /// 说到一半才打开会话：首条整串（list.live）直接带着进行中全文和光标，之后续段照旧走 live_delta。
  @Test func openingMidStreamReceivesFullInProgressTextAndCursor() async throws {
    try await mods.withWorld(lines: [base.userMsg("讲讲", "0001")]) { world in
      let step = ModsStep(turn: "turn-1", index: 0)
      await world.ingest([
        world.delta("说到", step: step, block: 1, kind: .text),
        world.delta("一半了", step: step, block: 1, kind: .text),
      ])
      let stream = ProjectedLiveTests.open(world)
      let first = await stream.events(1)
      let initial = ClientView.apply(first)
      #expect(initial.entries.map(ProjectedOpenTests.shape) == ["user u000 讲讲"])
      #expect(initial.liveBlocks.map(Self.liveShape) == ["b1:text(说到一半了)"])
      #expect(Self.cursorShape(initial.cursor) == "reply@live:b1")

      // 续段走 live_delta，接在补发的全文后面
      await world.ingest([world.delta("，继续", step: step, block: 1, kind: .text)])
      let second = await stream.events(2)
      if case .liveDelta(let delta) = second[1].kind {
        #expect(delta.id == "b1" && delta.text == "，继续")
      } else {
        Issue.record("补发之后的续段应发 live_delta，实际：\(second[1])")
      }
      #expect(ClientView.apply(second).liveBlocks.map(Self.liveShape) == ["b1:text(说到一半了，继续)"])
      stream.close()
    }
  }

  /// bridge 在一轮中途重启：Mods 补报 hello（带进行中全文）→ 打开会话直接看到全文与光标。
  @Test func helloRestoresInProgressBlocksAndCursor() async throws {
    try await mods.withWorld(lines: []) { world in
      await world.ingest([world.hello(blocks: [world.liveBlock("重启前说到这里")])])
      let stream = ProjectedLiveTests.open(world)
      let view = ClientView.apply(await stream.events(1))
      #expect(view.liveBlocks.map(Self.liveShape) == ["b1:text(重启前说到这里)"])
      #expect(Self.cursorShape(view.cursor) == "reply@live:b1")
      stream.close()
    }
  }

  // MARK: - 4. 一轮结束（含被打断）半截留存与下一轮清除

  /// 说到一半被打断：有字的正文留到下一轮开始，光标熄灭（idle）；空思考当场撤掉；
  /// 心跳不撤半截；下一轮新消息或新片段到达时半截被清掉。
  @Test func interruptedHalfStaysWithIdleCursorUntilNextTurn() async throws {
    try await mods.withWorld(lines: []) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      let s1 = ModsStep(turn: "turn-1", index: 0)
      await world.ingest([
        world.delta("", step: s1, block: 0, kind: .thinking),
        world.delta("半截正文", step: s1, block: 1, kind: .text),
        world.turnDone(aborted: true),
      ])
      let afterAbort = ClientView.apply(await stream.events(4))
      // 空思考撤掉，有字的正文留下，光标熄灭
      #expect(afterAbort.liveBlocks.map(Self.liveShape) == ["b2:text(半截正文)"])
      #expect(Self.cursorShape(afterAbort.cursor) == "idle")

      // 一轮结束后才打开的新客户端也看到同一份半截与熄灭的光标
      let lateOpen = ProjectedLiveTests.open(world)
      let lateView = ClientView.apply(await lateOpen.events(1))
      #expect(lateView.liveBlocks.map(Self.liveShape) == ["b2:text(半截正文)"])
      #expect(Self.cursorShape(lateView.cursor) == "idle")
      lateOpen.close()

      // 心跳空 hello 不撤半截
      await world.ingest([world.hello()])
      try await Task.sleep(for: .milliseconds(100))
      #expect(await stream.box.count == 4)

      // 下一轮用户发新话（prompt 门）：半截撤掉
      await world.ingest([ProjectedLiveTests.userRow(world, "u2", [ProjectedLiveTests.text("重来")])])
      let afterPrompt = ClientView.apply(await stream.events(6))
      #expect(afterPrompt.entries.map(ProjectedOpenTests.shape) == ["user u2 重来"])
      #expect(afterPrompt.liveBlocks.isEmpty)
      #expect(Self.cursorShape(afterPrompt.cursor) == "idle")
      stream.close()
    }
  }

  /// 工具跑到一半被打断：工具卡留着（光标熄灭），迟到的合成行原位取代它且不重开回复态。
  @Test func lateSyntheticRowReplacesInterruptedToolCard() async throws {
    try await mods.withWorld(lines: []) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      await world.ingest([
        world.tool("repl_8", "Bash", ["command": "sleep 30", "description": "等 30 秒"]),
        world.turnDone(aborted: true),
      ])
      let aborted = ClientView.apply(await stream.events(3))
      #expect(aborted.liveBlocks.map(Self.liveShape) == ["b1:tool(Bash,等 30 秒)"])
      #expect(Self.cursorShape(aborted.cursor) == "idle")

      await world.ingest([
        Self.stepResponse(
          world, "s1", [ProjectedLiveTests.toolUse("repl_8", "Bash", ["command": "sleep 30", "description": "等 30 秒"])],
          step: nil, synthetic: true),
        ProjectedLiveTests.toolResult(world, "r1", id: "repl_8", "Still running", error: true),
      ])
      let landed = ClientView.apply(await stream.events(6))
      #expect(landed.entries.map(ProjectedOpenTests.shape) == ["ai s1 [Bash 等 30 秒 error:Still running]"])
      #expect(landed.liveBlocks.isEmpty)
      #expect(Self.cursorShape(landed.cursor) == "idle")
      stream.close()
    }
  }

  /// 回复中途插入一句用户插话（delivery 门）：历史末条变为 user、这一轮仍在回复 → 光标单独一行（reply@alone），不挂回旧回复。
  @Test func steerInsertedMidTurnMovesCursorToStandaloneUntilClaudeContinues() async throws {
    try await mods.withWorld(lines: []) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      let s0 = ModsStep(turn: "turn-1", index: 0)
      await world.ingest([
        world.delta("先查一下", step: s0, block: 1, kind: .text),
        Self.stepResponse(world, "a1", [ProjectedLiveTests.text("先查一下")], step: s0),
        ProjectedLiveTests.queue(world, "顺便换颜色"),
        ProjectedLiveTests.delivery(world, "q1", rendered: ProjectedLiveTests.steerRendering("顺便换颜色")),
      ])
      let afterSteer = ClientView.apply(await stream.events(6))
      #expect(afterSteer.entries.map(ProjectedOpenTests.shape) == ["ai a1 先查一下", "user q1 顺便换颜色"])
      #expect(afterSteer.liveBlocks.isEmpty)
      #expect(Self.cursorShape(afterSteer.cursor) == "reply@alone")
      stream.close()
    }
  }

  /// 空正文片段不上屏（不占位），光标先单独一行；真正有字时上屏并锚定到该块。
  @Test func emptyTextDeltaDoesNotAppearUntilTextArrives() async throws {
    try await mods.withWorld(lines: []) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      let s0 = ModsStep(turn: "turn-1", index: 0)
      await world.ingest([world.delta("", step: s0, block: 1, kind: .text)])
      let empty = ClientView.apply(await stream.events(2))
      #expect(empty.liveBlocks.isEmpty)
      #expect(Self.cursorShape(empty.cursor) == "reply@alone")

      await world.ingest([world.delta("来了", step: s0, block: 1, kind: .text)])
      let arrived = ClientView.apply(await stream.events(3))
      #expect(arrived.liveBlocks.map(Self.liveShape) == ["b1:text(来了)"])
      #expect(Self.cursorShape(arrived.cursor) == "reply@live:b1")
      stream.close()
    }
  }

  /// 思考行落盘上报丢失：正文行落盘时连同请求的思考块一并收掉，不留半截思考。
  @Test func textRowAlsoDropsUnlandedThinkingOfSameStep() async throws {
    try await mods.withWorld(lines: []) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      let s0 = ModsStep(turn: "turn-1", index: 0)
      await world.ingest([
        world.delta("在想", step: s0, block: 0, kind: .thinking),
        world.delta("结论", step: s0, block: 1, kind: .text),
        Self.stepResponse(world, "a1", [ProjectedLiveTests.text("结论")], step: s0),
      ])
      let view = ClientView.apply(await stream.events(5))
      #expect(view.entries.map(ProjectedOpenTests.shape) == ["ai a1 结论"])
      #expect(view.liveBlocks.isEmpty)
      #expect(Self.cursorShape(view.cursor) == "reply@entry:a1")
      stream.close()
    }
  }

  /// 思考超过 2000 字按历史上限截断加省略号，之后继续来字不再推冗余事件。
  @Test func thinkingExceedingLimitTruncatesAndStopsEmitting() async throws {
    try await mods.withWorld(lines: []) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      let s0 = ModsStep(turn: "turn-1", index: 0)
      await world.ingest([
        world.delta(String(repeating: "想", count: 1_998), step: s0, block: 0, kind: .thinking),
        world.delta("一二三四", step: s0, block: 0, kind: .thinking),
        world.delta("多出来的", step: s0, block: 0, kind: .thinking),
      ])
      let events = await stream.events(3)
      try await Task.sleep(for: .milliseconds(100))
      #expect(await stream.box.count == 3)
      let view = ClientView.apply(events)
      #expect(view.liveBlocks.count == 1)
      if case .thinking(let text) = view.liveBlocks[0].kind {
        #expect(text == String(repeating: "想", count: 1_998) + "一二…")
      } else {
        Issue.record("应为 thinking 块")
      }
      stream.close()
    }
  }

  /// hello 携带的块与已有块同前缀时只发 live_delta 补差；内容分叉则重开新块（live_reset）。
  @Test func helloExtendsPrefixViaDeltaAndReplacesDivergedBlock() async throws {
    try await mods.withWorld(lines: []) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      let s0 = ModsStep(turn: "turn-1", index: 0)
      await world.ingest([
        world.delta("开头", step: s0, block: 1, kind: .text),
        world.hello(blocks: [world.liveBlock("开头接续", step: s0, block: 1)]),
      ])
      let extended = await stream.events(3)
      if case .liveDelta(let d) = extended[2].kind {
        #expect(d.id == "b1" && d.text == "接续")
      } else {
        Issue.record("同前缀 hello 应发 live_delta，实际：\(extended[2])")
      }
      await world.ingest([world.hello(blocks: [world.liveBlock("完全不同", step: s0, block: 1)])])
      let diverged = await stream.events(4)
      if case .liveReset(let s) = diverged[3].kind {
        #expect(s.blocks.map(Self.liveShape) == ["b2:text(完全不同)"])
        #expect(Self.cursorShape(s.cursor) == "reply@live:b2")
      } else {
        Issue.record("分叉 hello 应发 live_reset，实际：\(diverged[3])")
      }
      stream.close()
    }
  }
}
