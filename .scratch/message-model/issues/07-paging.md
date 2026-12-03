# 07: 翻历史

**What to build:** 新路下往上翻历史：滑到顶自动加载更早的 50 条，和打开时看到的是同一份内容的延续，翻页处不重复、不错位。

来源：`.scratch/message-model/spec.md`（决定依据见 `findings.md` 第六节）。

**Blocked by:** 06

**Touches:** 协议（给定最上面那条的编号，取它之前 50 条）；投影层翻页函数（取自内存中的整份投影）；手机加载更早（沿用滑到顶自动加载、视口保持的交互）

**Status:** done（2026-12-03 合并 main 并部署；用户 Pad 真机验收通过（2026-12-03））

- [x] 翻页是纯函数：输入当前最上面那条的编号，输出它之前的 50 条；不再倒着读会话文件
- [x] 翻页处无重复、无错位（测试：把整串按 50 条切开再拼回，与整串相同）
- [x] 会话换号（/clear、/resume）后旧编号的处理：重发整串
- [x] 手机沿用 history-keep-view 带来的交互（滑到顶自动加载、视口不跳、加载提示）
- [x] 全量测试全绿

## 实施记录（2026-12-03）

- 提交：`0fa65dc` feat（proto `HistoryProjected` + bridge `projectedPage` 纯函数 + Android 前插）、`923c2c9` 评审返修。
- 偏离 / 补充的决定：OpenProjected 默认条数 300 → **50**（打开给最后 50 条，更早的滑到顶翻；不改的话 300 条打开后几乎碰不到翻页）。页长只由服务端定（手机发 0）。
- 编号对不上与「这个终端上暂时没有开着的新路流」同回 `cursor_expired`，手机都重开整串（提示文案沿用旧路「会话已切换，已回到最新」，流不在的情况极少见，先不分）。
- 留给 09：手机 `findPrependRecovery`（跨页合并兜底）、旧 `History` RPC 与倒读翻页器——旧路还在用，切换删旧时一起删（09 票面已列）。
- 测试：`ProjectedPagingTests`（50 条切开拼回 = 整串、任意页长、打开后 Mods 回填已在翻出的页里、不读文件、换号/未知编号/无流 → cursor_expired、未知终端 NOT_FOUND）、`ChatStoreProjectedPagingTest`（含空页不重复翻）。swift test 436 项、Android testDebugUnitTest 全绿（merge main 之后）。协调者早先看到的 `HcChatSourceTests.fileGrowthAfterOpenIsNotPushed` 失败是机器高负载下 2 秒超时的偶发（旧 Open 路径，07 未动），负载 ~50 时重跑通过。
- 真机验收（07 + 06 一起）：待用户。
