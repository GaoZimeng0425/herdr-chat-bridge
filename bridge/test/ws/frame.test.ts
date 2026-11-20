import { describe, expect, test } from "bun:test";
import { Agent, ClientFrame, ServerFrame } from "../../src/ws/frame";
import { toAgent } from "../../src/ws/agentView";
import type { HcTerminal } from "../../src/hc/types";

describe("frame zod schemas", () => {
  test("auth 帧解析", () => {
    const f = ClientFrame.parse({ t: "auth", token: "abc", client: "android/1.0.0" });
    expect(f).toMatchObject({ t: "auth", token: "abc" });
  });

  test("chat.open 可带可选 limit", () => {
    expect(ClientFrame.parse({ t: "chat.open", rid: 1, terminal: "t1", limit: 10 })).toMatchObject({ limit: 10 });
    expect(ClientFrame.parse({ t: "chat.open", rid: 1, terminal: "t1" })).toMatchObject({ terminal: "t1" });
  });

  test("未知 t 拒收", () => {
    expect(ClientFrame.safeParse({ t: "wat", rid: 1 }).success).toBe(false);
  });

  test("缺 rid 的请求帧拒收（auth/chat.close 除外）", () => {
    expect(ClientFrame.safeParse({ t: "agents.list" }).success).toBe(false);
    expect(ClientFrame.safeParse({ t: "chat.close", terminal: "t1" }).success).toBe(true);
  });

  test("ServerFrame：ack 可不带 error，agents 带数组", () => {
    expect(ServerFrame.safeParse({ t: "ack", rid: 1, ok: true }).success).toBe(true);
    expect(ServerFrame.safeParse({ t: "agents", agents: [] }).success).toBe(true);
  });
});

describe("toAgent（HcTerminal → 协议 Agent）", () => {
  const base: HcTerminal = {
    address: "t16y",
    state: "live",
    status: { app: "claude-code", state: "working" },
    status_ms: 1795143988887,
    turn: 3,
    title: "调研",
    labels: { where: "MEETING / 2" },
    cwd: "/tmp/repo",
    name: null,
    foreground: { name: "claude", pid: 123, cwd: "/tmp/repo", argv: ["claude"] },
  };

  test("全字段映射", () => {
    expect(toAgent(base, true)).toEqual({
      terminal: "t16y",
      title: "调研",
      where: "MEETING / 2",
      space: "",
      cwd: "/tmp/repo",
      app: "claude-code",
      state: "working",
      stateSince: 1795143988887,
      turn: 3,
      hasTranscript: true,
      pinned: false,
      helpers: 0,
      seen: 0,
      index: null,
    });
  });

  test("herdr labels 映射：pinned/space/seen/index/helpers", () => {
    const agent = toAgent(
      {
        ...base,
        helpers: 2,
        labels: { where: "MEETING / 2", "herdr.pinned": "1", "herdr.space": "sp45", "herdr.seen": "7", index: "waiting" },
      },
      true,
    );
    expect(agent).toMatchObject({ pinned: true, space: "sp45", seen: 7, index: "waiting", helpers: 2 });
  });

  test("status 为 null：state=null，app 用 foreground.name 映射（claude→claude-code）", () => {
    const agent = toAgent({ ...base, status: null, status_ms: null, foreground: { name: "zsh", pid: 9 } }, false);
    expect(agent.state).toBeNull();
    expect(agent.app).toBe("zsh");
    expect(agent.stateSince).toBe(0);
    expect(agent.hasTranscript).toBe(false);
  });

  test("labels.where 缺省为空串", () => {
    expect(toAgent({ ...base, labels: {} }, false).where).toBe("");
  });
});

describe("Agent v1.1 字段与 agent.label 帧", () => {
  test("Agent 解析 pinned/helpers/seen/index/space", () => {
    const a = Agent.parse({
      terminal: "t", title: "", where: "M / 1", space: "sp1", cwd: "", app: "claude-code",
      state: null, stateSince: 0, turn: 0, hasTranscript: false,
      pinned: true, helpers: 2, seen: 3, index: "waiting",
    });
    expect(a).toMatchObject({ pinned: true, helpers: 2, seen: 3, index: "waiting", space: "sp1" });
  });

  test("agent.label 客户端帧解析（labels 键值，空串=删除）", () => {
    const f = ClientFrame.parse({ t: "agent.label", rid: 1, terminal: "tA", labels: { index: "idea", note: "" } });
    expect(f).toMatchObject({ t: "agent.label", labels: { index: "idea", note: "" } });
  });
});
