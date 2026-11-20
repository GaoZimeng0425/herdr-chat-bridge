import { loadConfig, configPath } from "./config";
import { HcClient } from "./hc/hcClient";

// 按 docs/技术方案.md 第 10 节顺序补齐：
//   1. hcClient       — 两个 hc connect 子进程（事件订阅 / 普通请求）、握手、终端表   ← 本步
//   2. sessionResolver + transcriptReader — terminal → jsonl → 归一化消息
//   3. wsServer       — 鉴权 + docs/protocol.md v1 协议
//   4. launchd 常驻

const config = loadConfig();

console.log(`herdr-chat-bridge 0.1.0`);
console.log(`  config:  ${configPath()}`);
console.log(`  listen:  ${config.listen}（wsServer 未实现，暂不监听）`);
console.log(`  hc:      ${config.hcCommand.join(" ")}`);
console.log(`  history: ${config.historyLimit}`);
console.log();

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
  console.log(`── ${at}  ${reason} · 终端 ${all.length} 个，agent ${agents.length} 个`);
  for (const t of agents) {
    const state = t.status?.state ?? "?";
    console.log(
      `  ${t.address}  [${state.padEnd(7)}] turn ${String(t.turn).padStart(2)}  ${t.title || t.cwd || ""}  (${t.labels.where ?? "—"})`,
    );
  }
  if (agents.length === 0) console.log("  （暂无上报状态的 agent）");
}

client.onChange((addrs, kind) => render(`${kind}: ${addrs.join(",")}`));

process.on("SIGINT", () => {
  console.log("\n退出…");
  void client.stop().then(() => process.exit(0));
});

await client.start();
render("初始快照");
