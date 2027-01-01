# 04 会话卡上下文环（换掉底部横条）

Status: ready-for-human · 代码在 `feature/moshi-parity`

## 做什么

对标 Moshi 卡片左侧的 context ring。会话卡左侧 36dp 的空间头像换成上下文环：轨道 + 按已用比例画的弧（绿/黄/红分档同原横条）+ 环心已用百分比。底部贴边 3dp 横条撤掉。空间身份色挪到第二行行首一枚 8dp 小点。

## 替用户定的两处（可改）

- **环写「已用」不是「剩余」**：Moshi 默认写剩余，这里跟全 app 口径（会话页头部、用量页都是已用），免得同一条会话头部 73、卡片 27。想改成剩余：`ContextRing` 里 `1f - ratio`、数字 `100 - percent`、读屏文案三处。
- **头像从卡片上撤掉**：身份色保留在 Spaces 页、顶部横幅、新建面板的头像上，卡片上只剩行首小点。嫌丢得多可以把 `ContextRing` 缩到右侧栏、头像放回来——说一声就改。

## Touches

- `ui/SessionCard.kt`：`ContextRing`、第二行身份点、删 `ContextUsageBar`
- `ui/theme/Theme.kt` + `DESIGN.md`：`context-ring` / `context-ring-stroke` / `identity-dot` / `ring-number` token；`context-bar-height` 删；总规矩 5 / 6、`session-card` 条目、`UsageBar` 三处共用

## 验收

- 卡片左侧是环，数字 = 已用百分比，弧色随分档；没有上下文读数的卡片只有空轨道。
- 卡片底部没有横条；第二行行首有空间身份色小点，同名空间同色。
- 截图基线里所有带会话卡的张（Inbox / Spaces / 空态 / pad 六种 / 搜索）重录。
