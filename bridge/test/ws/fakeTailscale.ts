/**
 * 测试专用 fake `tailscale whois`：输出实测的人读格式。
 * argv 带 --deny 时以非零退出（模拟未知对端）。
 */
if (process.argv.includes("--deny")) {
  console.error("no matching peer");
  process.exit(1);
}
process.stdout.write(`Machine:
  Name:          macbook-pro.tail31b91.ts.net
  ID:            njpXpjNee711CNTRL
  Addresses:     [100.119.43.15/32]
User:
  Name:     gaozimeng0425@gmail.com
  ID:       1466102829001608
`);
