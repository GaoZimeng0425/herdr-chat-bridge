# 13: 会话 pid 文件尾部有残留时仍能解析出 sessionId

**What to build:** Claude Code 偶发把 `~/.claude/sessions/<pid>.json` 写成「合法 JSON + 残留尾巴」（实测尾部多一个 `}`，疑似原地覆写新内容比旧内容短）。`resolveSession` 用严格 `JSONSerialization` 解析失败 → 视为无会话：手机上该终端显示「空会话」、列表 `withTranscript=false`，而 jsonl 实际存在（2026-11-23 实测 t1b4，jsonl 3.7MB；本机同时有 2 个这样的 pid 文件）。

**Blocked by:** None（与 04 同碰 `SessionResolver.swift`，注意合并顺序）

**Status:** done

- [x] `resolveSession` 容忍尾部残留：取首个完整顶层 JSON 对象（或最短可解析前缀）读 sessionId；真坏文件仍按无会话处理，不抛错
- [x] seam 测试：pid 文件写成 `{…}}` 时 Open 返回真实快照，History 正常
- [x] `swift test` 全绿

## 实施记录（2026-11-23）

- `SessionResolver.swift` 新增 private `firstTopLevelObject`：按字节扫描、感知字符串与转义，截出首个完整顶层对象再严格解析；无闭合（半写/真坏）原样交给 JSONSerialization 判坏 → nil。
- 测试：`HcChatSourceTests.pidFileWithTrailingResidueStillOpensRealSession`（seam：Open 真快照 + History，先红「会话未落盘」后绿）；`SessionResolverTests.trailingResidueAfterObjectStillYieldsSessionId`（标题含 `}` 与转义引号，变异「不感知字符串」时变红）。
- rebase 最新 main 后 `swift test` 179 全绿。部署需 `zsh mac/build.sh`（未做，留用户/协调者按需）。
