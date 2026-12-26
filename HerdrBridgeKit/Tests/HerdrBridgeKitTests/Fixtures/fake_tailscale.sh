#!/bin/zsh
# 测试专用 fake tailscale whois（照搬 bridge/test/ws/fakeTailscale.ts 先例）：
# 输出实测的人读格式；argv 带 --deny 时以非零退出（模拟未知对端）。
# 真的那个没有终端环境时要 TAILSCALE_BE_CLI=1 才当命令行跑，测试里不管有没有终端都要求带上。
if [[ "$TAILSCALE_BE_CLI" != "1" ]]; then
  print -u2 "The Tailscale GUI failed to start"
  exit 1
fi
for a in "$@"; do
  if [[ "$a" == "--deny" ]]; then
    print -u2 "no matching peer"
    exit 1
  fi
done
print -r -- "Machine:
  Name:          macbook-pro.tail31b91.ts.net
  ID:            njpXpjNee711CNTRL
  Addresses:     [100.119.43.15/32]
User:
  Name:     gaozimeng0425@gmail.com
  ID:       1466102829001608"
