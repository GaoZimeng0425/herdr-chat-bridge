import { z } from "zod";

/**
 * docs/protocol.md v1 的帧定义（JSON 文本帧，一帧一条，t 判别）。
 * 改这里 = 改协议：先改 protocol.md，重录 fixtures，三端同一个 commit。
 */

export const Agent = z.object({
  terminal: z.string(),
  title: z.string(),
  where: z.string(),
  space: z.string(),
  cwd: z.string(),
  app: z.string(),
  state: z.enum(["idle", "working", "done", "blocked", "error"]).nullable(),
  stateSince: z.number(),
  turn: z.number(),
  hasTranscript: z.boolean(),
  pinned: z.boolean(),
  helpers: z.number(),
  seen: z.number(),
  index: z.string().nullable(),
});
export type Agent = z.infer<typeof Agent>;

export const Space = z.object({
  name: z.string(),
  terminals: z.number(),
  agents: z.number(),
  hottest: z.enum(["idle", "working", "done", "blocked", "error"]).nullable(),
});
export type Space = z.infer<typeof Space>;

const rid = z.number().int().nonnegative();

/** 手机 → bridge */
export const ClientFrame = z.discriminatedUnion("t", [
  z.object({ t: z.literal("auth"), token: z.string(), client: z.string() }),
  z.object({ t: z.literal("agents.list"), rid }),
  z.object({ t: z.literal("spaces.list"), rid }),
  z.object({ t: z.literal("chat.open"), rid, terminal: z.string(), limit: z.number().int().positive().optional() }),
  z.object({ t: z.literal("chat.history"), rid, terminal: z.string(), before: z.string(), limit: z.number().int().positive() }),
  z.object({ t: z.literal("chat.close"), terminal: z.string() }),
  z.object({ t: z.literal("chat.send"), rid, terminal: z.string(), text: z.string() }),
  z.object({ t: z.literal("agent.label"), rid, terminal: z.string(), labels: z.record(z.string()) }),
  z.object({ t: z.literal("agent.interrupt"), rid, terminal: z.string() }),
  z.object({ t: z.literal("prompt.answer"), rid, terminal: z.string(), keys: z.array(z.string()) }),
  z.object({ t: z.literal("screen.read"), rid, terminal: z.string(), lines: z.number().int().nonnegative().optional() }),
]);
export type ClientFrame = z.infer<typeof ClientFrame>;

const ChatMessage = z.object({
  id: z.string(),
  terminal: z.string(),
  role: z.enum(["user", "assistant"]),
  ts: z.string(),
  parts: z.array(
    z.union([
      z.object({ kind: z.literal("text"), text: z.string() }),
      z.object({
        kind: z.literal("tool"),
        toolUseId: z.string(),
        name: z.string(),
        summary: z.string(),
        result: z.object({ ok: z.boolean(), preview: z.string() }).optional(),
      }),
    ]),
  ),
});

const PromptOption = z.object({ label: z.string(), keys: z.array(z.string()) });
const AckError = z.object({ code: z.string(), message: z.string().optional() });

/** bridge → 手机 */
export const ServerFrame = z.discriminatedUnion("t", [
  z.object({ t: z.literal("auth.ok"), bridgeVersion: z.string(), hcVersion: z.string() }),
  z.object({ t: z.literal("agents"), rid: rid.optional(), agents: z.array(Agent) }),
  z.object({ t: z.literal("agent.update"), agent: Agent }),
  z.object({ t: z.literal("spaces"), rid: rid.optional(), spaces: z.array(Space) }),
  z.object({ t: z.literal("agent.gone"), terminal: z.string() }),
  z.object({ t: z.literal("chat.messages"), rid, terminal: z.string(), messages: z.array(ChatMessage), hasMore: z.boolean() }),
  z.object({ t: z.literal("chat.append"), terminal: z.string(), message: ChatMessage }),
  z.object({ t: z.literal("chat.update"), terminal: z.string(), message: ChatMessage }),
  z.object({ t: z.literal("chat.reset"), terminal: z.string() }),
  z.object({ t: z.literal("prompt"), terminal: z.string(), screen: z.string(), options: z.array(PromptOption) }),
  z.object({ t: z.literal("ack"), rid, ok: z.boolean(), error: AckError.optional() }),
]);
export type ServerFrame = z.infer<typeof ServerFrame>;
