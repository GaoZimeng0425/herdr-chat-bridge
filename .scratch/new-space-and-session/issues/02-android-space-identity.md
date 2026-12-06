# 02: Android 空间按身份寻址——重名不再合并

**What to build:** 手机上每个空间按自己的身份（id）认，而不是按名字。重名的两个空间在 Spaces 页是两行，各自点进去只看到自己的会话，
搜索页里也是两组；Pad 左栏钻进某个空间、右栏显示的会话列表同样按身份。不重名时画面与现在完全一致。
bridge 还是旧版（空间没有 id）时退回按名字认，不崩。

来源：`.scratch/new-space-and-session/spec.md`（空间改按空间 id 聚合的连带改动）。

**Blocked by:** 01（协议与 bridge——空间模型要先有 id）。

**Touches:** Android 的空间路由；空间内列表的过滤；Pad 外壳的钻入状态；搜索页的空间组与跳转；Spaces 列表与搜索结果的列表 key；
预览夹具；这几处的测试。

**Status:** done（2026-12-06，快进合并 main `c9ec23f`；APK 已从 main 出、设备没连没装；真机眼验留用户）

- [x] 「空间的身份」是一个纯函数：id 非空用 id，为空（旧 bridge）退回名字——路由、过滤、钻入、搜索、列表 key 全走它，不留按名字的散落判断
- [x] 重名的两个空间：Spaces 页两行不崩；各自点进去只看到自己的会话；搜索页两组、点开进对的那个；Pad 左栏钻入与右栏列表一致
- [x] bridge 是旧版（id 全空）时行为与现在一致（有测试）
- [x] 不重名时画面与现在一致：相关截图基线不变，或只有能逐张说明的差异
- [x] 测试：身份函数与按身份过滤的纯函数测试；受影响的界面测试与预览夹具同步
- [x] Android 全量单测绿 + spotlessCheck

## Out of scope

新建入口与面板（票 03）；空间的排序与显示样式。

## Comments

### 实施记录（2026-12-06）

合并后 main 上的提交：`8778997`（按身份寻址）、`0c3e548`（删旧的按名字汇总，连同票 03 的补缺）。

- 空间的身份是一个纯函数 `spaceKey`（`chat/Grouping.kt`）：id 非空用 id，为空（旧 bridge）用 `name:<名字>`。路由 `Space(key)`
  （`Routes.kt` 里那个数据类现在装的是身份，不是名字）、`spaceByKey`、空间内列表的过滤 `agentInSpace`（空间有 id 看会话的
  `space`，没有看 `where` 的空间名）、Spaces 列表与搜索页空间组的列表 key、Pad 的钻入状态，全走它。
- 旧的按名字汇总 `spaceSummaries` / `spaceInnerGroups` / `SpaceSummary` 做完才发现只剩测试在用 → 删；空间内列表的两条行为
  用例（复用 Inbox 分组、按标签页号排序、未读在前）改指现役的 `spaceSessionGroups`，行为不变。

### 已知边界

- app 升级后，系统从保存的状态里恢复的「钻进哪个空间」可能还是旧的名字格式：那一页标题回落成「空间」、列表是空的，
  点返回再进就好（只在 app 被杀后由系统恢复时才会带回旧值）。
- 旧 APK 配新 bridge：新 bridge 按空间 id 聚合，旧包还按名字做列表 key——出现两个同名的空间时旧包的 Spaces 页会因 key
  重复崩掉。现有 6 个空间名字各不相同、每个空间都带 id（12-06 对已部署 bridge 的快照实测），所以装新包之前不会碰到；
  用新包从手机新建一个与现有空间同名的空间就会触发；每台设备都装上新包就没这个问题。

### 验证

- `SpaceIdentityTest` 4 条（身份函数、按身份过滤、旧 bridge 退回名字）、`SpaceIdentityBehaviorTest` 2 条（重名两空间：Spaces 页
  两行不撞 key、各进各的）；`SessionCardModelTest` 加「重名两空间按身份各出各的卡、没有 id 时仍按名字」。变异 5 条全杀。
- 寻址改动本身零像素变化；截图基线的变化全部来自票 03 的浮动按钮留位。
- Android 全量绿 + spotlessCheck。
