# 05: widget 刷新 Worker 撞上 app 的 bridge DataStore（同一文件两个实例）

Status: ready-for-agent（2026-11-28 立；04 票真机核对时发现）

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

- [ ] 回归测试先红后绿；`testDebugUnitTest` + `spotlessCheck` + `assembleDebug` 绿
- [ ] 真机：开过 app 回桌面后点小部件「刷新」，数据年龄变「刚刚」（留用户）
