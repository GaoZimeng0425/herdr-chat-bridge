# 02 会话页「跳到底部」浮动钮

Status: ready-for-human · 代码在 `feature/moshi-parity`

## 做什么

对标 Moshi 的 jump-to-bottom control。会话页列表不贴着末尾时，消息区右下浮出一颗玻璃浮动钮（↓ 到底线图形）；点一下瞬移回末项尾部并恢复跟底。贴底时不出。

## Touches

- `ui/chat/TailFollow.kt`：`TailFollower.returnToTail()`
- `ui/Common.kt`：新标准件 `FloatingGlassButton`（触达分层同 Fab）
- `ui/IconVectors.kt` / `ui/HerdrIcons.kt`：`Rounded.VerticalAlignBottom` 照 `gen.py` 从 1.7.8 源码包转写
- `ui/ChatScreen.kt`：`!follower.atLatest` 时浮出
- `ui/theme/Theme.kt` + `DESIGN.md`：`floating-glyph` / `floating-glyph-icon` / `jump-bottom-*` token，`floating-glyph` / `jump-to-bottom` 条目

## 验收

- 往上翻超过一屏，右下出现钮；点一下回到最底，新内容继续贴底。
- 停在底部时钮不出现；点左缘指示条跳走后再点钮同样回底。
- 样式改动不加测试；行为靠真机眼验。
