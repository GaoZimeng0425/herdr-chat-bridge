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

  @Test func staleMissedSnapshotCannotRollBackTheTable() {
    var table = TerminalTable()
    _ = table.applySnapshot(seq: 10_131, terminals: [snapTerm])
    let changed = table.applySnapshot(seq: 10_119, terminals: [])
    #expect(changed == [])
    #expect(table.list().map(\.address) == ["t47"])
    #expect(table.lastSeq == 10_131)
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

  // MARK: - tools（正在并行的事：records 条数）

  @Test func statusRecordsCountBecomesTools() {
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
    #expect(table.get("t47")?.tools == 2)
    _ = table.applyEvent(
      .init(
        seq: 202, terminal: "t47", type: "status",
        data: [
          "status": ["app": "claude-code", "state": "idle"],
          "reported": true,
        ]
      )
    )
    #expect(table.get("t47")?.tools == 0)
  }

  // MARK: - 子记录的编号（hc records 的键；agent-adapters 10）

  /// hc 的 records 除了数得出条数（tools），键也留下：Claude 的是正在并行的事，opencode 的是在忙 / 等人的会话的会话号——
  /// opencode 的适配器拿它核对插件的对号。没有子记录（空闲）就是空。
  @Test func statusRecordsKeepTheirIds() {
    var table = TerminalTable()
    table.applySnapshot(seq: 200, terminals: [snapTerm])
    _ = table.applyEvent(
      .init(
        seq: 201, terminal: "t47", type: "status",
        data: [
          "status": ["app": "opencode", "state": "working"],
          "records": [
            "ses_zz": ["app": "opencode", "state": "working"],
            "ses_aa": ["app": "opencode", "state": "blocked"],
          ],
        ]
      )
    )
    #expect(table.get("t47")?.recordIds == ["ses_aa", "ses_zz"])
    _ = table.applyEvent(.init(seq: 202, terminal: "t47", type: "status", data: ["status": ["app": "opencode", "state": "idle"]]))
    #expect(table.get("t47")?.recordIds == [])
  }

  /// 快照行里 records 是终端对象上的一份（hc schema：Terminal.records）：重连后拿到的整表同样带着编号。
  @Test func snapshotRowsDecodeRecordIds() {
    let snapshot = HcSnapshot(json: [
      "seq": 300,
      "terminals": [
        [
          "address": "t9", "state": "live", "status": ["app": "opencode", "state": "working"],
          "records": ["ses_one": ["app": "opencode", "state": "working"]],
        ],
        ["address": "t8", "state": "live", "status": ["app": "opencode", "state": "idle"]],
      ],
    ])
    #expect(snapshot.terminals.map(\.recordIds) == [["ses_one"], []])
  }

  // MARK: - status_ms（状态词最后一次变了的时刻；agent-adapters 01）

  func statusEvent(_ seq: Int64, _ state: String, records: Int = 0) -> HcEvent {
    var data: [String: HcJSON] = ["status": ["app": "claude-code", "state": .string(state)], "reported": true]
    if records > 0 {
      data["records"] = .object((1...records).reduce(into: [:]) { $0["r\($1)"] = .object(["state": .string(state)]) })
    }
    return HcEvent(seq: seq, terminal: "t47", type: "status", data: .object(data))
  }

  /// hc 的 status 事件不带 status_ms（2026-11-20 抓包；schema 里它只在终端对象上），而「没有适配器的 agent」的计时
  /// 取它：状态词换了，按调用方给的到达时刻记，不然一直停在快照那一刻。
  @Test func statusEventRestampsStatusMsWhenTheWordChanges() {
    var table = TerminalTable()
    table.applySnapshot(seq: 10_119, terminals: [snapTerm])
    _ = table.applyEvent(statusEvent(10_120, "working"), now: 1_793_880_700_000)
    #expect(table.get("t47")?.statusMs == 1_793_880_700_000)
    _ = table.applyEvent(statusEvent(10_121, "blocked"), now: 1_793_880_800_000)
    #expect(table.get("t47")?.statusMs == 1_793_880_800_000)
  }

  /// 词没换、只是记录数变了：status_ms 不动。
  @Test func statusEventKeepsStatusMsWhenOnlyRecordsChange() {
    var table = TerminalTable()
    table.applySnapshot(seq: 10_119, terminals: [snapTerm])
    _ = table.applyEvent(statusEvent(10_120, "working"), now: 1_793_880_700_000)
    _ = table.applyEvent(statusEvent(10_121, "working", records: 2), now: 1_793_880_800_000)
    #expect(table.get("t47")?.tools == 2)
    #expect(table.get("t47")?.statusMs == 1_793_880_700_000)
  }

  /// 事件自己带了 status_ms（hc 以后要是给）：以它为准，不看到达时刻。
  @Test func statusEventCarryingStatusMsWinsOverArrivalTime() {
    var table = TerminalTable()
    table.applySnapshot(seq: 10_119, terminals: [snapTerm])
    _ = table.applyEvent(
      HcEvent(seq: 10_120, terminal: "t47", type: "status", data: [
        "status": ["app": "claude-code", "state": "working"], "status_ms": 1_793_880_650_000,
      ]),
      now: 1_793_880_700_000)
    #expect(table.get("t47")?.statusMs == 1_793_880_650_000)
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
