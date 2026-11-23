# 13: 会话 pid 文件尾部有残留时仍能解析出 sessionId

**What to build:** Claude Code 偶发把 `~/.claude/sessions/<pid>.json` 写成「合法 JSON + 残留尾巴」（实测尾部多一个 `}`，疑似原地覆写新内容比旧内容短）。`resolveSession` 用严格 `JSONSerialization` 解析失败 → 视为无会话：手机上该终端显示「空会话」、列表 `withTranscript=false`，而 jsonl 实际存在（2026-11-23 实测 t1b4，jsonl 3.7MB；本机同时有 2 个这样的 pid 文件）。

**Blocked by:** None（与 04 同碰 `SessionResolver.swift`，注意合并顺序）

**Status:** ready-for-agent

- [ ] `resolveSession` 容忍尾部残留：取首个完整顶层 JSON 对象（或最短可解析前缀）读 sessionId；真坏文件仍按无会话处理，不抛错
- [ ] seam 测试：pid 文件写成 `{…}}` 时 Open 返回真实快照，History 正常
- [ ] `swift test` 全绿
