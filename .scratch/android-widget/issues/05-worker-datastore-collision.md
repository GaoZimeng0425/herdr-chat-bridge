# 05: widget 刷新 Worker 撞上 app 的 bridge DataStore（同一文件两个实例）

Status: done（2026-11-28 合并 main，merge 5d7e33e；真机眼验留用户）

**现象**：app 开过之后（同进程里 `AppViewModel` 的私有 `prefs` 实例还活着），桌面小部件的
`RefreshWorker` 一读配置就抛：

    java.lang.IllegalStateException: There are multiple DataStores active for the same file:
      /data/user/0/dev.local.herdrchat/files/datastore/bridge.preferences_pb

→ 15min 周期兜底刷新与手点「刷新」在该进程存活期间全部失败（Worker 抛异常，`WidgetRenderer.push`
走不到）。Pad 实锤（2026-11-28 17:25 装包后 logcat `E/WM-WorkerWrapper`）：桌面已有 4×2 实例、
app 此前被打开过，装包触发的刷新 Worker 即抛此异常。自小部件功能诞生起就在。

**根因**：`ui/AppViewModel.kt` 的 `private val Context.prefs by preferencesDataStore("bridge")` 与
`BridgePrefs.kt` 的 `val Context.bridgePrefs by preferencesDataStore("bridge")` 是指向**同一文件的两个
delegate**——DataStore 要求同文件全局单例，第二个实例首次建连接即抛。`BridgePrefs.kt` 的注释本就写着
「单一 delegate 定义点：AppViewModel 与 widget Worker 共用」，但只让 Worker 用了新 delegate，
AppViewModel 没并过来。

**What to build**

1. `AppViewModel` 改用共享的 `bridgePrefs`，删掉私有的 `prefs` delegate（草稿 / 收藏 / url+token
   都在这一个文件里，键不冲突，只是换成同一实例）。
2. 回归测试：app 侧（`AppViewModel`）先建立起 bridge 配置的 DataStore 之后，`RefreshWorker.doWork()`
   仍能读配置并正常返回——修前抛上面的异常。

**Blocked by:** 04（先合并，避免同仓两线同时改 `android/`）

**Done when**

- [x] 回归测试先红后绿：`RefreshWorkerTest`——修前失败且 stderr 有 `multiple DataStores … bridge.preferences_pb`；
      修后绿；变异复核（把私有 delegate 塞回去）即红。全仓 202 条单测全绿（`--rerun-tasks` 强制真实执行）、
      `spotlessCheck` + `assembleDebug` 绿
- [ ] 真机：开过 app 回桌面后点小部件「刷新」，数据年龄变「刚刚」（留用户）

## 实施记录（2026-11-28）

- 修复只有 `AppViewModel.kt` 一处：8 个 `context.prefs` 引用换成 `context.bridgePrefs`，私有 delegate 删除；
  顺带把内联的 `stringPreferencesKey("url")/("token")` 换成 `BridgePrefs.kt` 已有的共享键
  `bridgeUrlKey`/`bridgeTokenKey`（同名键，零迁移），让 `BridgePrefs.kt` 真正成为唯一定义点。
  全仓 `preferencesDataStore(` 只剩两处且指向不同文件（bridge / widget）。
- 回归测试放在 `widget/RefreshWorkerTest.kt`：Robolectric 里先写 url（不写 token，app 起来后不会去连），
  构造 `AppViewModel`（一构造就订阅配置），等它读到配置（`snapshot.url` 更新）后跑
  `RefreshWorker.doWork()`，断言成功返回。bridge 配置的 DataStore 是进程级单例，测试开头与结束都清空。

## 评审记录（2026-11-28）

- **Spec 轴（独立子代理）：`APPROVED_WITH_COMMENTS`**——无缺失、无蔓延；共享键替换等价；修复彻底。
  两条 P3 注记：修前的红出现在 app 侧（测试先经共享 delegate 落种，私有实例后到）而非工单原文写的
  「Worker 后到抛」，绿态断言与场景一致、鉴别力够；「仍能读配置」靠不抛体现（token 留空走早退）。
- **Standards 轴：实施者自评**——评审子代理因模型 5 小时额度用尽未能运行（22:11 重置）。自评结论：
  无明文规范违规（不涉及 UI / DESIGN.md；worktree、提交身份合规）；异味基线上改动是**消除**重复
  （同文件两个 delegate、内联键名）。两条自提：P2 测试往进程级 DataStore 写了 url 不清会漏给别的
  测试 → 已补开头/结束清空；P3 `awaitUntil` 小工具与 `StatusWidgetTest` 各一份 → 分属两票，暂不抽公共件。
  需要独立复核的话在额度恢复后补一轮即可（diff 很小：`AppViewModel.kt` 17 行 + 一个测试文件）。
- 顺带被 Spec 评审抓出并修正：本票与 04 的几笔 merge 提交最初没带规定提交身份；已用底层命令原样重做
  （树不变、只换作者），并把主工作区同步到已提交状态。

## 真机核对（Pad，2026-11-28 18:47 装 main `5d7e33e` 的包，只装包不碰前台）

- 装包后触发的 `RefreshWorker` 正常启动、未抛异常；无崩溃、无「重排失败」。**但这不单独证明修复**：
  刚装完进程是全新的，本就不会撞——「开过 app 之后」的场景靠上面的回归测试和用户真机操作验证。
- 留用户眼验：见「Done when」第二条。
