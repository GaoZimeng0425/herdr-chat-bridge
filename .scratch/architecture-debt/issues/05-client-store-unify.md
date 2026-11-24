# 05: Swift / Kotlin 状态归约与映射漂移收敛

**What to build:** 把"语义逐一对应"从注释承诺变成可执行约束。spec 结论 P2-5。

- `HerdrChatClient/ChatStore.swift:30-31` 自述是 Android `chat/ChatStore.kt` 的镜像，
  `ConnIndicator.swift:9` 同样标注镜像；`ProtoMapping.swift` / `ProtoMapping.kt` 各一份。
- 票 01/03 落地后，把归约逻辑（`onEvent` 的 snapshot/append/update/reset/prompt 分支、
  占位气泡对账、loading/failed/reopen 三态）抽成**纯函数**并列出共享行为规格。
- 建一份跨语言测试向量（事件序列 → 期望状态，JSON/文本 fixture），Swift 与 Kotlin 各写一个
  测试 runner 读同一份向量；任一端行为漂移即红。

**证据：** `ChatStore.swift:133-214` 的归约分支与 Android `ChatStore.kt` 平行实现；
`ProtoMapping.swift`/`.kt` 平行实现。

**验收标准：**
- [ ] 共享测试向量覆盖：快照首到、canonical 回声替换占位、连发同文本、reset 保留挂起 prompt、
      promptShown/Resolved、historyPage 去重、租约幂等重发快照
- [ ] 两端 runner 读同一份 fixture，全绿
- [ ] 新增事件类型时只需改一处 fixture + 两端各补一条 runner 断言（流程写进 spec）
- [ ] `swift test` + `testDebugUnitTest` 全绿

**Blocked by:** 01, 03

**Status:** needs-triage
