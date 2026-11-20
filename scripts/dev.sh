#!/bin/sh
# 本地起 bridge（前台跑，日志直接看终端）。launchd 常驻见 docs/技术方案.md 第 7 节。
exec bun run "$(dirname "$0")/../bridge/src/main.ts" "$@"
