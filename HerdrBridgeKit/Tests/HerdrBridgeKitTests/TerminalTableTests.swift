import HerdrBridgeKit
import Testing

/// 终端表归约器——逐条移植 bridge/test/hc/terminalTable.test.ts（bun 版为规格）。
/// fixtures 裁剪自 2026-11-20 对 herdr-core 0.1.21 的实测抓包（技术方案 2.3/2.4）。
@Suite
struct TerminalTableTests {

  // 实测快照形状（裁剪）
  let snapTerm = HcTerminal(
    address: "t47",
    state: .live,
    statusMs: 1_793_880_646_891,
    turn: 4,
    title: "aa00930@MacBook-Pro:~/Documents/Learn/macos/pulse",
    labels: ["where": "pulse / 1", "herdr.seen": "4"],
    cwd: "/Users/aa00930/Documents/Learn/macos/pulse",
    foreground: HcForeground(
      argv: ["/bin/zsh", "-l"],
      cwd: "/Users/aa00930/Documents/Learn/macos/pulse",
      name: "zsh",
      pid: 5549
    )
  )

  let createdData = HcTerminal(
    address: "t178",
    state: .live,
    turn: 0,
    title: "",
    cwd: "/Users/aa00930/Documents/Learn/macos/herdr-chat-bridge",
    name: "zcode_probe2"
  )

  @Test func snapshotReplacesTableAndRecordsSeq() {
    var table = TerminalTable()
    let changed = table.applySnapshot(seq: 10_115, terminals: [snapTerm])
    #expect(changed == ["t47"])
    #expect(table.list().map(\.address) == ["t47"])
    #expect(table.lastSeq == 10_115)
  }

  @Test func createdEventAddsRow() {
    var table = TerminalTable()
    table.applySnapshot(seq: 10_128, terminals: [])
    let changed = table.applyEvent(.init(seq: 10_129, terminal: "t178", type: "created", data: HcJSON(encoding: createdData)))
    #expect(changed == ["t178"])
    let row = table.get("t178")
    #expect(row?.name == "zcode_probe2")
    #expect(row?.state == .live)
  }

  @Test func foregroundEventMergesIntoRow() {
    var table = TerminalTable()
    table.applySnapshot(seq: 10_129, terminals: [createdData])
    _ = table.applyEvent(
      .init(seq: 10_130, terminal: "t178", type: "foreground", data: ["argv": ["sleep", "6"], "cwd": "/tmp", "name": "sleep", "pid": 65_265])
    )
    #expect(table.get("t178")?.foreground == HcForeground(argv: ["sleep", "6"], cwd: "/tmp", name: "sleep", pid: 65_265))
  }

  @Test func statusEventUpdatesStatusButNotStatusMs() {
    var table = TerminalTable()
    table.applySnapshot(seq: 10_119, terminals: [snapTerm])
    _ = table.applyEvent(
      .init(
        seq: 10_120, terminal: "t47", type: "status",
        data: [
          "records": ["bg8kqcrwl": ["app": "claude-code", "state": "working", "title": "…"]],
          "reported": true,
          "status": ["app": "claude-code", "state": "working"],
        ]
      )
    )
    #expect(table.get("t47")?.status == HcStatus(app: "claude-code", state: .working))
    #expect(table.get("t47")?.statusMs == 1_793_880_646_891)
  }

  @Test func finishedEventMarksFinishedWithExitFields() {
    var table = TerminalTable()
    table.applySnapshot(seq: 10_131, terminals: [createdData])
    _ = table.applyEvent(
      .init(
        seq: 10_132, terminal: "t178", type: "finished",
        data: ["exit_code": 0, "finished_ms": 1_795_147_708_981, "reason": "exited", "signal": nil]
      )
    )
    let row = table.get("t178")
    #expect(row?.state == .finished)
    #expect(row?.exitCode == 0)
    #expect(row?.reason == "exited")
  }

  @Test func removedEventDeletesRow() {
    var table = TerminalTable()
    table.applySnapshot(seq: 10_122, terminals: [createdData])
    let changed = table.applyEvent(.init(seq: 10_123, terminal: "t178", type: "removed", data: [:]))
    #expect(changed == ["t178"])
    #expect(table.get("t178") == nil)
  }

  @Test func labelsEventMergesKeepingUntouchedKeys() {
    var table = TerminalTable()
    table.applySnapshot(seq: 10_130, terminals: [snapTerm])
    _ = table.applyEvent(.init(seq: 10_131, terminal: "t47", type: "labels", data: ["labels": ["where": "PROBE / 9"]]))
    #expect(table.get("t47")?.labels == ["where": "PROBE / 9", "herdr.seen": "4"])
  }

  @Test func turnAndTitleEventsUpdateFields() {
    var table = TerminalTable()
    table.applySnapshot(seq: 10_130, terminals: [snapTerm])
    _ = table.applyEvent(.init(seq: 10_131, terminal: "t47", type: "turn", data: ["turn": 5]))
    _ = table.applyEvent(.init(seq: 10_132, terminal: "t47", type: "title", data: ["title": "新标题"]))
    #expect(table.get("t47")?.turn == 5)
    #expect(table.get("t47")?.title == "新标题")
  }

  @Test func staleSeqEventsAreDropped() {
    var table = TerminalTable()
    table.applySnapshot(seq: 10_131, terminals: [snapTerm])
    let changed = table.applyEvent(.init(seq: 10_131, terminal: "t47", type: "turn", data: ["turn": 99]))
    #expect(changed == [])
    #expect(table.get("t47")?.turn == 4)
    #expect(table.lastSeq == 10_131)
  }

  @Test func uninterestingEventTypesAreIgnoredButAdvanceSeq() {
    var table = TerminalTable()
    table.applySnapshot(seq: 10_131, terminals: [snapTerm])
    let changed = table.applyEvent(.init(seq: 10_132, terminal: "t47", type: "size", data: ["cols": 300]))
    #expect(changed == [])
    #expect(table.lastSeq == 10_132)
  }

  @Test func partialEventForUnknownTerminalIsIgnored() {
    var table = TerminalTable()
    table.applySnapshot(seq: 10_131, terminals: [])
    let changed = table.applyEvent(.init(seq: 10_132, terminal: "t9z", type: "status", data: ["status": ["app": "x", "state": "idle"]]))
    #expect(changed == [])
    #expect(table.list() == [])
  }

  @Test func missedSnapshotReplacesTableAndOldSeqEventsStopApplying() {
    var table = TerminalTable()
    table.applySnapshot(seq: 10_131, terminals: [snapTerm])
    // missed → 新快照（少了一行，多了一行）
    table.applySnapshot(seq: 10_200, terminals: [createdData])
    #expect(table.list().map(\.address) == ["t178"])
    #expect(table.applyEvent(.init(seq: 10_199, terminal: "t47", type: "turn", data: ["turn": 9])) == [])
  }

  // MARK: - helpers（子 agent 数）

  @Test func statusRecordsCountBecomesHelpers() {
    var table = TerminalTable()
    table.applySnapshot(seq: 200, terminals: [snapTerm])
    _ = table.applyEvent(
      .init(
        seq: 201, terminal: "t47", type: "status",
        data: [
          "status": ["app": "claude-code", "state": "working"],
          "reported": true,
          "records": [
            "bg8kqcrwl": ["app": "claude-code", "state": "working", "title": "x"],
            "other": ["app": "claude-code", "state": "idle", "title": "y"],
          ],
        ]
      )
    )
    #expect(table.get("t47")?.helpers == 2)
    _ = table.applyEvent(
      .init(
        seq: 202, terminal: "t47", type: "status",
        data: [
          "status": ["app": "claude-code", "state": "idle"],
          "reported": true,
        ]
      )
    )
    #expect(table.get("t47")?.helpers == 0)
  }

  // MARK: - parent（父会话；parity-1-discover 00）

  /// hc schema：parent 是「启动它的那个终端」，字符串或 null，启动时定一次。快照行与 created 事件
  /// 的 data 都是完整终端对象，同一个宽松解码；缺失与 null 都归空串。
  @Test func snapshotAndCreatedEventDecodeParent() {
    let snapshot = HcSnapshot(json: [
      "seq": 300,
      "terminals": [
        ["address": "t9", "state": "live", "parent": "t3", "status": ["app": "claude-code", "state": "working"]],
        ["address": "t8", "state": "live", "parent": nil],
        ["address": "t7", "state": "live"],
      ],
    ])
    #expect(snapshot.terminals.map(\.parent) == ["t3", "", ""])

    var table = TerminalTable()
    table.applySnapshot(seq: 300, terminals: [])
    _ = table.applyEvent(.init(seq: 301, terminal: "t9", type: "created", data: [
      "address": "t9", "state": "live", "parent": "t3",
    ]))
    #expect(table.get("t9")?.parent == "t3")
  }
}
