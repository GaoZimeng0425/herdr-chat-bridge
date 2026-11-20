/**
 * NDJSON 分帧：hc connect 的 stdout 一行一条 JSON。
 * chunk 边界与行边界不对齐，半行缓存到出现换行再交出。
 */
export class LineReader {
  private buffer = "";

  /** 喂入一个 chunk，返回其中完整（以换行结尾）的行；空行丢弃。 */
  feed(chunk: string): string[] {
    this.buffer += chunk;
    const lines: string[] = [];
    let nl: number;
    while ((nl = this.buffer.indexOf("\n")) !== -1) {
      const line = this.buffer
        .slice(0, nl)
        .replace(/\r$/, "");
      this.buffer = this.buffer.slice(nl + 1);
      if (line !== "") lines.push(line);
    }
    return lines;
  }
}
