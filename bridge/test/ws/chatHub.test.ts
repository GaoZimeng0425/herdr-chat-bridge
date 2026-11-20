import { afterEach, describe, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { ChatHub, type HubEvent } from "../../src/ws/chatHub";

let hubs: ChatHub[] = [];
afterEach(async () => {
  for (const h of hubs.splice(0)) await h.stop();
});

const PID = 60001;

function tempClaude(): string {
  return mkdtempSync(join(tmpdir(), "hub-"));
}

function makeSession(claudeDir: string, sessionId: string, lines: string[]) {
  mkdirSync(join(claudeDir, "sessions"), { recursive: true });
  mkdirSync(join(claudeDir, "projects", "-Users-demo-app"), { recursive: true });
  writeFileSync(join(claudeDir, "sessions", `${PID}.json`), JSON.stringify({ pid: PID, sessionId }));
  writeFileSync(join(claudeDir, "projects", "-Users-demo-app", `${sessionId}.jsonl`), lines.join("\n") + "\n");
}

const userMsg = (text: string, n: string) =>
  JSON.stringify({ type: "user", uuid: `u${n}`, timestamp: `2026-11-20T12:00:0${n.slice(-1)}.000Z`, isSidechain: false, message: { role: "user", content: text } });

function lines5(): string[] {
  return [1, 2, 3, 4, 5].map((i) => userMsg(`第${i}句`, `000${i}`));
}

function makeHub(claudeDir: string) {
  const hub = new ChatHub({ claudeDir, pollIntervalMs: 40, watchDebounceMs: 60 });
  hubs.push(hub);
  return hub;
}

describe("ChatHub", () => {
  test("open 返回最近 limit 条 + hasMore", () => {
    const dir = tempClaude();
    makeSession(dir, "sess-a", lines5());
    const hub = makeHub(dir);
    const page = hub.open("t1", PID, 3)!;
    expect(page.messages.map((m) => (m.parts[0] as { text: string }).text)).toEqual(["第3句", "第4句", "第5句"]);
    expect(page.hasMore).toBe(true);
    const full = hub.open("t1", PID, 50)!;
    expect(full.messages).toHaveLength(5);
    expect(full.hasMore).toBe(false);
    rmSync(dir, { recursive: true, force: true });
  });

  test("history 往前翻页", () => {
    const dir = tempClaude();
    makeSession(dir, "sess-a", lines5());
    const hub = makeHub(dir);
    const page = hub.open("t1", PID, 3)!; // 3,4,5
    const older = hub.history("t1", page.messages[0].id, 2)!; // 往前取 2 条 → 1,2
    expect(older.messages.map((m) => (m.parts[0] as { text: string }).text)).toEqual(["第1句", "第2句"]);
    expect(older.hasMore).toBe(false);
    rmSync(dir, { recursive: true, force: true });
  });

  test("open 后文件追加 → append 推送；同 id 追加 block → update", async () => {
    const dir = tempClaude();
    makeSession(dir, "sess-a", lines5());
    const hub = makeHub(dir);
    hub.open("t1", PID, 50);
    const events: HubEvent[] = [];
    hub.subscribe("t1", (ev) => events.push(ev));
    const jsonl = join(dir, "projects", "-Users-demo-app", "sess-a.jsonl");
    const assistant = (text: string, uuid: string) =>
      JSON.stringify({ type: "assistant", uuid, timestamp: "2026-11-20T12:00:07.000Z", isSidechain: false, message: { id: "msg_x", role: "assistant", content: [{ type: "text", text }] } });
    writeFileSync(jsonl, userMsg("第6句", "0006") + "\n" + assistant("回复前半", "a0006") + "\n", { flag: "a" });
    await Bun.sleep(300);
    writeFileSync(jsonl, assistant("补充", "a0007") + "\n", { flag: "a" }); // 同 message.id 追加 block
    await Bun.sleep(300);
    expect(events.map((e) => e.kind)).toEqual(["append", "append", "update"]);
    const update = events.at(-1)!;
    expect(update.kind === "update" && update.message.parts.map((p) => (p.kind === "text" ? p.text : p.kind))).toEqual(["回复前半", "补充"]);
    rmSync(dir, { recursive: true, force: true });
  });

  test("文件截断 → reset", async () => {
    const dir = tempClaude();
    makeSession(dir, "sess-a", lines5());
    const hub = makeHub(dir);
    hub.open("t1", PID, 50);
    const events: HubEvent[] = [];
    hub.subscribe("t1", (ev) => events.push(ev));
    writeFileSync(join(dir, "projects", "-Users-demo-app", "sess-a.jsonl"), userMsg("重写", "0009") + "\n");
    await Bun.sleep(300);
    expect(events.some((e) => e.kind === "reset")).toBe(true);
    rmSync(dir, { recursive: true, force: true });
  });

  test("sessionId 变化（/clear、/resume）→ reset 推送", async () => {
    const dir = tempClaude();
    makeSession(dir, "sess-a", lines5());
    const hub = makeHub(dir);
    hub.open("t1", PID, 50);
    const events: HubEvent[] = [];
    hub.subscribe("t1", (ev) => events.push(ev));
    makeSession(dir, "sess-b", [userMsg("新会话第一句", "0010")]);
    await Bun.sleep(600);
    expect(events.some((e) => e.kind === "reset")).toBe(true);
    rmSync(dir, { recursive: true, force: true });
  });

  test("无会话（pid 无文件或 jsonl 未落盘）→ open 返回 null", () => {
    const dir = tempClaude();
    const hub = makeHub(dir);
    expect(hub.open("t1", 99999, 50)).toBeNull();
    mkdirSync(join(dir, "sessions"), { recursive: true });
    writeFileSync(join(dir, "sessions", `${PID}.json`), JSON.stringify({ pid: PID, sessionId: "no-file" }));
    expect(hub.open("t1", PID, 50)).toBeNull();
    rmSync(dir, { recursive: true, force: true });
  });
});
