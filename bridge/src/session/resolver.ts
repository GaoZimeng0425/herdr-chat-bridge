import { existsSync, readFileSync, readdirSync, watchFile, unwatchFile } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

/**
 * 终端 → Claude 会话文件的映射（技术方案 §4.1）：
 *   foreground.pid → sessions/<pid>.json 拿 sessionId，
 *   再在 projects 的每个目录下找 <sessionId>.jsonl（glob，不拼目录名）。
 * 目录名是 cwd 编码出来的且非公开约定，所以只 glob 不拼路径。
 */
export type ResolvedSession = {
  pid: number;
  sessionId: string;
  /** jsonl 尚未落盘时为 null（只显示状态不显示聊天） */
  transcriptPath: string | null;
};

export type ResolveOptions = {
  claudeDir?: string;
};

export function resolveSession(pid: number, opts: ResolveOptions = {}): ResolvedSession | null {
  const claudeDir = opts.claudeDir ?? join(homedir(), ".claude");
  const pidFile = join(claudeDir, "sessions", `${pid}.json`);
  if (!existsSync(pidFile)) return null;
  let sessionId: string | undefined;
  try {
    sessionId = JSON.parse(readFileSync(pidFile, "utf8")).sessionId;
  } catch {
    return null; // 坏文件：当没起来
  }
  if (typeof sessionId !== "string" || sessionId === "") return null;
  return { pid, sessionId, transcriptPath: findTranscript(claudeDir, sessionId) };
}

function findTranscript(claudeDir: string, sessionId: string): string | null {
  const projectsDir = join(claudeDir, "projects");
  let entries: string[];
  try {
    entries = readdirSync(projectsDir);
  } catch {
    return null;
  }
  for (const dir of entries) {
    const candidate = join(projectsDir, dir, `${sessionId}.jsonl`);
    if (existsSync(candidate)) return candidate;
  }
  return null;
}

export type WatchOptions = ResolveOptions & {
  debounceMs?: number;
};

/**
 * 监听 sessions/<pid>.json 变化（sessionId 变了 = /clear 或 /resume，调用方推 chat.reset）。
 * 初次注册立即回调一次当前值；pid 文件消失时回调 null。返回停止函数。
 */
export function watchSession(
  pid: number,
  cb: (resolved: ResolvedSession | null) => void,
  opts: WatchOptions = {},
): () => void {
  const claudeDir = opts.claudeDir ?? join(homedir(), ".claude");
  const debounceMs = opts.debounceMs ?? 500;
  const pidFile = join(claudeDir, "sessions", `${pid}.json`);
  let timer: ReturnType<typeof setTimeout> | undefined;
  let lastKey = "\u0000init";
  const listener = () => {
    clearTimeout(timer);
    timer = setTimeout(() => {
      const resolved = resolveSession(pid, { claudeDir });
      const key = resolved ? `${resolved.sessionId}:${resolved.transcriptPath ?? "-"}` : "null";
      if (key === lastKey) return;
      lastKey = key;
      cb(resolved);
    }, debounceMs);
  };
  watchFile(pidFile, { interval: Math.max(debounceMs, 200) }, listener);
  listener(); // 初值（经 debounce）
  return () => {
    clearTimeout(timer);
    unwatchFile(pidFile, listener);
  };
}
