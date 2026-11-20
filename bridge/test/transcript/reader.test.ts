import { describe, expect, test } from "bun:test";
import { mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { TranscriptReader } from "../../src/transcript/reader";

const fixture = readFileSync(join(import.meta.dir, "fixtures/session-sample.jsonl"), "utf8");

function tempFile(content = fixture): string {
  const dir = mkdtempSync(join(tmpdir(), "tr-"));
  const path = join(dir, "session.jsonl");
  writeFileSync(path, content);
  return path;
}

const userLine = (text: string, n: string) =>
  `${JSON.stringify({ type: "user", uuid: `u00${n}-0000-0000-0000-0000000000${n}`, timestamp: "2026-11-20T11:00:00.000Z", isSidechain: false, message: { role: "user", content: text } })}\n`;

const assistantTextLine = (msgId: string, text: string, n: string) =>
  `${JSON.stringify({ type: "assistant", uuid: `a00${n}-0000-0000-0000-0000000000${n}`, timestamp: "2026-11-20T11:00:01.000Z", isSidechain: false, message: { id: msgId, role: "assistant", content: [{ type: "text", text }] } })}\n`;

const toolResultLine = (toolUseId: string, preview: string) =>
  `${JSON.stringify({ type: "user", uuid: `ur-${toolUseId}`, timestamp: "2026-11-20T11:00:02.000Z", isSidechain: false, message: { role: "user", content: [{ type: "tool_result", tool_use_id: toolUseId, content: preview }] } })}\n`;

describe("TranscriptReader", () => {
  test("readAll 全量加载；紧接着 poll 无新内容", () => {
    const reader = new TranscriptReader(tempFile(), "t16y");
    expect(reader.readAll()).toHaveLength(4);
    expect(reader.poll()).toEqual({ appended: [], updated: [], reset: false });
  });

  test("追加完整行 → poll 返回 appended", () => {
    const path = tempFile();
    const reader = new TranscriptReader(path, "t16y");
    reader.readAll();
    writeFileSync(path, userLine("第二个问题", "21") + assistantTextLine("msg_demo_C", "回答", "22"), { flag: "a" });
    const delta = reader.poll();
    expect(delta.reset).toBe(false);
    expect(delta.appended.map((m) => m.parts)).toEqual([
      [{ kind: "text", text: "第二个问题" }],
      [{ kind: "text", text: "回答" }],
    ]);
    expect(delta.updated).toEqual([]);
  });

  test("迟到的 tool_result 挂回已有消息 → updated", () => {
    const path = tempFile();
    const reader = new TranscriptReader(path, "t16y");
    reader.readAll();
    writeFileSync(path, toolResultLine("toolu_demo_01", "迟到的结果"), { flag: "a" });
    const delta = reader.poll();
    expect(delta.appended).toEqual([]);
    expect(delta.updated.map((m) => m.id)).toEqual(["a0002-0000-0000-0000-000000000002"]);
    const tool = delta.updated[0].parts.find((p) => p.kind === "tool") as { result?: { preview: string } };
    expect(tool.result?.preview).toBe("迟到的结果");
  });

  test("半行缓存：没写完的行不产出，补齐换行后才产出", () => {
    const path = tempFile();
    const reader = new TranscriptReader(path, "t16y");
    reader.readAll();
    const full = userLine("完整的一句", "31");
    const half = Math.floor(full.length / 2); // 前半不含换行
    writeFileSync(path, full.slice(0, half), { flag: "a" });
    expect(reader.poll().appended).toEqual([]);
    writeFileSync(path, full.slice(half), { flag: "a" }); // 后半以换行收尾
    const delta = reader.poll();
    expect(delta.appended).toHaveLength(1);
    expect((delta.appended[0].parts[0] as { text: string }).text).toBe("完整的一句");
  });

  test("文件截断（变小）→ 视为重写：reset=true，重新全量产出", () => {
    const path = tempFile();
    const reader = new TranscriptReader(path, "t16y");
    reader.readAll();
    writeFileSync(path, userLine("重写后的唯一一句", "41")); // 比原来短
    const delta = reader.poll();
    expect(delta.reset).toBe(true);
    expect(delta.appended).toHaveLength(1);
    expect((delta.appended[0].parts[0] as { text: string }).text).toBe("重写后的唯一一句");
    expect(reader.poll().reset).toBe(false); // 重置后回到正常增量
  });

  test("同一 message.id 追加新 block → updated", () => {
    const path = tempFile();
    const reader = new TranscriptReader(path, "t16y");
    reader.readAll();
    writeFileSync(path, assistantTextLine("msg_demo_A", "补充一句", "51"), { flag: "a" });
    const delta = reader.poll();
    expect(delta.appended).toEqual([]);
    expect(delta.updated.map((m) => m.id)).toEqual(["a0002-0000-0000-0000-000000000002"]);
    expect(delta.updated[0].parts.map((p) => (p.kind === "text" ? p.text : p.kind))).toContain("补充一句");
  });
});
