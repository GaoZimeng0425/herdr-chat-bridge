import { watch } from "node:fs";
import { resolveSession, watchSession } from "../session/resolver";
import { TranscriptReader } from "../transcript/reader";
import type { ChatMessage } from "../transcript/types";

export type HubEvent =
  | { kind: "append"; terminal: string; message: ChatMessage }
  | { kind: "update"; terminal: string; message: ChatMessage }
  | { kind: "reset"; terminal: string };

export type ChatPage = { messages: ChatMessage[]; hasMore: boolean };

type Entry = {
  pid: number;
  sessionId: string;
  reader: TranscriptReader | null;
  transcriptPath: string | null;
  listeners: Set<(ev: HubEvent) => void>;
  stopSessionWatch?: () => void;
  stopFileWatch?: () => void;
  pollTimer?: ReturnType<typeof setInterval>;
};

export type ChatHubOptions = {
  claudeDir?: string;
  /** fs.watch 之外的轮询兜底（技术方案 §4.3：fs.watch + 2s 轮询） */
  pollIntervalMs?: number;
  watchDebounceMs?: number;
  log?: (msg: string) => void;
};

/**
 * 每个终端一份会话资源（reader + 会话切换监听 + 增量轮询），
 * 多连接共享，最后一个订阅者退订时拆除（技术方案 §5：bridge 不为单连接存状态）。
 */
export class ChatHub {
  private entries = new Map<string, Entry>();

  constructor(private opts: ChatHubOptions = {}) {}

  /** 打开（或复用）某终端的会话；返回最近 limit 条。无会话文件时 null。 */
  open(terminal: string, pid: number, limit: number): ChatPage | null {
    let entry = this.entries.get(terminal);
    const needsRebuild = !entry || entry.pid !== pid;
    if (needsRebuild) {
      if (entry) this.teardown(terminal);
      const resolved = resolveSession(pid, { claudeDir: this.opts.claudeDir });
      if (!resolved || !resolved.transcriptPath) return null; // 没起完 / 不是 Claude / jsonl 未落盘
      entry = {
        pid,
        sessionId: resolved.sessionId,
        reader: new TranscriptReader(resolved.transcriptPath, terminal),
        transcriptPath: resolved.transcriptPath,
        listeners: new Set(),
      };
      this.entries.set(terminal, entry);
      this.watchForChanges(terminal, entry);
      this.opts.log?.(`hub: ${terminal} 会话 ${resolved.sessionId.slice(0, 8)}`);
    }
    const all = entry!.reader!.readAll();
    return { messages: all.slice(-limit), hasMore: all.length > limit };
  }

  /** 往前翻页：before 之前的 limit 条。 */
  history(terminal: string, before: string, limit: number): ChatPage | null {
    const entry = this.entries.get(terminal);
    if (!entry?.reader) return null;
    const all = entry.reader.readAll();
    const idx = all.findIndex((m) => m.id === before);
    if (idx <= 0) return { messages: [], hasMore: false };
    const start = Math.max(0, idx - limit);
    return { messages: all.slice(start, idx), hasMore: start > 0 };
  }

  /** 该 pid 是否有已落盘的会话文件（Agent.hasTranscript 的数据源）。 */
  hasTranscript(pid: number): boolean {
    return resolveSession(pid, { claudeDir: this.opts.claudeDir })?.transcriptPath != null;
  }

  subscribe(terminal: string, listener: (ev: HubEvent) => void): () => void {
    const entry = this.entries.get(terminal);
    if (!entry) return () => {};
    entry.listeners.add(listener);
    return () => {
      entry.listeners.delete(listener);
      if (entry.listeners.size === 0) this.teardown(terminal);
    };
  }

  /** chat.close：连接层的订阅退订由 subscribe 返回的函数完成。 */
  async stop(): Promise<void> {
    for (const terminal of [...this.entries.keys()]) this.teardown(terminal);
  }

  private watchForChanges(terminal: string, entry: Entry): void {
    // 会话切换：sessionId 变了 → reset + 换 reader（手机 reset 后重新 chat.open）
    entry.stopSessionWatch = watchSession(
      entry.pid,
      (resolved) => {
        if (!resolved) return; // pid 文件没了（claude 退了）：保留已有内容
        if (resolved.sessionId === entry.sessionId) return;
        entry.sessionId = resolved.sessionId;
        if (resolved.transcriptPath) {
          if (entry.stopFileWatch) entry.stopFileWatch();
          entry.transcriptPath = resolved.transcriptPath;
          entry.reader = new TranscriptReader(resolved.transcriptPath, terminal);
          this.watchFile(terminal, entry);
          this.emit(terminal, { kind: "reset", terminal });
          this.opts.log?.(`hub: ${terminal} 会话切换 → ${resolved.sessionId.slice(0, 8)}，已推 reset`);
        }
      },
      { claudeDir: this.opts.claudeDir, debounceMs: this.opts.watchDebounceMs ?? 500 },
    );
    this.watchFile(terminal, entry);
    entry.pollTimer = setInterval(() => this.poll(terminal), this.opts.pollIntervalMs ?? 2000);
  }

  private watchFile(terminal: string, entry: Entry): void {
    try {
      const watcher = watch(entry.transcriptPath!, () => this.poll(terminal));
      entry.stopFileWatch = () => watcher.close();
    } catch {
      // watch 失败还有轮询兜底
    }
  }

  private poll(terminal: string): void {
    const entry = this.entries.get(terminal);
    if (!entry?.reader) return;
    try {
      const delta = entry.reader.poll();
      if (delta.reset) this.emit(terminal, { kind: "reset", terminal });
      for (const m of delta.appended) this.emit(terminal, { kind: "append", terminal, message: m });
      for (const m of delta.updated) this.emit(terminal, { kind: "update", terminal, message: m });
    } catch (err) {
      this.opts.log?.(`hub: ${terminal} poll 失败 ${String(err)}`);
    }
  }

  private emit(terminal: string, ev: HubEvent): void {
    const entry = this.entries.get(terminal);
    if (!entry) return;
    for (const listener of entry.listeners) listener(ev);
  }

  private teardown(terminal: string): void {
    const entry = this.entries.get(terminal);
    if (!entry) return;
    entry.stopSessionWatch?.();
    entry.stopFileWatch?.();
    if (entry.pollTimer) clearInterval(entry.pollTimer);
    this.entries.delete(terminal);
  }
}
