import type { HcTerminal } from "../hc/types";

/** 协议 v1.2 的 Space 视图（含无 agent 的空间）。 */
export type SpaceView = {
  name: string;
  terminals: number;
  agents: number;
  hottest: "idle" | "working" | "done" | "blocked" | "error" | null;
};

const HOT_ORDER = ["blocked", "working", "idle", "done", "error"];

/**
 * 从 hc 终端表聚合空间列表：where 前缀为名，全部终端计数（含普通终端），
 * agent 数与最热状态只看上报过 status 的。live 状态才计。
 */
export function toSpaces(terminals: HcTerminal[]): SpaceView[] {
  const byName = new Map<string, { terminals: number; agents: number; states: string[] }>();
  for (const t of terminals) {
    if (t.state !== "live") continue;
    const name = (t.labels?.where ?? "").split(" /")[0] || "—";
    const entry = byName.get(name) ?? { terminals: 0, agents: 0, states: [] };
    entry.terminals += 1;
    if (t.status !== null) {
      entry.agents += 1;
      entry.states.push(t.status.state);
    }
    byName.set(name, entry);
  }
  return [...byName.entries()].map(([name, e]) => ({
    name,
    terminals: e.terminals,
    agents: e.agents,
    hottest: e.states.length
      ? (e.states.reduce((a, b) => (rank(a) <= rank(b) ? a : b)) as SpaceView["hottest"])
      : null,
  }));
}

function rank(state: string): number {
  const i = HOT_ORDER.indexOf(state);
  return i < 0 ? 99 : i;
}
