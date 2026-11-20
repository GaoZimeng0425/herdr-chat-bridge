/**
 * 归一化聊天消息（docs/protocol.md 的 ChatMessage）。
 * jsonl 原始记录的桥接产物：bridge 内部与推给手机共用。
 */
export type ChatPart =
  | { kind: "text"; text: string }
  | {
      kind: "tool";
      toolUseId: string;
      name: string;
      summary: string;
      result?: { ok: boolean; preview: string };
    };

export type ChatMessage = {
  /** 首条记录的 uuid（assistant 按 message.id 合并后取最早一条） */
  id: string;
  terminal: string;
  role: "user" | "assistant";
  /** ISO 时间，取首条记录的 timestamp */
  ts: string;
  parts: ChatPart[];
};
