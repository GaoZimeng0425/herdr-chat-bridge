import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { normalizeRecords } from "../../src/transcript/normalize";
import type { ChatPart } from "../../src/transcript/types";

const toolPart = (p: ChatPart) => p as Extract<ChatPart, { kind: "tool" }>;

// fixture：真实记录形状（claude 2.1.327 抓样），内容虚构。
const fixture = readFileSync(join(import.meta.dir, "fixtures/session-sample.jsonl"), "utf8")
  .split("\n").filter(Boolean).map((l) => JSON.parse(l));

describe("normalizeRecords", () => {
  const messages = normalizeRecords(fixture, "t16y");

  test("整体：5 条消息，顺序与文件一致", () => {
    expect(messages.map((m) => m.role)).toEqual(["user", "assistant", "user", "assistant"]);
    // user/arr:text 是注入内容，按未知跳过（见最后一个 test）
    expect(messages).toHaveLength(4);
  });

  test("用户字符串输入 → user 气泡", () => {
    expect(messages[0]).toMatchObject({
      id: "u0001-0000-0000-0000-000000000001",
      role: "user",
      ts: "2026-11-20T10:00:01.000Z",
      terminal: "t16y",
    });
    expect(messages[0].parts).toEqual([{ kind: "text", text: "帮我看下这个报错" }]);
  });

  test("同一 message.id 的多行 assistant 按 block 顺序合并成一条", () => {
    const a = messages[1];
    expect(a.id).toBe("a0002-0000-0000-0000-000000000002"); // 首条记录的 uuid
    expect(a.ts).toBe("2026-11-20T10:00:02.000Z"); // 首条记录的时间
    expect(a.parts.map((p) => p.kind)).toEqual(["text", "tool", "text"]);
    expect(a.parts[0]).toEqual({ kind: "text", text: "我来看下日志。" });
    expect(a.parts[2]).toEqual({ kind: "text", text: "找到了，是 app.py 第 3 行的拼写问题。" });
  });

  test("tool_use 生成摘要，tool_result 事后挂回对应 part", () => {
    const tool = toolPart(messages[1].parts[1]);
    expect(tool).toMatchObject({
      kind: "tool",
      toolUseId: "toolu_demo_01",
      name: "Bash",
      summary: "看日志末尾", // Bash 优先 input.description
    });
    expect(tool.result).toEqual({ ok: true, preview: 'Traceback (most recent call last):\n  File "app.py", line 3' });
  });

  test("Edit 摘要用文件名；is_error → ok:false；结果 content 是数组也能取文本", () => {
    const tool = toolPart(messages[3].parts[0]);
    expect(tool).toMatchObject({ kind: "tool", name: "Edit", summary: "app.py" });
    expect(tool.result).toEqual({ ok: false, preview: "The file /tmp/demo/app.py has been updated." });
  });

  test("用户输入剥离 command-name / system-reminder 标签", () => {
    expect(messages[2].parts).toEqual([{ kind: "text", text: "那修一下吧" }]);
  });

  test("isSidechain 子 agent 对话不出现", () => {
    const texts = messages.flatMap((m) => m.parts).filter((p) => p.kind === "text").map((p) => (p as { text: string }).text);
    expect(texts.join("\n")).not.toContain("子 agent");
  });

  test("未知记录类型（attachment/ai-title）与 user 数组 text 块注入都跳过", () => {
    const texts = messages.flatMap((m) => m.parts).filter((p) => p.kind === "text").map((p) => (p as { text: string }).text);
    expect(texts.join("\n")).not.toContain("注入内容");
    expect(messages.some((m) => m.id === "at0011-0000-0000-0000-000000000011")).toBe(false);
  });

  test("坏 JSON 行不崩，静默跳过", () => {
    expect(() => normalizeRecords([{ garbage: true }, "not even json", ...fixture], "t16y")).not.toThrow();
    const again = normalizeRecords([{ garbage: true }, "not even json", ...fixture], "t16y");
    expect(again).toHaveLength(4);
  });
});
