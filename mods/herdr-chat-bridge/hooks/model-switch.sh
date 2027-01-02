#!/bin/sh
# herdr-chat-bridge：Claude Code 的 PreModelSwitch / PostModelSwitch 命令钩子（model-effort-picker 03）。
# 把钩子的标准输入原样 POST 给 Mac 上的 bridge，回话原样打出来：手机发起的那次切换回 allow（不弹「Switch model?」），
# 其余为空。问不到、超时、不在 hc 终端里都不表态（什么也不打、退出码 0），Claude 照常弹框——PreModelSwitch 钩子
# 自己超时会挡住切换，所以 curl 的限时（2 秒）要比 hooks.json 里给的（10 秒）短得多。
# 生命周期：随 Mods 长期装着，每次切换跑一回、跑完即止；卸载 Mods 时一起收走。
# 不走 Mods 事件：内置安全插件越过 user 层 Mods 的 classic 事件（2.1.358 实测）。
[ -n "${HC_TERMINAL_ID:-}" ] || exit 0

for dir in "${CLAUDE_PLUGIN_ROOT:-}" "$HOME/.config/herdr-chat-bridge/mods/plugins/herdr-chat-bridge"; do
  config="$dir/endpoint.json"
  [ -f "$config" ] && break
done
[ -f "$config" ] || exit 0

url=$(plutil -extract url raw -o - "$config" 2>/dev/null) || exit 0
token=$(plutil -extract token raw -o - "$config" 2>/dev/null) || exit 0

input=$(cat)
# 口令走 curl 的配置输入，不进命令行参数
reply=$(printf 'header = "X-Herdr-Mods-Token: %s"\n' "$token" |
  curl -K - -sf --noproxy '*' --connect-timeout 1 --max-time 2 \
    -H 'content-type: application/json' -H "X-Herdr-Terminal: $HC_TERMINAL_ID" \
    --data-binary "$input" "${url%/report}/model-switch") || exit 0
printf '%s' "$reply"
exit 0
