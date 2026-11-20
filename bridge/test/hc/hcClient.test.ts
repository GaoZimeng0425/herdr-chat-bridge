import { afterEach, describe, expect, test } from "bun:test";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { HcClient } from "../../src/hc/hcClient";

const fakeHcPath = join(import.meta.dir, "fakeHc.ts");
let clients: HcClient[] = [];

afterEach(async () => {
  for (const c of clients.splice(0)) await c.stop();
});

function makeClient(env: Record<string, string>, opts: Partial<ConstructorParameters<typeof HcClient>[0]> = {}) {
  const dir = mkdtempSync(join(tmpdir(), "hc-client-"));
  const logPath = join(dir, "conn.log");
  const client = new HcClient({
    command: [process.execPath, fakeHcPath],
    env: { ...process.env, FAKE_LOG: logPath, ...env },
    heartbeatTimeoutMs: 400,
    backoffBaseMs: 60,
    backoffMaxMs: 200,
    requestTimeoutMs: 2000,
    ...opts,
  });
  clients.push(client);
  return { client, logPath, dir };
}

const term = (address: string, over: Record<string, unknown> = {}) => ({
  address, state: "live", status: null, status_ms: null, turn: 0,
  title: `title-${address}`, labels: {}, ...over,
});

const frame = (obj: unknown) => `${JSON.stringify(obj)}\n`;
const logLines = (path: string) => readFileSync(path, "utf8").trim().split("\n").filter(Boolean);
const happened = (path: string, event: string) => logLines(path).filter((l) => l.endsWith(event)).length;

describe("HcClient", () => {
  test("start() 后表来自快照，onChange 收到全量通知", async () => {
    const snapshot = { seq: 100, terminals: [term("t1"), term("t2")] };
    const { client } = makeClient({ FAKE_SNAPSHOT: JSON.stringify(snapshot) });
    const changes: Array<{ addrs: string[]; kind: string }> = [];
    client.onChange((addrs, kind) => changes.push({ addrs: [...addrs], kind }));
    await client.start();
    expect(client.terminals().map((t) => t.address).sort()).toEqual(["t1", "t2"]);
    expect(changes.some((c) => c.kind === "snapshot" && c.addrs.sort().join() === "t1,t2")).toBe(true);
  });

  test("事件帧实时更新表并回调变化的 address", async () => {
    const frames = [
      { jsonrpc: "2.0", method: "event", params: { seq: 101, terminal: "t1", type: "status", data: { status: { app: "claude-code", state: "working" }, reported: true } } },
      { jsonrpc: "2.0", method: "event", params: { seq: 102, terminal: "t9", type: "created", data: term("t9") } },
      { jsonrpc: "2.0", method: "event", params: { seq: 103, terminal: "t2", type: "removed", data: {} } },
    ];
    const framesPath = join(mkdtempSync(join(tmpdir(), "fr-")), "f.ndjson");
    writeFileSync(framesPath, frames.map(frame).join(""));
    const { client } = makeClient({
      FAKE_SNAPSHOT: JSON.stringify({ seq: 100, terminals: [term("t1"), term("t2")] }),
      FAKE_FRAMES: framesPath,
    });
    const changes: string[] = [];
    client.onChange((addrs) => changes.push(...addrs));
    await client.start();
    await Bun.sleep(300);
    expect(client.get("t1")!.status).toEqual({ app: "claude-code", state: "working" });
    expect(client.get("t9")).toBeDefined();
    expect(client.get("t2")).toBeUndefined();
    expect(changes).toContain("t1");
    expect(changes).toContain("t9");
    expect(changes).toContain("t2");
  });

  test("missed 通知整表重建", async () => {
    const frames = [
      { jsonrpc: "2.0", method: "missed", params: { seq: 200, terminals: [term("t7")] } },
    ];
    const framesPath = join(mkdtempSync(join(tmpdir(), "fr-")), "f.ndjson");
    writeFileSync(framesPath, frames.map(frame).join(""));
    const { client } = makeClient({
      FAKE_SNAPSHOT: JSON.stringify({ seq: 100, terminals: [term("t1"), term("t2")] }),
      FAKE_FRAMES: framesPath,
    });
    await client.start();
    await Bun.sleep(300);
    expect(client.terminals().map((t) => t.address)).toEqual(["t7"]);
  });

  test("心跳超时后杀掉重连并重新订阅", async () => {
    // fake 吐完快照后没有任何心跳帧 → 400ms 判死
    const { client, logPath } = makeClient({
      FAKE_SNAPSHOT: JSON.stringify({ seq: 100, terminals: [term("t1")] }),
    });
    await client.start();
    expect(happened(logPath, "connect")).toBeGreaterThanOrEqual(2); // 事件连接 + 请求连接
    await Bun.sleep(1200);
    const connects = happened(logPath, "connect");
    const subscribes = happened(logPath, "subscribe");
    expect(connects).toBeGreaterThanOrEqual(4); // 事件连接至少重连了一轮（+1 事件 +1 请求）
    expect(subscribes).toBeGreaterThanOrEqual(2);
    expect(client.get("t1")).toBeDefined(); // 重连后快照重新应用
    await client.stop();
  });

  test("子进程死亡后退避重启", async () => {
    const { client, logPath } = makeClient({
      FAKE_SNAPSHOT: JSON.stringify({ seq: 100, terminals: [term("t1")] }),
      FAKE_DIE_AFTER_SUBSCRIBE: "1",
    });
    await client.start();
    await Bun.sleep(700);
    expect(happened(logPath, "subscribe")).toBeGreaterThanOrEqual(2);
  });

  test("request() 走请求连接拿到 terminal.list", async () => {
    const { client } = makeClient({
      FAKE_SNAPSHOT: JSON.stringify({ seq: 100, terminals: [term("t1")] }),
    });
    await client.start();
    const result = await client.request<{ terminals: unknown[] }>("terminal.list", {});
    expect(result.terminals).toHaveLength(1);
    // 请求连接不能订阅（plain 模式规则），但 hello/普通请求都在同一条连接上
    expect(await client.request<{ core: { name: string } }>("hello", { generation: 1 })).toMatchObject({
      core: { name: "fake-mac" },
    });
  });

  test("stop() 后进程清理，不再重连", async () => {
    const { client, logPath } = makeClient({
      FAKE_SNAPSHOT: JSON.stringify({ seq: 100, terminals: [term("t1")] }),
    });
    await client.start();
    await client.stop();
    const connectsAtStop = happened(logPath, "connect");
    await Bun.sleep(400);
    expect(happened(logPath, "connect")).toBe(connectsAtStop);
  });
});

describe("HcClient 连接状态", () => {
  test("订阅成功 up，死亡 down，重连再 up", async () => {
    const dir = mkdtempSync(join(tmpdir(), "hc-state-"));
    const logPath = join(dir, "conn.log");
    const client = new HcClient({
      command: [process.execPath, fakeHcPath],
      env: { ...process.env, FAKE_LOG: logPath, FAKE_SNAPSHOT: JSON.stringify({ seq: 100, terminals: [term("t1")] }), FAKE_DIE_AFTER_SUBSCRIBE: "1" },
      heartbeatTimeoutMs: 400,
      backoffBaseMs: 60,
      backoffMaxMs: 200,
      requestTimeoutMs: 2000,
    });
    clients.push(client);
    const states: string[] = [];
    client.onHcState((s) => states.push(s));
    await client.start();
    expect(states[0]).toBe("up");
    await Bun.sleep(700); // fake 订阅即死 → down → 重连 → up …
    expect(states).toContain("down");
    expect(states.filter((s) => s === "up").length).toBeGreaterThanOrEqual(2);
  });
});
