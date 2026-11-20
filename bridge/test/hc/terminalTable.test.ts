import { describe, expect, test } from "bun:test";
import { TerminalTable } from "../../src/hc/terminalTable";

// fixtures 裁剪自 2026-11-20 对 herdr-core 0.1.21 的实测抓包（docs/技术方案.md 2.3/2.4）。
const snapTerm = {
  address: "t47",
  state: "live",
  status: null,
  status_ms: 1793880646891,
  turn: 4,
  title: "aa00930@MacBook-Pro:~/Documents/Learn/macos/pulse",
  labels: { where: "pulse / 1", "herdr.seen": "4" },
  cwd: "/Users/aa00930/Documents/Learn/macos/pulse",
  name: null,
  foreground: {
    argv: ["/bin/zsh", "-l"],
    cwd: "/Users/aa00930/Documents/Learn/macos/pulse",
    name: "zsh",
    pid: 5549,
  },
};

const createdData = {
  address: "t178",
  state: "live",
  status: null,
  status_ms: null,
  turn: 0,
  title: "",
  labels: {},
  cwd: "/Users/aa00930/Documents/Learn/macos/herdr-chat-bridge",
  name: "zcode_probe2",
};

describe("TerminalTable", () => {
  test("snapshot 整表替换并记录 seq", () => {
    const table = new TerminalTable();
    const changed = table.applySnapshot(10115, [snapTerm]);
    expect(changed).toEqual(["t47"]);
    expect(table.list().map((t) => t.address)).toEqual(["t47"]);
    expect(table.lastSeq).toBe(10115);
  });

  test("created 事件加一行", () => {
    const table = new TerminalTable();
    table.applySnapshot(10128, []);
    const changed = table.applyEvent({ seq: 10129, terminal: "t178", type: "created", data: createdData });
    expect(changed).toEqual(["t178"]);
    const row = table.get("t178")!;
    expect(row.name).toBe("zcode_probe2");
    expect(row.state).toBe("live");
  });

  test("foreground 事件合并进行", () => {
    const table = new TerminalTable();
    table.applySnapshot(10129, [{ ...createdData }]);
    table.applyEvent({
      seq: 10130,
      terminal: "t178",
      type: "foreground",
      data: { argv: ["sleep", "6"], cwd: "/tmp", name: "sleep", pid: 65265 },
    });
    expect(table.get("t178")!.foreground).toEqual({
      argv: ["sleep", "6"], cwd: "/tmp", name: "sleep", pid: 65265,
    });
  });

  test("status 事件更新 status，不动 status_ms", () => {
    const table = new TerminalTable();
    table.applySnapshot(10119, [{ ...snapTerm }]);
    table.applyEvent({
      seq: 10120,
      terminal: "t47",
      type: "status",
      data: {
        records: { bg8kqcrwl: { app: "claude-code", state: "working", title: "…" } },
        reported: true,
        status: { app: "claude-code", state: "working" },
      },
    });
    expect(table.get("t47")!.status).toEqual({ app: "claude-code", state: "working" });
    expect(table.get("t47")!.status_ms).toBe(1793880646891);
  });

  test("finished 事件置 finished 并带上退出字段", () => {
    const table = new TerminalTable();
    table.applySnapshot(10131, [{ ...createdData }]);
    table.applyEvent({
      seq: 10132,
      terminal: "t178",
      type: "finished",
      data: { exit_code: 0, finished_ms: 1795147708981, reason: "exited", signal: null },
    });
    const row = table.get("t178")!;
    expect(row.state).toBe("finished");
    expect(row.exit_code).toBe(0);
    expect(row.reason).toBe("exited");
  });

  test("removed 事件删行", () => {
    const table = new TerminalTable();
    table.applySnapshot(10122, [{ ...createdData }]);
    const changed = table.applyEvent({ seq: 10123, terminal: "t178", type: "removed", data: {} });
    expect(changed).toEqual(["t178"]);
    expect(table.get("t178")).toBeUndefined();
  });

  test("labels 事件合并，保留未提及的旧键", () => {
    const table = new TerminalTable();
    table.applySnapshot(10130, [{ ...snapTerm }]);
    table.applyEvent({
      seq: 10131, terminal: "t47", type: "labels",
      data: { labels: { where: "PROBE / 9" } },
    });
    expect(table.get("t47")!.labels).toEqual({ where: "PROBE / 9", "herdr.seen": "4" });
  });

  test("turn / title 事件更新对应字段", () => {
    const table = new TerminalTable();
    table.applySnapshot(10130, [{ ...snapTerm }]);
    table.applyEvent({ seq: 10131, terminal: "t47", type: "turn", data: { turn: 5 } });
    table.applyEvent({ seq: 10132, terminal: "t47", type: "title", data: { title: "新标题" } });
    expect(table.get("t47")!.turn).toBe(5);
    expect(table.get("t47")!.title).toBe("新标题");
  });

  test("seq 不大于 lastSeq 的事件丢弃", () => {
    const table = new TerminalTable();
    table.applySnapshot(10131, [{ ...snapTerm }]);
    const changed = table.applyEvent({ seq: 10131, terminal: "t47", type: "turn", data: { turn: 99 } });
    expect(changed).toEqual([]);
    expect(table.get("t47")!.turn).toBe(4);
    expect(table.lastSeq).toBe(10131);
  });

  test("不关心的事件类型（size/doc/lost…）忽略但推进 seq", () => {
    const table = new TerminalTable();
    table.applySnapshot(10131, [{ ...snapTerm }]);
    const changed = table.applyEvent({ seq: 10132, terminal: "t47", type: "size", data: { cols: 300 } });
    expect(changed).toEqual([]);
    expect(table.lastSeq).toBe(10132);
  });

  test("表里没有的终端来了局部事件，忽略", () => {
    const table = new TerminalTable();
    table.applySnapshot(10131, []);
    const changed = table.applyEvent({ seq: 10132, terminal: "t9z", type: "status", data: { status: { app: "x", state: "idle" } } });
    expect(changed).toEqual([]);
    expect(table.list()).toEqual([]);
  });

  test("missed 后的新快照整表替换、旧 seq 事件不再生效", () => {
    const table = new TerminalTable();
    table.applySnapshot(10131, [{ ...snapTerm }]);
    // missed → 新快照（少了一行，多了一行）
    table.applySnapshot(10200, [{ ...createdData }]);
    expect(table.list().map((t) => t.address)).toEqual(["t178"]);
    expect(table.applyEvent({ seq: 10199, terminal: "t47", type: "turn", data: { turn: 9 } })).toEqual([]);
  });
});

describe("TerminalTable helpers（子 agent 数）", () => {
  test("status 事件带 records → helpers 存条目数；无 records → 0", () => {
    const table = new TerminalTable();
    table.applySnapshot(200, [{ ...snapTerm }]);
    table.applyEvent({
      seq: 201, terminal: "t47", type: "status",
      data: { status: { app: "claude-code", state: "working" }, reported: true,
              records: { bg8kqcrwl: { app: "claude-code", state: "working", title: "x" }, other: { app: "claude-code", state: "idle", title: "y" } } },
    });
    expect(table.get("t47")!.helpers).toBe(2);
    table.applyEvent({
      seq: 202, terminal: "t47", type: "status",
      data: { status: { app: "claude-code", state: "idle" }, reported: true },
    });
    expect(table.get("t47")!.helpers).toBe(0);
  });
});
