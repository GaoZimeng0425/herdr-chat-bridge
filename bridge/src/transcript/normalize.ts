import type { ChatMessage, ChatPart } from "./types";
import { resultPreview, toolSummary } from "./summarize";

/**
 * Claude 会话 jsonl 记录 → 归一化 ChatMessage（技术方案 §4.2）。
 * 独立易碎模块：格式没有公开约定，未知记录类型一律静默跳过，永不抛错。
 *
 * 规则：
 * - user 且 content 是字符串 → user 气泡（剥离 command-name/system-reminder 等系统标签）
 * - user 数组里的 tool_result → 挂回对应 tool_use（按 tool_use_id）；数组里的 text 块是
 *   系统注入（skill 展开等），跳过
 * - assistant 按 message.id 合并多行 block（thinking 跳过），消息 id 取首条记录 uuid
 * - isSidechain 子 agent 对话、未知 type（attachment/mode/ai-title/…）全部跳过
 */
export function normalizeRecords(lines: unknown[], terminal: string): ChatMessage[] {
  const messages: ChatMessage[] = [];
  const byMessageId = new Map<string, ChatMessage>();
  const byToolUseId = new Map<string, ChatPart & { kind: "tool" }>();

  for (const line of lines) {
    let r: Record<string, unknown>;
    try {
      r = JSON.parse(typeof line === "string" ? line : JSON.stringify(line)) as Record<string, unknown>;
    } catch {
      continue; // 坏行（含半行写入）静默跳过
    }
    if (r.isSidechain === true) continue;
    const type = r.type;
    const message = r.message as Record<string, unknown> | undefined;
    const content = message?.content;

    if (type === "user" && message) {
      if (typeof content === "string") {
        const text = stripSystemTags(content);
        if (text.trim() !== "") {
          messages.push({
            id: str(r.uuid) ?? crypto.randomUUID(),
            terminal,
            role: "user",
            ts: str(r.timestamp) ?? "",
            parts: [{ kind: "text", text }],
          });
        }
      } else if (Array.isArray(content)) {
        for (const block of content) attachToolResult(block, byToolUseId);
      }
      continue;
    }

    if (type === "assistant" && message && Array.isArray(content)) {
      const key = str(message.id) ?? str(r.uuid) ?? crypto.randomUUID();
      let msg = byMessageId.get(key);
      if (!msg) {
        msg = {
          id: str(r.uuid) ?? crypto.randomUUID(),
          terminal,
          role: "assistant",
          ts: str(r.timestamp) ?? "",
          parts: [],
        };
        byMessageId.set(key, msg);
        messages.push(msg);
      }
      for (const block of content) {
        const b = block as Record<string, unknown>;
        if (b.type === "text") {
          msg.parts.push({ kind: "text", text: str(b.text) ?? "" });
        } else if (b.type === "tool_use") {
          const part: ChatPart & { kind: "tool" } = {
            kind: "tool",
            toolUseId: str(b.id) ?? crypto.randomUUID(),
            name: str(b.name) ?? "?",
            summary: toolSummary(str(b.name) ?? "?", b.input),
          };
          msg.parts.push(part);
          byToolUseId.set(part.toolUseId, part);
        }
        // thinking 等其他 block：跳过
      }
    }
    // 未知 type：跳过
  }
  return messages;
}

function attachToolResult(block: unknown, byToolUseId: Map<string, ChatPart & { kind: "tool" }>) {
  const b = block as Record<string, unknown>;
  if (b?.type !== "tool_result") return;
  const target = byToolUseId.get(str(b.tool_use_id) ?? "");
  if (!target) return; // 结果先于调用（或来自被过滤的 sidechain）：跳过
  target.result = {
    ok: b.is_error !== true,
    preview: resultPreview(b.content),
  };
}

/** 剥离系统注入标签块，余下内容 trim。 */
export function stripSystemTags(text: string): string {
  return text
    .replace(/<(command-name|command-message|system-reminder|local-command-stdout)>[\s\S]*?<\/\1>/g, "")
    .trim();
}

function str(v: unknown): string | undefined {
  return typeof v === "string" ? v : undefined;
}
