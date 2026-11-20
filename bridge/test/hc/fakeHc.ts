/**
 * 测试专用 fake hc connect 子进程：stdin 收 NDJSON 请求，stdout 吐 NDJSON。
 * 行为由环境变量编排：
 *   FAKE_SNAPSHOT          events.subscribe 的返回（JSON 字符串，缺省空快照 seq=100）
 *   FAKE_FRAMES            订阅后要流式吐出的通知帧文件（NDJSON，每行一帧）
 *   FAKE_FRAME_GAP_MS      帧间隔（默认 30ms）
 *   FAKE_DIE_AFTER_SUBSCRIBE=1  写完快照立刻退出（模拟子进程死亡）
 *   FAKE_LOG               连接事件日志文件（追加 connect/hello/subscribe 行）
 */
import { appendFileSync, readFileSync } from "node:fs";

const log = (line: string) => {
  if (process.env.FAKE_LOG) appendFileSync(process.env.FAKE_LOG, `${Date.now()} ${line}\n`);
};
const write = (obj: unknown) => process.stdout.write(`${JSON.stringify(obj)}\n`);

log("connect");

const snapshot = (() => {
  try {
    return JSON.parse(process.env.FAKE_SNAPSHOT ?? '{"seq":100,"terminals":[]}');
  } catch {
    return { seq: 100, terminals: [] };
  }
})();

const helloResult = {
  core: { id: "fake-core", name: "fake-mac" },
  features: ["events", "status"],
  framed: false,
  generation: 1,
  methods: ["hello", "terminal.list", "events.subscribe"],
  version: "0.1.21-fake",
};

let buffer = "";
let subscribed = false;

async function streamFrames() {
  const gap = Number(process.env.FAKE_FRAME_GAP_MS ?? 30);
  if (process.env.FAKE_FRAMES) {
    for (const line of readFileSync(process.env.FAKE_FRAMES, "utf8").split("\n")) {
      if (!line.trim()) continue;
      await Bun.sleep(gap);
      process.stdout.write(`${line}\n`);
    }
  }
}

function handleLine(line: string) {
  let msg: { id?: number; method?: string; params?: unknown };
  try {
    msg = JSON.parse(line);
  } catch {
    return; // 坏行丢弃，模拟真实流的容错要求
  }
  if (msg.method === "hello") {
    log("hello");
    write({ id: msg.id, jsonrpc: "2.0", result: helloResult });
  } else if (msg.method === "events.subscribe") {
    if (subscribed) return; // plain 模式：一条连接只服务一次订阅
    subscribed = true;
    log("subscribe");
    write({ id: msg.id, jsonrpc: "2.0", result: snapshot });
    if (process.env.FAKE_DIE_AFTER_SUBSCRIBE === "1") {
      process.exit(0);
    }
    void streamFrames();
  } else if (msg.method === "terminal.list") {
    write({ id: msg.id, jsonrpc: "2.0", result: { terminals: snapshot.terminals } });
  } else if (msg.method === "hang") {
    // 故意不回：测「进程退出时挂起请求」用
  } else if (msg.id !== undefined) {
    write({ id: msg.id, jsonrpc: "2.0", error: { code: -32601, message: "method not found" } });
  }
}

process.stdin.setEncoding("utf8");
process.stdin.on("data", (chunk: string) => {
  buffer += chunk;
  let nl: number;
  while ((nl = buffer.indexOf("\n")) !== -1) {
    const line = buffer.slice(0, nl).replace(/\r$/, "");
    buffer = buffer.slice(nl + 1);
    if (line) handleLine(line);
  }
});
