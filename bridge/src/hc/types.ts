import { z } from "zod";

/**
 * hc 协议类型的 bridge 侧子集。字段形状以 2026-11-20 对 herdr-core 0.1.21 的
 * 实测抓包为准（docs/技术方案.md 第 2 节）；未知字段 passthrough 保留，
 * 未知事件类型由 TerminalTable 忽略——hc 加新事件不能让 bridge 崩。
 */

export const HcStatus = z.object({
  app: z.string(),
  state: z.string(),
  msg: z.string().optional(),
});
export type HcStatus = z.infer<typeof HcStatus>;

export const HcForeground = z.object({
  argv: z.array(z.string()).nullable().optional(),
  cwd: z.string().nullable().optional(),
  name: z.string().nullable().optional(),
  pid: z.number().nullable().optional(),
});
export type HcForeground = z.infer<typeof HcForeground>;

export const HcTerminal = z
  .object({
    address: z.string(),
    state: z.enum(["live", "finished"]),
    status: HcStatus.nullable(),
    status_ms: z.number().nullable(),
    turn: z.number(),
    title: z.string().nullable().optional(),
    labels: z.record(z.string()),
    cwd: z.string().nullable().optional(),
    name: z.string().nullable().optional(),
    foreground: HcForeground.nullable().optional(),
    /** 子 agent 数（bridge 归约 status.records 得出，非 hc 原生字段） */
    helpers: z.number().optional(),
  })
  .passthrough();
export type HcTerminal = z.infer<typeof HcTerminal>;

export const HcSubscribeResult = z.object({
  channel: z.number().nullable().optional(),
  seq: z.number(),
  terminals: z.array(HcTerminal),
});

/** `method:"event"` 通知的 params。 */
export const HcEventParams = z.object({
  seq: z.number(),
  terminal: z.string(),
  type: z.string(),
  data: z.unknown(),
});
export type HcEventParams = z.infer<typeof HcEventParams>;

/** `method:"missed"` 通知的 params：一份新快照，seq 不大于它的事件都要丢。 */
export const HcMissedParams = HcSubscribeResult;
