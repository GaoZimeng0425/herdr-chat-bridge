import { loadConfig, configPath } from "./config";

// 骨架入口：目前只加载配置并打印。
// 按 docs/技术方案.md 第 10 节顺序补齐：
//   1. hcClient       — 两个 hc connect 子进程（事件订阅 / 普通请求）、握手、终端表
//   2. sessionResolver + transcriptReader — terminal → jsonl → 归一化消息
//   3. wsServer       — 鉴权 + docs/protocol.md v1 协议
//   4. launchd 常驻
const config = loadConfig();

console.log(`herdr-chat-bridge 0.1.0`);
console.log(`  config:  ${configPath()}`);
console.log(`  listen:  ${config.listen}`);
console.log(`  hc:      ${config.hcCommand.join(" ")}`);
console.log(`  history: ${config.historyLimit}`);
console.log(`(骨架：hcClient / transcriptReader / wsServer 待实现)`);
