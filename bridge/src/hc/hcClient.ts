import { HcConnection } from "./hcConnection";
import { TerminalTable } from "./terminalTable";
import { HcEventParams, HcMissedParams, HcSubscribeResult } from "./types";

export type HcClientOptions = {
  /** 子进程命令，如 ["hc","connect"] 或测试里的 [bun, fakeHc.ts]。 */
  command: string[];
  env?: Record<string, string | undefined>;
  /** 超过这么久没有任何 hc 通知（含心跳）就判死重连，默认 45s（心跳 15s×3）。 */
  heartbeatTimeoutMs?: number;
  backoffBaseMs?: number;
  backoffMaxMs?: number;
  requestTimeoutMs?: number;
  log?: (msg: string) => void;
};

type ChangeListener = (changed: string[], kind: "snapshot" | "event") => void;

/**
 * hc 的 bridge 侧客户端：两条 `hc connect` 子进程——
 * 一条 hello + events.subscribe 只收通知（plain 模式订阅后不能发普通请求），
 * 一条 hello 后专发普通请求。各自带监督循环：死亡/心跳超时 → 指数退避重启，
 * 事件连接重启后重新订阅拿新快照。
 */
export class HcClient {
  private table = new TerminalTable();
  private listeners = new Set<ChangeListener>();
  private stateListeners = new Set<(state: "up" | "down") => void>();
  private hcState: "up" | "down" | null = null;
  private running = false;
  private supervisors: Promise<void>[] = [];
  private requestConn?: HcConnection;
  private requestReady: { promise: Promise<void>; resolve: () => void };
  private stopped: { promise: Promise<void>; resolve: () => void };
  private coreVersion: string | null = null;
  private backoffMs: number;
  private readonly opts: Required<Pick<HcClientOptions, "heartbeatTimeoutMs" | "backoffBaseMs" | "backoffMaxMs" | "requestTimeoutMs">> &
    HcClientOptions;

  constructor(options: HcClientOptions) {
    this.opts = {
      heartbeatTimeoutMs: 45_000,
      backoffBaseMs: 1000,
      backoffMaxMs: 30_000,
      requestTimeoutMs: 10_000,
      ...options,
    };
    this.backoffMs = this.opts.backoffBaseMs;
    this.requestReady = this.makeReadyGate();
    this.stopped = this.makeReadyGate();
  }

  /** 启动两条连接；事件连接完成首次订阅后 resolve。 */
  async start(): Promise<void> {
    if (this.running) return;
    this.running = true;
    const firstSubscribe = new Promise<void>((resolve) => {
      const unsubscribe = this.onChange(() => {
        unsubscribe();
        resolve();
      });
    });
    this.supervisors.push(this.superviseEvents(), this.superviseRequests());
    await firstSubscribe;
  }

  async stop(): Promise<void> {
    if (!this.running) return;
    this.running = false;
    this.stopped.resolve();
    await this.requestConn?.kill();
    // 监督循环会在下一次退避/事件检查时发现 running=false 退出
    await Promise.allSettled(this.supervisors);
    this.supervisors = [];
  }

  terminals() {
    return this.table.list();
  }

  get(address: string) {
    return this.table.get(address);
  }

  /** hc 版本（hello 结果），auth.ok 用；还没握手成功时为空串。 */
  hcVersion(): string {
    return this.coreVersion ?? "";
  }

  onChange(cb: ChangeListener): () => void {
    this.listeners.add(cb);
    return () => this.listeners.delete(cb);
  }

  /** hc 连接状态（菜单栏 app 等宿主要用）：订阅成功 up，断开/判死 down；不重复发。 */
  onHcState(cb: (state: "up" | "down") => void): () => void {
    this.stateListeners.add(cb);
    return () => this.stateListeners.delete(cb);
  }

  private emitState(state: "up" | "down") {
    if (this.hcState === state) return;
    this.hcState = state;
    for (const cb of this.stateListeners) cb(state);
  }

  /** 普通请求（terminal.send/keys/read/…），走请求连接。 */
  async request<T = unknown>(method: string, params: unknown = {}): Promise<T> {
    const waitDeadline = Date.now() + this.opts.requestTimeoutMs;
    while (this.running) {
      if (this.requestConn?.isAlive()) {
        return this.requestConn!.request<T>(method, params);
      }
      const left = waitDeadline - Date.now();
      if (left <= 0) throw new Error("hc request connection not ready");
      await Bun.sleep(Math.min(left, 50));
    }
    throw new Error("hc client stopped");
  }

  // —— 监督循环 ——

  private async superviseEvents(): Promise<void> {
    while (this.running) {
      let conn: HcConnection | undefined;
      try {
        conn = new HcConnection(this.opts.command, {
          env: this.opts.env,
          requestTimeoutMs: this.opts.requestTimeoutMs,
          log: this.opts.log,
        });
        await conn.request("hello", { generation: 1 }).then((r) => {
          this.coreVersion = (r as { version?: string }).version ?? this.coreVersion;
        });
        const sub = HcSubscribeResult.parse(await conn.request("events.subscribe", {}));
        this.backoffMs = this.opts.backoffBaseMs;
        let lastAliveAt = Date.now();
        conn.onNotification((method, params) => {
          lastAliveAt = Date.now();
          this.handleNotification(method, params);
        });
        this.applySnapshot(sub.seq, sub.terminals);
        this.emitState("up");
        this.opts.log?.(`hc 事件连接已订阅 seq=${sub.seq}，终端 ${sub.terminals.length} 个`);
        await this.watchAlive(conn, () => lastAliveAt);
      } catch (err) {
        this.opts.log?.(`hc 事件连接断开: ${String(err)}`);
      }
      await conn?.kill();
      if (!this.running) break;
      this.emitState("down");
      const wait = this.takeBackoff();
      this.opts.log?.(`hc 事件连接 ${wait}ms 后重连`);
      await Bun.sleep(wait);
    }
  }

  private async superviseRequests(): Promise<void> {
    while (this.running) {
      let conn: HcConnection | undefined;
      try {
        conn = new HcConnection(this.opts.command, {
          env: this.opts.env,
          requestTimeoutMs: this.opts.requestTimeoutMs,
          log: this.opts.log,
        });
        // spawn 即登记：stop() 抢在 hello 返回前也要能杀到这条连接
        this.requestConn = conn;
        await conn.request("hello", { generation: 1 });
        this.requestReady.resolve();
        this.requestReady = this.makeReadyGate();
        this.opts.log?.("hc 请求连接就绪");
        // 死等退出，或 stop() 闸门先到
        await Promise.race([conn.exited, this.stopped.promise]);
      } catch (err) {
        this.opts.log?.(`hc 请求连接断开: ${String(err)}`);
      }
      this.requestConn = undefined;
      await conn?.kill();
      if (!this.running) break;
      const wait = this.takeBackoff();
      this.opts.log?.(`hc 请求连接 ${wait}ms 后重连`);
      await Bun.sleep(wait);
    }
  }

  /** 心跳判死：周期检查 lastAliveAt，超时杀连接；stop 闸门让 sleep 立刻醒。 */
  private async watchAlive(conn: HcConnection, lastAlive: () => number): Promise<void> {
    const interval = Math.max(this.opts.heartbeatTimeoutMs / 3, 50);
    while (conn.isAlive() && this.running) {
      if (Date.now() - lastAlive() > this.opts.heartbeatTimeoutMs) {
        this.opts.log?.("hc 心跳超时，判死重连");
        await conn.kill();
        return;
      }
      await Promise.race([Bun.sleep(interval), this.stopped.promise]);
    }
  }

  private handleNotification(method: string, params: unknown) {
    if (method === "event") {
      const parsed = HcEventParams.safeParse(params);
      if (!parsed.success) {
        this.opts.log?.(`hc 事件解析失败已跳过: ${JSON.stringify(params).slice(0, 120)}`);
        return;
      }
      const changed = this.table.applyEvent(parsed.data);
      if (changed.length) this.emit(changed, "event");
    } else if (method === "missed") {
      const parsed = HcMissedParams.safeParse(params);
      if (!parsed.success) return;
      this.applySnapshot(parsed.data.seq, parsed.data.terminals);
    }
    // heartbeat 与未知通知：只作活性证明（superviseEvents 里已刷新 lastAliveAt）
  }

  private applySnapshot(seq: number, terminals: unknown[]) {
    const changed = this.table.applySnapshot(seq, terminals);
    this.emit(changed, "snapshot");
  }

  private emit(changed: string[], kind: "snapshot" | "event") {
    if (!changed.length) return;
    for (const cb of this.listeners) cb(changed, kind);
  }

  private takeBackoff(): number {
    const wait = this.backoffMs;
    this.backoffMs = Math.min(this.backoffMs * 2, this.opts.backoffMaxMs);
    return wait;
  }

  private makeReadyGate() {
    let resolve!: () => void;
    const promise = new Promise<void>((r) => (resolve = r));
    return { promise, resolve };
  }
}
