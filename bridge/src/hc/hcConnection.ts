import { spawn, type Subprocess } from "bun";
import { LineReader } from "./lineReader";

/** JSON-RPC 请求/响应错误（hc 侧 {code, message, data?}）。 */
export class RpcError extends Error {
  constructor(
    readonly code: number,
    message: string,
    readonly data?: unknown,
  ) {
    super(message);
  }
}

type ConnOptions = {
  env?: Record<string, string | undefined>;
  requestTimeoutMs?: number;
  log?: (msg: string) => void;
};

/**
 * 一条 `hc connect` 子进程连接：stdin 写 NDJSON 请求，stdout 读响应与通知。
 * 响应按 id 配对；非响应帧（有 method 无 id）走 onNotification。
 * 坏行跳过不崩——hc 侧加新消息类型不能让 bridge 死。
 */
export class HcConnection {
  private proc: Subprocess<"pipe", "pipe", "pipe">;
  private reader = new LineReader();
  private nextId = 1;
  private pending = new Map<number, { resolve: (v: unknown) => void; reject: (e: Error) => void; timer: Timer }>();
  private notificationCb?: (method: string, params: unknown) => void;
  private exitResolve!: () => void;
  readonly exited: Promise<void>;
  private dead = false;

  constructor(
    readonly command: string[],
    private opts: ConnOptions = {},
  ) {
    const [cmd, ...args] = command;
    this.proc = spawn({
      cmd: [cmd, ...args],
      stdin: "pipe",
      stdout: "pipe",
      stderr: "pipe",
      env: this.opts.env as Record<string, string> | undefined,
    });
    this.exited = new Promise((resolve) => {
      this.exitResolve = resolve;
    });
    this.proc.exited.then(
      () => this.finish(),
      () => this.finish(),
    );
    void this.readStdout();
    void this.readStderr();
  }

  onNotification(cb: (method: string, params: unknown) => void) {
    this.notificationCb = cb;
  }

  isAlive() {
    return !this.dead;
  }

  request<T = unknown>(method: string, params: unknown = {}): Promise<T> {
    if (this.dead) return Promise.reject(new Error("hc connection closed"));
    const id = this.nextId++;
    const timeoutMs = this.opts.requestTimeoutMs ?? 10_000;
    return new Promise<T>((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id);
        reject(new Error(`hc request timeout: ${method}`));
      }, timeoutMs);
      this.pending.set(id, {
        resolve: resolve as (v: unknown) => void,
        reject,
        timer,
      });
      this.writeLine({ jsonrpc: "2.0", id, method, params });
    });
  }

  async kill() {
    if (this.dead) return;
    this.proc.kill();
    await this.exited;
  }

  private writeLine(obj: unknown) {
    this.proc.stdin!.write(`${JSON.stringify(obj)}\n`);
  }

  private finish() {
    if (this.dead) return;
    this.dead = true;
    for (const [, p] of this.pending) {
      clearTimeout(p.timer);
      p.reject(new Error("hc connection closed"));
    }
    this.pending.clear();
    this.exitResolve();
  }

  private async readStdout() {
    const stream = this.proc.stdout as ReadableStream<Uint8Array>;
    const decoder = new TextDecoder();
    try {
      for await (const chunk of stream) {
        for (const line of this.reader.feed(decoder.decode(chunk, { stream: true }))) {
          this.handleLine(line);
          if (this.dead) return;
        }
      }
    } catch {
      // 流随进程退出关闭，finish() 已善后
    }
  }

  private async readStderr() {
    const stream = this.proc.stderr as ReadableStream<Uint8Array>;
    const decoder = new TextDecoder();
    try {
      for await (const chunk of stream) {
        const text = decoder.decode(chunk, { stream: true }).trim();
        if (text) this.opts.log?.(`hc stderr: ${text}`);
      }
    } catch {
      // 同上
    }
  }

  private handleLine(line: string) {
    let msg: { id?: number; method?: string; params?: unknown; result?: unknown; error?: { code: number; message: string; data?: unknown } };
    try {
      msg = JSON.parse(line);
    } catch {
      this.opts.log?.(`hc 非 JSON 行已跳过: ${line.slice(0, 120)}`);
      return;
    }
    if (msg.method !== undefined) {
      this.notificationCb?.(msg.method, msg.params);
      return;
    }
    if (msg.id === undefined) return;
    const p = this.pending.get(msg.id);
    if (!p) return;
    this.pending.delete(msg.id);
    clearTimeout(p.timer);
    if (msg.error) p.reject(new RpcError(msg.error.code, msg.error.message, msg.error.data));
    else p.resolve(msg.result);
  }
}
