import { afterEach, describe, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { connect as tcpConnect } from "node:net";
import WebSocket, { type RawData } from "ws";
import { WsServer, type HcFacade } from "../../src/ws/server";
import { ChatHub } from "../../src/ws/chatHub";
import type { HcTerminal } from "../../src/hc/types";

const PID = 61001;

function tempClaude(): string {
  const dir = mkdtempSync(join(tmpdir(), "wssrv-"));
  mkdirSync(join(dir, "sessions"), { recursive: true });
  mkdirSync(join(dir, "projects", "-Users-demo-app"), { recursive: true });
  writeFileSync(join(dir, "sessions", `${PID}.json`), JSON.stringify({ pid: PID, sessionId: "sess-ws" }));
  writeFileSync(
    join(dir, "projects", "-Users-demo-app", "sess-ws.jsonl"),
    [1, 2, 3].map((i) => JSON.stringify({ type: "user", uuid: `u00${i}`, timestamp: "2026-11-20T12:00:00.000Z", isSidechain: false, message: { role: "user", content: `消息${i}` } })).join("\n") + "\n",
  );
  return dir;
}

const agentTerminal: HcTerminal = {
  address: "tA", state: "live",
  status: { app: "claude-code", state: "idle" }, status_ms: 1, turn: 1,
  title: "演示", labels: { where: "UI / 1" }, cwd: "/tmp/app", name: null,
  foreground: { name: "claude", pid: PID, cwd: "/tmp/app", argv: [] },
};
const plainTerminal: HcTerminal = { ...agentTerminal, address: "tP", status: null, foreground: { name: "zsh", pid: 5 } };

function makeHc(): HcFacade & { requests: Array<{ method: string; params: unknown }>; notify: (kind: "snapshot" | "event") => void } {
  const table = new Map([["tA", agentTerminal], ["tP", plainTerminal]]);
  const listeners = new Set<(addrs: string[], kind: "snapshot" | "event") => void>();
  const requests: Array<{ method: string; params: unknown }> = [];
  return {
    terminals: () => [...table.values()],
    get: (addr: string) => table.get(addr),
    onChange: (cb) => {
      listeners.add(cb);
      return () => listeners.delete(cb);
    },
    request: async <T,>(method: string, params: unknown): Promise<T> => {
      requests.push({ method, params });
      return {} as T;
    },
    hcVersion: () => "0.1.21-test",
    requests,
    notify: (kind) => {
      for (const cb of listeners) cb(["tA"], kind);
    },
  };
}

let servers: Array<{ server: WsServer; hub: ChatHub; dir: string }> = [];
afterEach(async () => {
  for (const s of servers.splice(0)) {
    await s.server.stop();
    await s.hub.stop();
    rmSync(s.dir, { recursive: true, force: true });
  }
});

async function makeServer() {
  const dir = tempClaude();
  const hub = new ChatHub({ claudeDir: dir, pollIntervalMs: 40, watchDebounceMs: 60 });
  const hc = makeHc();
  const server = new WsServer({ port: 0, hc, hub, token: "tok123", bridgeVersion: "0.2.0-test", historyLimit: 2 });
  await server.start();
  servers.push({ server, hub, dir });
  return { server, hub, hc, dir, url: `ws://127.0.0.1:${server.port}/v1` };
}

function connect(url: string) {
  const ws = new WebSocket(url);
  const opened = new Promise<void>((resolve, reject) => {
    ws.once("open", resolve);
    ws.once("error", reject);
  });
  return { ws, opened };
}

const send = (ws: WebSocket, obj: unknown) => ws.send(JSON.stringify(obj));

async function frames(ws: WebSocket, n: number, timeoutMs = 3000): Promise<any[]> {
  const out: any[] = [];
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`等 ${n} 帧超时，已收到 ${out.length}: ${JSON.stringify(out)}`)), timeoutMs);
    ws.on("message", (data: RawData) => {
      out.push(JSON.parse(String(data)));
      if (out.length >= n) {
        clearTimeout(timer);
        resolve(out);
      }
    });
  });
}

async function authedConn(url: string) {
  const { ws, opened } = connect(url);
  await opened;
  send(ws, { t: "auth", token: "tok123", client: "test/1" });
  const [authOk] = await frames(ws, 1);
  expect(authOk.t).toBe("auth.ok");
  return ws;
}

describe("WsServer 鉴权", () => {
  test("错 token → close 4401", async () => {
    const { url } = await makeServer();
    const { ws, opened } = connect(url);
    await opened;
    send(ws, { t: "auth", token: "wrong", client: "test" });
    const code = await new Promise<number>((resolve) => ws.once("close", (c: number) => resolve(c)));
    expect(code).toBe(4401);
  });

  test("第一帧不是 auth → close 4401", async () => {
    const { url } = await makeServer();
    const { ws, opened } = connect(url);
    await opened;
    send(ws, { t: "agents.list", rid: 1 });
    const code = await new Promise<number>((resolve) => ws.once("close", (c: number) => resolve(c)));
    expect(code).toBe(4401);
  });

  test("auth 后重复 auth 或坏帧不炸连接", async () => {
    const { url } = await makeServer();
    const ws = await authedConn(url);
    send(ws, { t: "agents.list", rid: 7 });
    send(ws, "这不是json");
    const [agents, bad] = await frames(ws, 2);
    expect(agents).toMatchObject({ t: "agents", rid: 7 });
    expect(bad).toMatchObject({ t: "ack", ok: false, error: { code: "bad_request" } });
    ws.close();
  });
});

describe("WsServer 协议路由", () => {
  test("agents.list：只列 status!=null 的 agent，rid 带回，hasTranscript 正确", async () => {
    const { url } = await makeServer();
    const ws = await authedConn(url);
    send(ws, { t: "agents.list", rid: 42 });
    const [frame] = await frames(ws, 1);
    expect(frame.rid).toBe(42);
    expect(frame.agents).toHaveLength(1);
    expect(frame.agents[0]).toMatchObject({ terminal: "tA", app: "claude-code", state: "idle", hasTranscript: true, where: "UI / 1" });
    ws.close();
  });

  test("chat.open → 最近消息（默认 limit=historyLimit）+ 追加推 chat.append + close 停推", async () => {
    const { url, dir } = await makeServer();
    const ws = await authedConn(url);
    const jsonl = join(dir, "projects", "-Users-demo-app", "sess-ws.jsonl");
    const all: any[] = [];
    ws.on("message", (data: RawData) => all.push(JSON.parse(String(data))));

    send(ws, { t: "chat.open", rid: 1, terminal: "tA" });
    await frames(ws, 1);
    expect(all[0]).toMatchObject({ t: "chat.messages", rid: 1, terminal: "tA", hasMore: true });
    expect(all[0].messages.map((m: any) => m.parts[0].text)).toEqual(["消息2", "消息3"]); // historyLimit: 2

    send(ws, { t: "chat.history", rid: 2, terminal: "tA", before: all[0].messages[0].id, limit: 5 });
    await frames(ws, 1);
    expect(all[1]).toMatchObject({ t: "chat.messages", rid: 2, hasMore: false });
    expect(all[1].messages.map((m: any) => m.parts[0].text)).toEqual(["消息1"]);

    writeFileSync(jsonl, JSON.stringify({ type: "user", uuid: "u004", timestamp: "2026-11-20T12:00:04.000Z", isSidechain: false, message: { role: "user", content: "手机来的新消息" } }) + "\n", { flag: "a" });
    const appendFrame = await new Promise<any>((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error("没等到 chat.append")), 3000);
      const check = setInterval(() => {
        const hit = all.find((f) => f.t === "chat.append");
        if (hit) {
          clearTimeout(timer);
          clearInterval(check);
          resolve(hit);
        }
      }, 30);
    });
    expect(appendFrame).toMatchObject({ t: "chat.append", terminal: "tA" });
    expect(appendFrame.message.parts[0].text).toBe("手机来的新消息");

    send(ws, { t: "chat.close", terminal: "tA" });
    await Bun.sleep(100);
    const countAfterClose = all.length;
    writeFileSync(jsonl, JSON.stringify({ type: "user", uuid: "u005", timestamp: "2026-11-20T12:00:05.000Z", isSidechain: false, message: { role: "user", content: "close 之后不该出现" } }) + "\n", { flag: "a" });
    await Bun.sleep(400);
    expect(all.length).toBe(countAfterClose); // 停推
    ws.close();
  });

  test("chat.send → 透传 hc terminal.send + ack ok", async () => {
    const { url, hc } = await makeServer();
    const ws = await authedConn(url);
    send(ws, { t: "chat.send", rid: 5, terminal: "tA", text: "手机上发的话" });
    const [ack] = await frames(ws, 1);
    expect(ack).toMatchObject({ t: "ack", rid: 5, ok: true });
    expect(hc.requests).toContainEqual({ method: "terminal.send", params: { terminal: "tA", text: "手机上发的话" } });
    ws.close();
  });

  test("chat.open 对普通终端（status null）→ ack not_an_agent", async () => {
    const { url } = await makeServer();
    const ws = await authedConn(url);
    send(ws, { t: "chat.open", rid: 1, terminal: "tP" });
    const [ack] = await frames(ws, 1);
    expect(ack).toMatchObject({ t: "ack", rid: 1, ok: false, error: { code: "not_an_agent" } });
    ws.close();
  });

  test("agent.interrupt / prompt.answer 透传 hc", async () => {
    const { url, hc } = await makeServer();
    const ws = await authedConn(url);
    send(ws, { t: "agent.interrupt", rid: 1, terminal: "tA" });
    send(ws, { t: "prompt.answer", rid: 2, terminal: "tA", keys: ["down", "enter"] });
    await frames(ws, 2);
    expect(hc.requests).toContainEqual({ method: "terminal.interrupt", params: { terminal: "tA" } });
    expect(hc.requests).toContainEqual({ method: "terminal.keys", params: { terminal: "tA", keys: ["down", "enter"] } });
    ws.close();
  });

  test("hc 事件 → agent.update 推送；snapshot → agents 全量推送", async () => {
    const { url, hc } = await makeServer();
    const ws = await authedConn(url);
    send(ws, { t: "agents.list", rid: 1 });
    await frames(ws, 1); // 先排掉响应
    hc.notify("event");
    const [update] = await frames(ws, 1);
    expect(update).toMatchObject({ t: "agent.update", agent: { terminal: "tA" } });
    hc.notify("snapshot");
    const [agents] = await frames(ws, 1);
    expect(agents).toMatchObject({ t: "agents", agents: [{ terminal: "tA" }] });
    ws.close();
  });
});

describe("agent.label 透传", () => {
  test("手机设置看板分类 → hc terminal.label（空串原样透传=删除）", async () => {
    const { url, hc } = await makeServer();
    const ws = await authedConn(url);
    send(ws, { t: "agent.label", rid: 9, terminal: "tA", labels: { index: "waiting" } });
    send(ws, { t: "agent.label", rid: 10, terminal: "tA", labels: { index: "" } });
    const [ack1, ack2] = await frames(ws, 2);
    expect(ack1).toMatchObject({ t: "ack", rid: 9, ok: true });
    expect(ack2).toMatchObject({ t: "ack", rid: 10, ok: true });
    expect(hc.requests).toContainEqual({ method: "terminal.label", params: { terminal: "tA", labels: { index: "waiting" } } });
    expect(hc.requests).toContainEqual({ method: "terminal.label", params: { terminal: "tA", labels: { index: "" } } });
    ws.close();
  });
});

describe("心跳 ping/pong", () => {
  async function makeHeartbeatServer(heartbeatMs: number) {
    const dir = tempClaude();
    const hub = new ChatHub({ claudeDir: dir, pollIntervalMs: 40, watchDebounceMs: 60 });
    const hc = makeHc();
    const server = new WsServer({ port: 0, hc, hub, token: "tok123", bridgeVersion: "0.2.0-test", historyLimit: 2, heartbeatMs });
    await server.start();
    servers.push({ server, hub, dir });
    return `ws://127.0.0.1:${server.port}/v1`;
  }

  test("空闲连接会收到 ping", async () => {
    const url = await makeHeartbeatServer(60);
    const ws = new WebSocket(url);
    const gotPing = new Promise<void>((resolve) => ws.on("ping", () => resolve()));
    await new Promise<void>((resolve, reject) => { ws.once("open", resolve); ws.once("error", reject); });
    await gotPing; // ws 客户端会自动回 pong
    ws.close();
  });

  test("两个周期没 pong 的僵尸连接被 terminate", async () => {
    const url = await makeHeartbeatServer(60);
    const u = new URL(url);
    // 裸 TCP 握手：连上但永不回 pong（模拟黑洞/半死对端）
    const sock = tcpConnect({ host: u.hostname, port: Number(u.port) });
    // 消费对端数据（不解析），close/error 任一即算被清除
    const closed = new Promise<void>((resolve) => {
      sock.on("close", resolve);
      sock.on("error", resolve);
      sock.on("data", () => {});
    });
    await new Promise<void>((resolve) => sock.on("connect", resolve));
    sock.write(
      `GET /v1 HTTP/1.1\r\nHost: ${u.host}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n` +
      `Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n`,
    );
    await closed; // 服务端 terminate → 连接关闭
  });
});
