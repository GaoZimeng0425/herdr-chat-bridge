# 03: Android 新建入口——浮动「+」与新建面板

**What to build:** Inbox、Spaces、空间内页的右下角多一个浮动「+」（Pad 双栏在左栏）。点开是底部弹出的面板：
先选「放进哪」——现有空间之一，或末项「新空间…」；选新空间时多出目录（从现有空间的目录去重后点选，或手输）和可选的空间名；
下面是可选的「第一句」；点「创建」。在空间内页点「+」时默认就选中这个空间。
提交中按钮禁用并显示加载态；失败提示原因、面板和已填内容都留着；成功关面板、直接打开这条会话（Pad 双栏开在右栏）。
Mac 上的 Herdr 没开时提示「没能新建」和原因，已有会话照常。

来源：`.scratch/new-space-and-session/spec.md`（Android 界面、安全与日志）。

**Blocked by:** 02（空间按身份寻址——面板里选的空间要带着 id 发给 bridge）。

**Touches:** Android 列表页外壳（Inbox / Spaces / 空间内页 / Pad 左栏）；新建面板；三个新标准件（浮动操作按钮、新建面板、
通用文本输入框——配对页跟着换用）；ViewModel 的提交逻辑与客户端封装；跳转会话的既有入口；DESIGN.md；GLOSSARY「新建会话」；HANDOFF。

**Status:** done-机器侧（2026-12-06，快进合并 main `c9ec23f`，bridge 已部署、APK 12:04 已从 main 出但设备没连没装；端到端与真机眼验留用户）

- [x] DESIGN.md 先补表再造：三个新标准件入表，token 改动与主题定义同一个提交；按压 / 涟漪裁进圆角（总规矩 7）；
      主按钮浅底黑字、不用 tint（总规矩 4）
- [x] 入口：Inbox / Spaces / 空间内页右下角浮动「+」，不挡最后一条内容（列表底部留隙够）；Pad 双栏在左栏；搜索页、设置页没有
- [x] 面板：放进哪（现有空间单选 + 「新空间…」）；空间内页点开时默认选中该空间；选新空间 → 目录必填才能创建、名字可选；
      第一句可选；空间列表很长时面板内可滚
- [x] 提交中按钮禁用 + 加载态，重复点不产生第二个请求；失败 Toast 带原因、面板与内容保留；成功关面板并打开这条会话，
      双栏下遵守「恰开一次」的重入纪律
- [x] Herdr 没开（bridge 回 `FAILED_PRECONDITION`）→ 提示里说清是 Mac 上的 Herdr 没能响应
- [x] 配对页的手输框换用通用文本输入框，外观与行为不变
- [x] 测试：面板的界面行为测试（创建走注入的回调——开面板、选现有空间、选新空间后目录必填、第一句可空、提交中不能再点）；
      提交逻辑抽成可注入客户端的小类（成功交回终端地址、Herdr 没开的固定提示、别的失败带原因）；
      **不加样式 / 文案测试**；新界面的预览写 private（不进截图用例）；列表页多出浮动按钮导致的既有基线变化逐张看过后重录
- [x] Android 全量单测绿 + spotlessCheck + 截图 verify
- [ ] 端到端（真机，用户登录 Claude 之后）：手机新建到现有空间 → 直接进会话、第一句随启动发出、回复逐段出现、Inbox 与空间里出现新卡、
      Mac 侧栏多一项但画面没切走；新建空间（选目录 + 手输 `~/…`）→ Spaces 页多一行；Herdr 没开时手机提示；
      Pad 双栏：左栏「+」、会话开在右栏
- [x] 文档：GLOSSARY「新建会话」词条已在 main 落（spec 阶段）；ADR「空间的创建经 Herdr 窗口程序」；
      HANDOFF 落账（现状、下一步、待用户、坑）
- [x] 三张票都合回 main 后：main 上部署 bridge、从 main 出 APK；装包前查前台（闸门）、装前比对 main 有没有被推进

## Out of scope

关闭 / 删除；重命名；选 agent；远程机器；worktree；自动拉起 Herdr。

## Comments

### 实施记录（2026-12-06）

合并后 main 上的提交：`49bef6b`（入口与面板）→ `0c3e548`（提示不带机器前缀、删旧的按名字汇总）→ `c9ec23f`（评审返修）。

- **入口** `CreateSessionEntry`（浮动「+」连同它呼出的面板，三处列表页是同一种装配）：手机的 Inbox / Spaces（设置页不放）、
  Pad 左栏的列表页（设置开在右栏时左栏照放；**搜索占左栏时不放**）、单栏的空间内页（默认就建在这个空间里）。Pad 上建成的
  会话开在右栏（经 deep-link 的同一个跳转入口，「恰开一次」）。
- **面板** `CreateSessionSheet` / `CreateSessionContent`（M3 ModalBottomSheet）：放进哪（现有空间单选 + 末行「新空间…」）→
  选新空间时出目录（候选 = 现有空间的目录去重点选，点一个填进完整路径；也可手输，`~` 开头的由 bridge 展开）与可选的名字
  → 可选的第一句 → 创建。空间多时面板内可滚。
- **提交**：`SessionCreation`（可注入的小类）→ `GrpcBridgeClient.createSession`（15 秒时限）→ 成功关面板、把新终端交给
  `RootNav`（走 deep-link 的 `jumpToTerminal`：单栏推会话页，双栏在右栏打开）；失败 Toast 带原因，面板与填的内容都留着；
  提交中创建键不可点、面板不让关。
- **标准件**：`Common.Fab`、`GhostField`（配对页的手输框换用它，外观与行为不变）、`SectionHeader(indent)`；token
  （`S.fab` / `fabGlyph` / `fabEnd` / `fabBottom` / `listClearanceWithFab` 等）与 `Theme.kt` 同提交；`DESIGN.md` 入表。
- **提示文案**：bridge 拒了填的内容（比如手输了个相对路径 `code/我的项目`——面板不拦格式，由 bridge 拦）时，toast 不带
  `bad_request: ` 机器前缀；旧 bridge 回 `UNIMPLEMENTED` →「Mac 上的 bridge 还是旧版，不支持新建会话」；连不上 →「连不上 Mac，
  稍后再试」。

### 两轴评审改掉的（2026-12-06）

- **Pad 左栏开着搜索时「+」还盖在搜索结果上**（规格轴 P1）：原先无条件挂；搜索列表没给它留位，按钮还会挡住末行——评审员
  是在我重录的截图基线里看出来的。改成搜索显示时不挂，补 `CreateEntryPlacementTest`（列表页有、搜索页没有）；搜索页的两张
  基线恢复成 main 上的版本（逐像素相同）。评审员同时认可：Pad 右栏开着设置时左栏保留「+」（「设置页不放」指设置页本身，
  与「Pad 双栏在左栏」一致）；面板开着时页面切不走，所以不放按钮的页面上面板必然是关着的。
- 三处一模一样的装配块（规范轴 P2）→ 收成 `CreateSessionEntry`。

### 有意的决定

- 提交中面板不让关：请求最长 15 秒，中途关掉会让建成的会话「凭空出现」而用户不知道。规格只写了按钮禁用，这是偏严的解读，
  真机手感不顺再放宽（规格轴 P3）。
- 第一句上限 20000 字：发消息那条路本身没有上限，没有现成的值可对齐（spec 原句「对齐发消息的上限」与事实不符，已改）。
- 不加样式 / 文案测试；新界面的预览写 private。

### 验证

- `CreateSessionSheetBehaviorTest` 9 条（对着面板正文测——面板容器里的点击在 Robolectric 不生效，照会话信息抽屉的先例；
  容器只测开合）、`SessionCreationTest` 10 条、`CreateEntryPlacementTest` 2 条。
- 反向对照：把「搜索时不挂按钮」临时改回无条件挂 → 新用例红，`PadShellSearch840` / `PadShellSearchEmpty840` 截图比对红
  （= 评审员看到的现象在本地复现）；改回后 4 条全绿。
- 截图基线：14 张因列表底部给按钮留位而重录（逐张与旧图差分，圆钮外只剩 0–4 个抗锯齿像素）；
  `PhoneTabsSettings600` 没变（设置页没有按钮）；搜索页两张与改动前相同。
- Android 全量 597 条零失败（含截图 verify 与 spotlessCheck）。
- 对已部署 bridge 的网络入口核验见票 01。

### 合并与部署（2026-12-06）

- 快进合并到 main（`c9ec23f`）；12:03:58 从 main 部署 bridge；APK 12:04:31 从 main 出
  （`android/app/build/outputs/apk/debug/app-debug.apk`，出包期间 main 没被推进）。**出包时没有设备连着，APK 没装**——手机和
  Pad 上都还是旧包，新建入口要新包才有。部署租约归 main。

### 待用户

- 装新 APK。旧包配新 bridge 能用（现有空间名字各不相同），只是没有「+」。
- 眼验：手机 Inbox / Spaces 右下角的「+」、设置页没有；点开面板选「放进哪」、选「新空间…」填目录与名字、第一句可空；
  建完直接进会话；Pad 左栏的「+」、会话开在右栏、搜索页没有「+」；手输相对路径时提示里没有机器前缀。
- 端到端（上面留开的那条验收）：12-05 晚实测时这台 Mac 上 Claude 的登录已到期（`t1r4` 与新建的会话都停在
  「Login reached its time limit · Please run /login」），没重新登录的话看不到「第一句随启动发出、回复逐段出现」。
- Herdr 没开时的提示：要退出 Herdr.app 才能试（会断掉 Mac 上所有会话的画面，不急）。
- 验收完 `zsh mac/build.sh --release` 释放部署租约。
