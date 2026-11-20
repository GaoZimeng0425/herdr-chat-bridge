import { describe, expect, test } from "bun:test";
import { LineReader } from "../../src/hc/lineReader";

describe("LineReader", () => {
  test("整行一次喂入，立即产出", () => {
    const reader = new LineReader();
    expect(reader.feed('{"a":1}\n')).toEqual(['{"a":1}']);
  });

  test("半行缓存到补齐换行为止", () => {
    const reader = new LineReader();
    expect(reader.feed('{"a"')).toEqual([]);
    expect(reader.feed(':1}')).toEqual([]);
    expect(reader.feed("\n")).toEqual(['{"a":1}']);
  });

  test("一个 chunk 带多行，末尾半行留缓存", () => {
    const reader = new LineReader();
    expect(reader.feed('l1\nl2\nl3')).toEqual(["l1", "l2"]);
    expect(reader.feed("tail\n")).toEqual(["l3tail"]);
  });

  test("忽略 \\r\\n 的回车", () => {
    const reader = new LineReader();
    expect(reader.feed("a\r\n")).toEqual(["a"]);
  });

  test("空行跳过", () => {
    const reader = new LineReader();
    expect(reader.feed("\n\nx\n")).toEqual(["x"]);
  });
});
