# 01: Kotlin 官方最佳实践四项落地（lifecycle 收集 / 类型安全导航 / ktlint / Roborazzi）

**What to build:** 把四项官方/事实标准答案落进 Android 端，把「文档治理」升级为「机器治理」：

1. **`collectAsStateWithLifecycle()`**（lifecycle-runtime-compose）替换全部 `collectAsState()`——后台不收集。
2. **类型安全导航**（Navigation Compose 2.8+）：路由从字符串改为 `@Serializable` 对象（agents/chat/settings），route 改名编译期红——治「路由改名撞 saved state 崩溃」的病根；保持现有返回栈语义不变。
3. **spotless + ktlint** 挂进 gradle（`check` 阶段）：存量代码 `spotlessApply` 一次收编；不绿不给合并（接 worktree 合并条件）。detekt 后续再说。
4. **Roborazzi + compose-preview-scanner**：标准件（Common/RowCard）补 `@Preview` 变体（DESIGN.md 组件组织第 4 条），Preview 即截图回归测试——改坏出红图对照。

**Blocked by:** 无（可与 `ui-press-state/01` 同 worktree 开工，同属 UI 质量批次）

**Status:** done（2026-11-21 合并 2e2389a）

- [ ] 全工程无 `collectAsState(`（非 WithLifecycle）残留
- [ ] 路由为 `@Serializable` 对象；删改路由编译期报错（演示一次）；导航/返回行为与现状一致（真机冒烟三屏+会话页返回）
- [ ] `./gradlew spotlessCheck` 绿；`spotlessApply` 一次性格式化提交独立可见
- [ ] `./gradlew testDebugUnitTest` 含标准件截图测试；故意改坏一处（如圆角值）能红（演示后还原）
- [ ] 按 AGENTS.md worktree 规则实施（`herdr-android-qlty` / `feature/android-qlty`）；合并前 `/code-review`

## 验证记录（2026-11-21 实施 + code-review 轮）

- 编译期红演示：`Chat` 路由改名 → MainActivity 3 处 `Unresolved reference 'Chat'`（实测输出存会话日志）。
- 截图红绿闭环：RowCard 圆角 16→4dp → `testDebugUnitTest` failures=2（RowCardPreview/RowCardLongTextPreview）→ 还原后 failures=0。
- 全量：testDebugUnitTest（40 用例含 7 截图 verify）+ spotlessCheck + assembleDebug 三绿（AGP 8.9.1 下全量重跑）。
- code-review 两轴：Standards=approve（P2 文档脱节已修：DESIGN.md 第4条同步）；Spec=fix-first（P1 格式化已拆独立提交 d2405a3，树级与评审版零差异；P2 升级说明已入提交信息）。
- 真机冒烟 ✅（2026-11-21）：Tailscale 未开时经 adb reverse+本机中继冒烟（本地临时改 network config 放行 127.0.0.1，未入史，测毕还原）；Inbox 空态→起临时会话→行点击进 Chat→返回→Spaces→空间内页→返回，全程 0 FATAL。已合并 main（2e2389a），worktree/分支已删。
