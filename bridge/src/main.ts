import { loadConfig, configPath } from "./config";
import { HcClient } from "./hc/hcClient";
import { resolveSession } from "./session/resolver";
import { TranscriptReader } from "./transcript/reader";
import type { ChatMessage } from "./transcript/types";
import { ChatHub } from "./ws/chatHub";
import { WsServer } from "./ws/server";
import { checkListenHost, makeWhoisVerifier } from "./ws/whois";
import { ensureToken, defaultTokenPath as tokenPath } from "./token";

// 按 docs/技术方案.md 第 10 节顺序补齐：
//   1. hcClient       — 两个 hc connect 子进程（事件订阅 / 普通请求）、握手、终端表   ✅
//   2. sessionResolver + transcriptReader — terminal → jsonl → 归一化消息            ✅
//   3. wsServer       — 鉴权 + docs/protocol.md v1 协议                              ← 本步
//   4. launchd 常驻

const config = loadConfig();

// 开发用子命令：bun run src/main.ts --chat <terminal>
// 完成标准（技术方案步骤 2）：给定终端 id，打印与 Claude 界面一致的对话。
if (process.argv[2] === "--chat") {
  const address = process.argv[3];
  if (!address) {
    console.error("用法: bun run src/main.ts --chat <terminal>");
    process.exit(2);
  }
  const client = new HcClient({ command: config.hcCommand, log: () => {} });
  process.on("SIGINT", () => void client.stop().then(() => process.exit(0)));
  await client.start();
  await dumpChat(client, address);
  await client.stop();
  process.exit(0);
}

// --status-json：菜单栏 app 用。stdout 只写机器可读状态行，人读渲染转 stderr。
const statusJson = process.argv.includes("--status-json");
const say = statusJson ? console.error : console.log;

say(`herdr-chat-bridge 0.1.0`);
say(`  config:  ${configPath()}`);
say(`  listen:  ${config.listen}`);
say(`  hc:      ${config.hcCommand.join(" ")}`);
say(`  history: ${config.historyLimit}`);
say();

const client = new HcClient({
  command: config.hcCommand,
  log: (msg) => console.error(`[hc] ${msg}`),
});

// 完成标准（技术方案第 10 节步骤 1）：命令行打印 agent 列表，状态实时变化。
// agent = 上报过状态（status != null）的终端（第 3 节）；其余当普通终端计数。
function render(reason: string) {
  const all = client.terminals();
  const agents = all.filter((t) => t.status !== null);
  const at = new Date().toLocaleTimeString("zh-CN", { hour12: false });
  say(`── ${at}  ${reason} · 终端 ${all.length} 个，agent ${agents.length} 个`);
  for (const t of agents) {
    const state = t.status?.state ?? "?";
    say(
      `  ${t.address}  [${state.padEnd(7)}] turn ${String(t.turn).padStart(2)}  ${t.title || t.cwd || ""}  (${t.labels.where ?? "—"})`,
    );
  }
  if (agents.length === 0) say("  （暂无上报状态的 agent）");
}

// 状态行（--status-json）：stdout 一行一 JSON，壳读它渲染菜单栏。
let hcUp: "up" | "down" = "down";
function emitStatus() {
  if (!statusJson) return;
  const all = client.terminals();
  process.stdout.write(
    JSON.stringify({
      ev: "status",
      hc: hcUp,
      agents: all.filter((t) => t.status !== null).length,
      terminals: all.length,
      listen: config.listen,
      bridgeVersion: "0.1.0",
      hcVersion: client.hcVersion(),
    }) + "\n",
  );
}

client.onHcState((state) => {
  hcUp = state;
  emitStatus();
});
client.onChange((addrs, kind) => {
  render(`${kind}: ${addrs.join(",")}`);
  emitStatus();
});

// —— 守护模式：hcClient + ChatHub + WsServer（技术方案 §5/§7） ——

const [listenHost, listenPort] = (() => {
  const [host, port] = config.listen.split(":");
  return [host, Number(port)];
})();

if (!(await checkListenHost(listenHost))) {
  console.error(`listen 地址 ${listenHost} 不是本机 tailscale IP（tailscale ip -4），拒绝启动。`);
  console.error("开发调试可在 ~/.config/herdr-chat-bridge/config.json 里把 listen 改成 127.0.0.1:7790。");
  process.exit(1);
}

const token = ensureToken();
const hub = new ChatHub({ log: (msg) => console.error(`[hub] ${msg}`) });
const server = new WsServer({
  port: listenPort,
  host: listenHost,
  token,
  hc: client,
  hub,
  bridgeVersion: "0.1.0",
  historyLimit: config.historyLimit,
  verifyPeer: makeWhoisVerifier({ expectedUser: config.tailnetUser }),
  log: (msg) => console.error(`[ws] ${msg}`),
});

process.on("SIGINT", () => {
  console.log("\n退出…");
  void (async () => {
    await server.stop();
    await hub.stop();
    await client.stop();
    process.exit(0);
  })();
});

await client.start();
await server.start();
render("初始快照");
emitStatus();
say(`  ws:      ws://${listenHost}:${listenPort}/v1（token: ${tokenPath()}）`);

// —— --chat 子命令的实现 ——

async function dumpChat(client: HcClient, address: string): Promise<void> {
  const terminal = client.get(address);
  if (!terminal) {
    console.error(`没有这个终端: ${address}（现有: ${client.terminals().map((t) => t.address).join(", ")}）`);
    process.exit(2);
  }
  console.log(`终端 ${address} · ${terminal.title || terminal.cwd} · state=${terminal.state}`);
  const pid = terminal.foreground?.pid;
  if (!pid) {
    console.log("（没有前台进程信息，无法定位会话文件）");
    return;
  }
  const session = resolveSession(pid);
  if (!session) {
    console.log(`（pid ${pid} 没有会话文件：终端里不是 Claude，或还没启动完）`);
    return;
  }
  console.log(`session ${session.sessionId}${session.transcriptPath ? "" : "（jsonl 未落盘）"}`);
  if (!session.transcriptPath) return;
  const messages = new TranscriptReader(session.transcriptPath, address).readAll();
  console.log(`共 ${messages.length} 条消息\n`);
  for (const message of messages) printMessage(message);
}

function printMessage(message: ChatMessage): void {
  const time = message.ts.slice(11, 19);
  const who = message.role === "user" ? "🧑" : "🤖";
  for (const part of message.parts) {
    if (part.kind === "text") {
      console.log(`${who} ${time}  ${part.text.replace(/\n/g, "\n      ")}`);
    } else {
      const mark = part.result ? (part.result.ok ? "✓" : "✗") : "…";
      console.log(`   ${time}  ⚙ ${part.name}: ${part.summary} [${mark}]`);
    }
  }
}
