import { closeSync, fstatSync, openSync, readSync } from "node:fs";
import { normalizeRecords } from "./normalize";
import type { ChatMessage } from "./types";

export type TranscriptDelta = {
  appended: ChatMessage[];
  updated: ChatMessage[];
  /** 文件被截断/重写：调用方应先推 chat.reset 再用 appended 重建 */
  reset: boolean;
};

/**
 * 一个 Claude 会话 jsonl 的增量读取器（技术方案 §4.3）。
 * 记字节偏移，只读新增；半行缓存等写完；文件变小视为重写从头读。
 * 归一化始终对全量行重跑（normalizeRecords 是唯一合并逻辑），
 * 再按消息 id 与上次快照 diff 出 appended / updated。
 */
export class TranscriptReader {
  private lines: string[] = [];
  private partial = "";
  private offset = 0;
  private snapshot = new Map<string, string>(); // message id → 序列化形态
  private messages: ChatMessage[] = [];

  constructor(
    readonly filePath: string,
    readonly terminal: string,
  ) {}

  /** 首次打开：全量读，返回归一化消息。 */
  readAll(): ChatMessage[] {
    this.rewind();
    this.consume(true);
    return this.messages;
  }

  /** 增量：读取新增字节，返回新增/变化的消息。 */
  poll(): TranscriptDelta {
    let size: number;
    try {
      size = this.statSize();
    } catch {
      return { appended: [], updated: [], reset: false }; // 文件暂不可读（被删/权限）：下次再说
    }
    if (size < this.offset) {
      // 截断 = 会话重写：从头读，让调用方推 chat.reset
      this.rewind();
      this.consume(true);
      return { appended: this.messages, updated: [], reset: true };
    }
    this.consume(false);
    return this.diff();
  }

  // —— 内部 ——

  private rewind() {
    this.lines = [];
    this.partial = "";
    this.offset = 0;
    this.snapshot = new Map();
    this.messages = [];
  }

  private statSize(): number {
    const fd = openSync(this.filePath, "r");
    try {
      return fstatSync(fd).size;
    } finally {
      closeSync(fd);
    }
  }

  /** 从 offset 读到 EOF，补进行缓冲；normalize 重跑并 diff。 */
  private consume(full: boolean) {
    const fd = openSync(this.filePath, "r");
    try {
      const size = fstatSync(fd).size;
      if (size > this.offset) {
        const buf = Buffer.alloc(size - this.offset);
        readSync(fd, buf, 0, buf.length, this.offset);
        this.offset += buf.length;
        const text = buf.toString("utf8");
        const whole = this.partial + text;
        const nl = whole.lastIndexOf("\n");
        if (nl === -1) {
          this.partial = whole;
        } else {
          for (const line of whole.slice(0, nl).split("\n")) {
            if (line.trim() !== "") this.lines.push(line);
          }
          this.partial = whole.slice(nl + 1);
        }
      }
    } finally {
      closeSync(fd);
    }
    this.messages = normalizeRecords(this.lines, this.terminal);
    if (full) this.snapshot = new Map(this.messages.map((m) => [m.id, JSON.stringify(m)]));
  }

  private diff(): TranscriptDelta {
    const appended: ChatMessage[] = [];
    const updated: ChatMessage[] = [];
    for (const m of this.messages) {
      const ser = JSON.stringify(m);
      const prev = this.snapshot.get(m.id);
      if (prev === undefined) appended.push(m);
      else if (prev !== ser) updated.push(m);
      this.snapshot.set(m.id, ser);
    }
    return { appended, updated, reset: false };
  }
}
