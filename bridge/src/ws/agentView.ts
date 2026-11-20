import type { HcTerminal } from "../hc/types";
import type { Agent } from "./frame";

/**
 * hc 终端 → 协议 Agent 视图（技术方案 §3：status 为 null 的终端不进聊天列表，
 * 由调用方过滤；这里只做字段映射）。
 */
export function toAgent(t: HcTerminal, hasTranscript: boolean): Agent {
  const labels = t.labels ?? {};
  return {
    terminal: t.address,
    title: t.title ?? "",
    where: labels.where ?? "",
    space: labels["herdr.space"] ?? "",
    cwd: t.cwd ?? t.foreground?.cwd ?? "",
    app: t.status?.app ?? (t.foreground?.name === "claude" ? "claude-code" : (t.foreground?.name ?? "")),
    state: (t.status?.state as Agent["state"]) ?? null,
    stateSince: t.status_ms ?? 0,
    turn: t.turn,
    hasTranscript,
    pinned: labels["herdr.pinned"] === "1",
    helpers: t.helpers ?? 0,
    seen: Number(labels["herdr.seen"] ?? 0) || 0,
    index: labels.index || null,
  };
}
