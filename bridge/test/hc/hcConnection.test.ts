import { afterEach, describe, expect, test } from "bun:test";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { writeFileSync } from "node:fs";
import { HcConnection } from "../../src/hc/hcConnection";

const fakeHcPath = join(import.meta.dir, "fakeHc.ts");
const conns: HcConnection[] = [];

afterEach(async () => {
  for (const conn of conns.splice(0)) await conn.kill();
});

function spawnFake(env: Record<string, string> = {}) {
  const conn = new HcConnection([process.execPath, fakeHcPath], {
    env: { ...process.env, ...env },
    requestTimeoutMs: 2000,
  });
  conns.push(conn);
  return conn;
}

describe("HcConnection", () => {
  test("hello 请求拿到 core 信息", async () => {
    const conn = spawnFake();
    const result = (await conn.request("hello", { generation: 1 })) as {
      core: { name: string }; generation: number;
    };
    expect(result.core.name).toBe("fake-mac");
    expect(result.generation).toBe(1);
  });

  test("未知方法收到 JSON-RPC error 拒绝", async () => {
    const conn = spawnFake();
    expect(conn.request("terminal.keys", { terminal: "t1" })).rejects.toMatchObject({
      code: -32601,
    });
  });

  test("订阅后通知帧回调能收到 event", async () => {
    const frames = join(tmpdir(), `hc-frames-${Date.now()}.ndjson`);
    writeFileSync(frames, `${JSON.stringify({
      jsonrpc: "2.0", method: "event",
      params: { seq: 101, terminal: "t1", type: "created", data: { address: "t1", state: "live", status: null, status_ms: null, turn: 0, title: "", labels: {} } },
    })}\n`);
    const conn = spawnFake({
      FAKE_SNAPSHOT: JSON.stringify({ seq: 100, terminals: [] }),
      FAKE_FRAMES: frames,
    });
    await conn.request("hello", { generation: 1 });
    const seen: Array<{ method: string; params: unknown }> = [];
    conn.onNotification((method, params) => seen.push({ method, params }));
    await conn.request("events.subscribe", {});
    await Bun.sleep(200);
    expect(seen.map((n) => n.method)).toContain("event");
  });

  test("子进程退出后挂起的请求被拒绝", async () => {
    const conn = spawnFake({ FAKE_DIE_AFTER_SUBSCRIBE: "1" });
    await conn.request("hello", { generation: 1 });
    const pending = conn.request("hang", {});
    // 触发订阅让 fake 自杀，期间留一个永远没人回的请求
    void conn.request("events.subscribe", {}).catch(() => {});
    await conn.exited;
    expect(pending).rejects.toThrow();
  });

  test("kill 后进程结束、 exited 兑现", async () => {
    const conn = spawnFake();
    await conn.request("hello", { generation: 1 });
    await conn.kill();
    expect(conn.isAlive()).toBe(false);
  });
});
