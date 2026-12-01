import Foundation
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// mods-live-channel 07 主缝：「说完了」与被打断时保留半截。一轮结束（含被打断）时，已经显示出来、却还没落盘的
/// 半截（有字的正文 / 思考、工具卡）不撤，留到下一轮开始（你的下一句、或新的片段 / 工具）才撤；这期间迟到的落盘行
/// （打断后引擎补写的合成行，07 实测晚 1.1 秒）照常原位取代它。重放时：一轮已经结束的，重放完进行中的块再补一条
/// turn_done——手机的光标跟着 started 亮、turn_done 灭，不然打开一条空闲会话光标会亮着。实测见
/// `.scratch/mods-live-channel/issues/07-cursor-and-turn-done.md` 的 Comments。
extension ModsLiveChannelTests {

  // MARK: - 半截留到下一轮开始

  /// 说到一半被打断、半截没落盘：turn_done 不撤它；你的下一句一到，先撤它再出新的块。
  @Test func anInterruptedHalfStaysUntilTheNextTurnStarts() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.delta("说到一半"), w.turnDone(aborted: true)])
      expectEqual(Array(trace(await stream.events(4)).dropFirst()), [
        "started(b1,text)", "delta(b1,说到一半)", "turn_done",
      ])
      expectEqual(await w.live.inProgress(sessionId: w.sessionId).blocks, 1)
      await w.ingest([w.prompt("p1", "下一句")])
      expectEqual(Array(trace(await stream.events(7)).dropFirst(4)), [
        "drop([b1])", "started(b2,user_input)", "delta(b2,下一句)",
      ])
      expectEqual(await w.live.inProgress(sessionId: w.sessionId).blocks, 1)
      stream.close()
    }
  }

  /// 下一轮不一定从你的一句话开始（排队的那句落盘、或直接来片段）：哪种先到都先撤上一轮的半截。
  @Test func anyStartOfTheNextTurnClearsTheHalf() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      let step2 = ModsStep(turn: "turn-2", index: 0)
      await w.ingest([w.delta("半截"), w.turnDone(aborted: true), w.delta("新的", step: step2)])
      expectEqual(Array(trace(await stream.events(7)).dropFirst()), [
        "started(b1,text)", "delta(b1,半截)", "turn_done", "drop([b1])", "started(b2,text)", "delta(b2,新的)",
      ])
      stream.close()
    }
  }

  /// 工具跑到一半被打断（07 实测）：turn_done 先到，引擎约 1.1 秒后才补写合成行（真正的工具调用）与错误结果。
  /// 卡片一直在，迟到的合成行原位取代它、结果回填——中间不消失；迟到的落盘不算下一轮开始。
  @Test func aLateRowOfTheInterruptedTurnReplacesTheHalfInPlace() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.tool("repl_8", "Bash", ["command": "sleep 30"]), w.turnDone(aborted: true)])
      expectEqual(Array(trace(await stream.events(3)).dropFirst()), ["started(b1,tool,Bash,sleep 30)", "turn_done"])
      // 实测次序：turn_done 之后先到一行不带你的话的用户行（结果行，prompts 为空），再是合成行与它的结果
      await w.ingest([
        w.row("r0", [w.toolResult("repl_0", "(dispatched #2)")], type: "user"),
        w.synthetic("s1", [w.toolUse("repl_8", "Bash", ["command": "sleep 30"])]),
        w.row("r1", [w.toolResult("repl_8", "Still running when the code stopped", error: true)], type: "user"),
      ])
      expectEqual(Array(trace(await stream.events(5)).dropFirst(3)), [
        "commit(append s1 [[tool Bash]], drop=[b1])",
        "commit(update s1 [[tool Bash=error:Still running when the code stopped]], drop=[])",
      ])
      expectEqual(await w.live.inProgress(sessionId: w.sessionId).blocks, 0)
      stream.close()
    }
  }

  /// 空的思考（本机 Opus 5.5 的思考正文为空）没有可留的东西：一轮结束照旧撤掉。
  @Test func anEmptyThinkingBlockDoesNotLinger() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.delta("", block: 0, kind: .thinking), w.turnDone(aborted: true)])
      expectEqual(Array(trace(await stream.events(4)).dropFirst()), [
        "started(b1,thinking)", "drop([b1])", "turn_done",
      ])
      expectEqual(await w.live.inProgress(sessionId: w.sessionId).blocks, 0)
      stream.close()
    }
  }

  /// 心跳（不带进行中的块）不是下一轮开始，也不把半截当成「Mods 手上已没有」撤掉。
  @Test func aHeartbeatKeepsTheHalf() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello()])
      let stream = w.open()
      _ = await stream.events(1)
      await w.ingest([w.delta("半截"), w.turnDone(aborted: true)])
      _ = await stream.events(4)
      await w.ingest([w.hello()])
      try? await Task.sleep(for: .milliseconds(300))
      expectEqual(await stream.box.count, 4)
      expectEqual(await w.live.inProgress(sessionId: w.sessionId).blocks, 1)
      stream.close()
    }
  }

  // MARK: - 重放后光标的状态

  /// 一轮结束后才打开：重放半截，再补一条 turn_done（光标灭）。
  @Test func openingAfterTheTurnReplaysTheHalfThenTurnDone() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello(), w.delta("说到一半"), w.turnDone(aborted: true)])
      let stream = w.open()
      expectEqual(trace(await stream.events(4)), [
        "snapshot(mods, ids=[])", "started(b1,text)", "delta(b1,说到一半)", "turn_done",
      ])
      stream.close()
    }
  }

  /// 空闲、只挂着一句排队还没落盘的话：重放它，再补 turn_done——没人在说话，光标不亮。
  @Test func openingIdleWithAQueuedPromptEndsTheReplayWithTurnDone() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello(), w.prompt("p1", "排队的一句"), w.turnDone(waiting: ["p1"])])
      let stream = w.open()
      expectEqual(trace(await stream.events(4)), [
        "snapshot(mods, ids=[])", "started(b1,user_input)", "delta(b1,排队的一句)", "turn_done",
      ])
      stream.close()
    }
  }

  /// bridge 在一轮中途重启：Mods 补报的 hello 带着进行中的正文——这一轮还在说，重放后不补 turn_done。
  @Test func aBridgeRestartedMidTurnReplaysWithoutTurnDone() async throws {
    try await withWorld(lines: []) { w in
      await w.ingest([w.hello(blocks: [w.liveBlock("说到")])])
      let stream = w.open()
      expectEqual(trace(await stream.events(3)), ["snapshot(mods, ids=[])", "started(b1,text)", "delta(b1,说到)"])
      try? await Task.sleep(for: .milliseconds(300))
      expectEqual(await stream.box.count, 3)
      stream.close()
    }
  }
}
