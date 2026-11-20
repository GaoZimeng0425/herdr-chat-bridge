import { createServer, type Server as HttpServer } from "node:http";
import { WebSocketServer, WebSocket } from "ws";
import { ClientFrame, type Agent, type ServerFrame } from "./frame";
import { toAgent } from "./agentView";
import { toSpaces } from "./spaceView";
import type { ChatHub } from "./chatHub";
import { resolveSession } from "../session/resolver";
import type { HcTerminal } from "../hc/types";

/** WsServer 需要的 hc 能力（HcClient 满足；测试可 mock）。 */
export type HcFacade = {
  terminals(): HcTerminal[];
  get(address: string): HcTerminal | undefined;
  onChange(cb: (changed: string[], kind: "snapshot" | "event") => void): () => void;
  request<T = unknown>(method: string, params: unknown): Promise<T>;
  hcVersion(): string;
};

export type WsServerOptions = {
  /** 0 = 随机端口（测试）；生产来自 config.listen */
  port: number;
  host?: string;
  token: string;
  hc: HcFacade;
  hub: ChatHub;
  bridgeVersion: string;
  historyLimit: number;
  /** 连接后的对端校验（tailscale whois）；返回 false 拒绝。缺省不校验。 */
  verifyPeer?: (ip: string) => Promise<boolean>;
  authTimeoutMs?: number;
  /** 心跳：每个周期对空闲连接 ping，连续两个周期无 pong 判死 terminate（默认 30s；0=关闭）。 */
  heartbeatMs?: number;
  log?: (msg: string) => void;
};

const AGENT_STATES = new Set(["idle", "working", "done", "blocked", "error"]);

type ConnState = {
  authed: boolean;
  /** 本心跳周期是否收到过 pong（判死用） */
  alive: boolean;
  /** terminal → hub 退订函数 */
  subscriptions: Map<string, () => void>;
};

/**
 * bridge ↔ 手机 WS 协议 v1（docs/protocol.md）。
 * 连接级只存 auth 状态与打开了哪些会话；重连序列固定
 * auth → agents.list → chat.open（bridge 不为单连接保存业务状态）。
 */
export class WsServer {
  private http: HttpServer;
  private wss: WebSocketServer;
  private states = new Map<WebSocket, ConnState>();
  private stopHc!: () => void;
  private heartbeat?: ReturnType<typeof setInterval>;
  readonly port: number;

  constructor(private opts: WsServerOptions) {
    this.http = createServer((_req, res) => {
      res.writeHead(404).end();
    });
    this.port = opts.port;
    this.wss = new WebSocketServer({ server: this.http, path: "/v1" });
  }

  async start(): Promise<void> {
    await new Promise<void>((resolve) => {
      // host 为空时只传 port：listen(0, undefined, cb) 会把 cb 挤掉
      if (this.opts.host) this.http.listen(this.opts.port, this.opts.host, () => resolve());
      else this.http.listen(this.opts.port, () => resolve());
    });
    if (this.opts.port === 0) {
      const addr = this.http.address();
      (this as { port: number }).port = typeof addr === "object" && addr ? addr.port : this.opts.port;
    }
    this.wss.on("connection", (ws, req) => void this.onConnection(ws, req.socket.remoteAddress ?? ""));
    this.stopHc = this.opts.hc.onChange((addrs, kind) => this.onHcChange(addrs, kind));
    this.startHeartbeat();
    this.opts.log?.(`ws: 监听 ${this.opts.host ?? ""}:${this.port}/v1`);
  }

  async stop(): Promise<void> {
    this.stopHc();
    if (this.heartbeat) clearInterval(this.heartbeat);
    for (const [ws, state] of this.states) {
      for (const unsub of state.subscriptions.values()) unsub();
      ws.close(1001);
    }
    this.states.clear();
    await new Promise<void>((resolve) => this.wss.close(() => resolve()));
    await new Promise<void>((resolve) => this.http.close(() => resolve()));
  }

  // —— 连接生命周期 ——

  private async onConnection(ws: WebSocket, ip: string): Promise<void> {
    this.opts.log?.(`ws: 新连接来自 ${ip}`);
    const state: ConnState = { authed: false, alive: true, subscriptions: new Map() };
    this.states.set(ws, state);
    ws.on("pong", () => { state.alive = true; });
    ws.on("close", () => {
      for (const unsub of state.subscriptions.values()) unsub();
      this.states.delete(ws);
    });
    ws.on("message", (data) => void this.onMessage(ws, state, String(data)));

    if (this.opts.verifyPeer) {
      try {
        if (!(await this.opts.verifyPeer(ip))) {
          this.opts.log?.(`ws: 拒绝对端 ${ip}（whois 未通过）`);
          ws.close(4403, "peer not allowed");
          return;
        }
      } catch (err) {
        this.opts.log?.(`ws: whois 失败拒绝 ${ip}: ${String(err)}`);
        ws.close(4403, "whois failed");
        return;
      }
    }

    // 第一帧必须是 auth
    const authTimer = setTimeout(() => {
      if (!state.authed) ws.close(4401, "auth timeout");
    }, this.opts.authTimeoutMs ?? 10_000);
    ws.once("close", () => clearTimeout(authTimer));
    ws.once("message", () => clearTimeout(authTimer));
  }

  private async onMessage(ws: WebSocket, state: ConnState, raw: string): Promise<void> {
    this.opts.log?.(`ws: 收帧 ${raw.slice(0, 300)}`);
    let parsed: unknown;
    try {
      parsed = JSON.parse(raw);
    } catch {
      this.send(ws, { t: "ack", rid: -1, ok: false, error: { code: "bad_request", message: "非 JSON 帧" } });
      return;
    }
    const frame = ClientFrame.safeParse(parsed);
    if (!frame.success) {
      if (!state.authed) {
        this.opts.log?.(`ws: 首帧解析失败拒连: ${JSON.stringify(parsed)}`);
        ws.close(4401, "first frame must be auth");
        return;
      }
      this.send(ws, { t: "ack", rid: -1, ok: false, error: { code: "bad_request", message: "无法解析的帧" } });
      return;
    }
    const f = frame.data;
    if (f.t === "auth") {
      if (state.authed) return; // 重复 auth 忽略
      if (f.token !== this.opts.token) {
        this.opts.log?.("ws: token 不对，close 4401");
        ws.close(4401, "bad token");
        return;
      }
      state.authed = true;
      this.opts.log?.("ws: auth 通过，回 auth.ok");
      this.send(ws, { t: "auth.ok", bridgeVersion: this.opts.bridgeVersion, hcVersion: this.opts.hc.hcVersion() });
      return;
    }
    if (!state.authed) {
      ws.close(4401, "first frame must be auth");
      return;
    }
    try {
      await this.route(ws, state, f);
    } catch (err) {
      this.opts.log?.(`ws: 处理 ${f.t} 出错 ${String(err)}`);
      if ("rid" in f && typeof f.rid === "number") {
        this.send(ws, { t: "ack", rid: f.rid, ok: false, error: { code: "hc_unavailable", message: String(err) } });
      }
    }
  }

  // —— 路由 ——

  private async route(ws: WebSocket, state: ConnState, f: ClientFrame): Promise<void> {
    switch (f.t) {
      case "agents.list": {
        const agents = this.opts.hc
          .terminals()
          .filter((t) => t.status !== null && AGENT_STATES.has(t.status?.state ?? ""))
          .map((t) => toAgent(t, this.hasTranscript(t)));
        this.send(ws, { t: "agents", rid: f.rid, agents });
        return;
      }
      case "spaces.list": {
        this.send(ws, { t: "spaces", rid: f.rid, spaces: toSpaces(this.opts.hc.terminals()) });
        return;
      }
      case "chat.open": {
        const agent = this.requireAgent(ws, f.terminal, f.rid);
        if (!agent) return;
        this.closeSubscription(state, f.terminal);
        const page = this.opts.hub.open(f.terminal, agent.foreground?.pid ?? 0, f.limit ?? this.opts.historyLimit);
        this.send(ws, {
          t: "chat.messages",
          rid: f.rid,
          terminal: f.terminal,
          messages: page?.messages ?? [],
          hasMore: page?.hasMore ?? false,
        });
        if (page) {
          state.subscriptions.set(f.terminal, this.opts.hub.subscribe(f.terminal, (ev) => {
            if (ev.kind === "append") this.send(ws, { t: "chat.append", terminal: ev.terminal, message: ev.message });
            else if (ev.kind === "update") this.send(ws, { t: "chat.update", terminal: ev.terminal, message: ev.message });
            else this.send(ws, { t: "chat.reset", terminal: ev.terminal });
          }));
        }
        return;
      }
      case "chat.history": {
        const page = this.opts.hub.history(f.terminal, f.before, f.limit);
        if (!page) {
          this.send(ws, { t: "ack", rid: f.rid, ok: false, error: { code: "bad_request", message: "会话未打开" } });
          return;
        }
        this.send(ws, { t: "chat.messages", rid: f.rid, terminal: f.terminal, messages: page.messages, hasMore: page.hasMore });
        return;
      }
      case "chat.close":
        this.closeSubscription(state, f.terminal);
        return;
      case "chat.send":
        await this.forwardToHc(ws, f.rid, f.terminal, "terminal.send", { terminal: f.terminal, text: f.text }, "send_failed");
        return;
      case "agent.label":
        // 自定义 label（看板分类用 index 键）；value 空串 = 删除，与 hc `key=` 语义一致
        await this.forwardToHc(ws, f.rid, f.terminal, "terminal.label", { terminal: f.terminal, labels: f.labels });
        return;
      case "agent.interrupt":
        await this.forwardToHc(ws, f.rid, f.terminal, "terminal.interrupt", { terminal: f.terminal });
        return;
      case "prompt.answer":
        await this.forwardToHc(ws, f.rid, f.terminal, "terminal.keys", { terminal: f.terminal, keys: f.keys });
        return;
      case "screen.read":
        // 步骤⑥（确认卡片）实现；协议内占位回执
        this.send(ws, { t: "ack", rid: f.rid, ok: false, error: { code: "bad_request", message: "screen.read 在步骤⑥实现" } });
        return;
    }
  }

  private async forwardToHc(
    ws: WebSocket,
    rid: number,
    terminal: string,
    method: string,
    params: unknown,
    failCode = "hc_unavailable",
  ): Promise<void> {
    const agent = this.requireAgent(ws, terminal, rid);
    if (!agent) return;
    try {
      await this.opts.hc.request(method, params);
      this.send(ws, { t: "ack", rid, ok: true });
    } catch (err) {
      this.send(ws, { t: "ack", rid, ok: false, error: { code: failCode, message: String(err) } });
    }
  }

  /** terminal 必须存在且是 agent（status 上报过）；否则 ack 错误并返回 null。 */
  private requireAgent(ws: WebSocket, terminal: string, rid: number): HcTerminal | null {
    const t = this.opts.hc.get(terminal);
    if (!t) {
      this.send(ws, { t: "ack", rid, ok: false, error: { code: "no_such_terminal" } });
      return null;
    }
    if (t.status === null) {
      this.send(ws, { t: "ack", rid, ok: false, error: { code: "not_an_agent" } });
      return null;
    }
    return t;
  }

  private closeSubscription(state: ConnState, terminal: string): void {
    const unsub = state.subscriptions.get(terminal);
    if (unsub) {
      unsub();
      state.subscriptions.delete(terminal);
    }
  }

  private hasTranscript(t: HcTerminal): boolean {
    const pid = t.foreground?.pid;
    return pid != null && this.opts.hub.hasTranscript(pid);
  }

  // —— hc 事件 → 推送 ——

  private onHcChange(addrs: string[], kind: "snapshot" | "event"): void {
    if (kind === "snapshot") {
      const agents = this.opts.hc
        .terminals()
        .filter((t) => t.status !== null && AGENT_STATES.has(t.status?.state ?? ""))
        .map((t) => toAgent(t, this.hasTranscript(t)));
      this.broadcast({ t: "agents", agents });
      this.lastSpacesJson = null;
      this.maybePushSpaces();
      return;
    }
    this.maybePushSpaces();
    for (const addr of addrs) {
      const t = this.opts.hc.get(addr);
      if (t && t.status !== null) {
        const agent: Agent = toAgent(t, this.hasTranscript(t));
        this.broadcast({ t: "agent.update", agent });
      } else {
        // finished / removed / status 清空 → 手机端移出列表
        this.broadcast({ t: "agent.gone", terminal: addr });
      }
    }
  }

  private lastSpacesJson: string | null = null;

  /** 空间聚合变化才推（created/removed/finished 会改终端数）。 */
  private maybePushSpaces(): void {
    const spaces = toSpaces(this.opts.hc.terminals());
    const json = JSON.stringify(spaces);
    if (json === this.lastSpacesJson) return;
    this.lastSpacesJson = json;
    this.broadcast({ t: "spaces", spaces });
  }

  private broadcast(frame: ServerFrame): void {
    for (const [ws, state] of this.states) {
      if (state.authed) this.send(ws, frame);
    }
  }

  private send(ws: WebSocket, frame: ServerFrame): void {
    if (ws.readyState === WebSocket.OPEN) ws.send(JSON.stringify(frame));
  }

  /** 心跳（RFC 6455 ping/pong）：周期 ping 全部连接，连续两周期无 pong 判死 terminate。
   *  半开/黑洞连接（NAT 超时、Tailscale 断流）靠它及时清除，而不是等下一次发送失败。 */
  private startHeartbeat(): void {
    const interval = this.opts.heartbeatMs ?? 30_000;
    if (interval <= 0) return;
    this.heartbeat = setInterval(() => {
      for (const [ws, state] of this.states) {
        if (ws.readyState !== WebSocket.OPEN) continue;
        if (!state.alive) {
          this.opts.log?.("ws: 心跳两个周期无 pong，terminate");
          ws.terminate(); // close 事件里走统一的退订清理
          continue;
        }
        state.alive = false;
        ws.ping();
      }
    }, interval);
  }
}
