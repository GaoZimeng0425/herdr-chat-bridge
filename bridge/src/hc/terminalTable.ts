import { HcEventParams, HcTerminal } from "./types";

/**
 * 终端表：hc 事件流的归约器。纯逻辑，不碰进程与时间。
 * 关心的类型（技术方案 2.4）：created / finished / removed（列表）
 * 与 status / turn / title / foreground / labels（字段）；其余忽略。
 */
export class TerminalTable {
  private rows = new Map<string, HcTerminal>();
  lastSeq = 0;

  /** events.subscribe 结果与 missed 通知都走这里：整表替换。 */
  applySnapshot(seq: number, terminals: unknown[]): string[] {
    this.rows = new Map(terminals.map((t) => parseTerminal(t)).map((t) => [t.address, t]));
    this.lastSeq = seq;
    return [...this.rows.keys()];
  }

  /** 应用一条 event 通知；返回发生变化的 address（丢弃/忽略时为空）。 */
  applyEvent(ev: HcEventParams): string[] {
    if (ev.seq <= this.lastSeq) return [];
    this.lastSeq = ev.seq;
    switch (ev.type) {
      case "created":
        this.rows.set(ev.terminal, parseTerminal(ev.data));
        return [ev.terminal];
      case "removed":
        this.rows.delete(ev.terminal);
        return [ev.terminal];
    }
    const row = this.rows.get(ev.terminal);
    if (!row) return [];
    switch (ev.type) {
      case "finished":
        this.rows.set(ev.terminal, {
          ...row,
          ...pick(ev.data, ["exit_code", "finished_ms", "reason", "signal"]),
          state: "finished",
        });
        return [ev.terminal];
      case "status": {
        const data = ev.data as { status?: unknown; records?: unknown };
        this.rows.set(ev.terminal, {
          ...row,
          // hc 以后可能给 status 加字段，按已知形状放宽而不是拒收
          ...(data.status === undefined ? {} : { status: data.status as HcTerminal["status"] }),
          ...pick(ev.data, ["reported"]),
          // records = 子 agent 表（键即个数）；没有就是 0（"2 helpers" 的数据源）
          helpers: data.records && typeof data.records === "object" ? Object.keys(data.records as object).length : 0,
        });
        return [ev.terminal];
      }
      case "foreground": {
        // foreground 事件的 data 是扁平的 {argv, cwd, name, pid}（实测）。
        this.rows.set(ev.terminal, {
          ...row,
          foreground: { ...(row.foreground ?? {}), ...(ev.data as object) },
        });
        return [ev.terminal];
      }
      case "labels":
      case "turn":
      case "title": {
        const data = ev.data as Record<string, unknown>;
        const next: HcTerminal = { ...row };
        if (data.labels !== undefined) next.labels = { ...row.labels, ...(data.labels as Record<string, string>) };
        if (data.turn !== undefined) next.turn = data.turn as number;
        if (data.title !== undefined) next.title = data.title as string;
        this.rows.set(ev.terminal, next);
        return [ev.terminal];
      }
      default:
        return [];
    }
  }

  get(address: string): HcTerminal | undefined {
    return this.rows.get(address);
  }

  list(): HcTerminal[] {
    return [...this.rows.values()];
  }
}

function parseTerminal(raw: unknown): HcTerminal {
  return HcTerminal.parse(raw);
}

function pick(data: unknown, keys: string[]): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  if (typeof data !== "object" || data === null) return out;
  for (const key of keys) {
    if ((data as Record<string, unknown>)[key] !== undefined) out[key] = (data as Record<string, unknown>)[key];
  }
  return out;
}
