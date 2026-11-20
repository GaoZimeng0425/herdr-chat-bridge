import { afterEach, describe, expect, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { resolveSession, watchSession } from "../../src/session/resolver";

let watchers: Array<() => void> = [];
afterEach(() => {
  for (const stop of watchers.splice(0)) stop();
});

function tempClaude(): string {
  return mkdtempSync(join(tmpdir(), "claude-"));
}

function makeSession(claudeDir: string, pid: number, sessionId: string, withTranscript = true) {
  mkdirSync(join(claudeDir, "sessions"), { recursive: true });
  mkdirSync(join(claudeDir, "projects", "-Users-demo-project"), { recursive: true });
  writeFileSync(join(claudeDir, "sessions", `${pid}.json`), JSON.stringify({ pid, sessionId, status: "idle" }));
  if (withTranscript) {
    writeFileSync(join(claudeDir, "projects", "-Users-demo-project", `${sessionId}.jsonl`), "");
  }
}

describe("resolveSession", () => {
  test("pid → sessionId → glob 找到 jsonl", () => {
    const dir = tempClaude();
    makeSession(dir, 60554, "0bf4a285-0000-0000-0000-000000000001");
    const resolved = resolveSession(60554, { claudeDir: dir });
    expect(resolved).toMatchObject({ pid: 60554, sessionId: "0bf4a285-0000-0000-0000-000000000001" });
    expect(resolved!.transcriptPath).toBe(
      join(dir, "projects", "-Users-demo-project", "0bf4a285-0000-0000-0000-000000000001.jsonl"),
    );
    rmSync(dir, { recursive: true, force: true });
  });

  test("pid 文件不存在（Claude 没起来或不是 claude）→ null", () => {
    const dir = tempClaude();
    expect(resolveSession(99999, { claudeDir: dir })).toBeNull();
    rmSync(dir, { recursive: true, force: true });
  });

  test("jsonl 还没落盘 → transcriptPath 为 null 但 sessionId 在", () => {
    const dir = tempClaude();
    makeSession(dir, 60554, "0bf4a285-0000-0000-0000-000000000002", false);
    const resolved = resolveSession(60554, { claudeDir: dir });
    expect(resolved).toMatchObject({
      sessionId: "0bf4a285-0000-0000-0000-000000000002",
      transcriptPath: null,
    });
    rmSync(dir, { recursive: true, force: true });
  });

  test("pid 文件坏 JSON → null", () => {
    const dir = tempClaude();
    mkdirSync(join(dir, "sessions"), { recursive: true });
    writeFileSync(join(dir, "sessions", "123.json"), "{broken");
    expect(resolveSession(123, { claudeDir: dir })).toBeNull();
    rmSync(dir, { recursive: true, force: true });
  });
});

describe("watchSession", () => {
  test("sessionId 变化（/clear、/resume）→ 回调给新 resolution", async () => {
    const dir = tempClaude();
    makeSession(dir, 60554, "old-session-0001");
    const seen: string[] = [];
    const stop = watchSession(
      60554,
      (resolved) => seen.push(resolved?.sessionId ?? "null"),
      { claudeDir: dir, debounceMs: 40 },
    );
    watchers.push(stop);
    await Bun.sleep(80); // watcher 就位，初值已回调
    makeSession(dir, 60554, "new-session-0002");
    await Bun.sleep(200);
    expect(seen[0]).toBe("old-session-0001");
    expect(seen.at(-1)).toBe("new-session-0002");
    rmSync(dir, { recursive: true, force: true });
  });
});
