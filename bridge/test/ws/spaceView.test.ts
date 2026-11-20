import { describe, expect, test } from "bun:test";
import { toSpaces } from "../../src/ws/spaceView";
import type { HcTerminal } from "../../src/hc/types";

const t = (address: string, over: Partial<HcTerminal> = {}): HcTerminal => ({
  address, state: "live", status: null, status_ms: null, turn: 0, title: "",
  labels: {}, cwd: "", name: null,
  ...over,
} as HcTerminal);

describe("toSpaces", () => {
  test("全部空间（含无 agent），terminal/agent 分开计，最热只看 agent", () => {
    const spaces = toSpaces([
      t("t1", { labels: { where: "MEETING / 1" }, status: { app: "claude-code", state: "working" } }),
      t("t2", { labels: { where: "MEETING / 2" } }),
      t("t3", { labels: { where: "MEETING / 3" }, status: { app: "claude-code", state: "done" } }),
      t("t4", { labels: { where: "pulse / 1" } }),
      t("t5", { labels: { where: "UI / 1" }, status: { app: "claude-code", state: "idle" } }),
    ]);
    expect(spaces).toEqual([
      { name: "MEETING", terminals: 3, agents: 2, hottest: "working" },
      { name: "pulse", terminals: 1, agents: 0, hottest: null },
      { name: "UI", terminals: 1, agents: 1, hottest: "idle" },
    ]);
  });

  test("finished 终端不计；无 where 归 —；blocked 比 working 热", () => {
    const spaces = toSpaces([
      t("t1", { state: "finished", labels: { where: "OLD / 1" }, status: { app: "x", state: "idle" } }),
      t("t2", {}),
      t("t3", { labels: { where: "A / 1" }, status: { app: "x", state: "blocked" } }),
      t("t4", { labels: { where: "A / 2" }, status: { app: "x", state: "working" } }),
    ]);
    expect(spaces).toEqual([
      { name: "—", terminals: 1, agents: 0, hottest: null },
      { name: "A", terminals: 2, agents: 2, hottest: "blocked" },
    ]);
  });
});
