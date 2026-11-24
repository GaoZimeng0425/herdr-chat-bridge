# 04: 配对格式单一共享源（快速赢）

**What to build:** 消除配对 QR JSON 的三份手工镜像实现。spec 结论 P1-4，独立可先做。

- Swift 两份合一：`HerdrBridgeKit/PairPayload.swift`（编码）与 `HerdrChatClient/PairPayload.swift`
  （解码，`:4-5` 注释承认"两份实现"）合并到票 01 的领域 target（或一个无依赖的小 target），
  `HerdrBridgeKit` 与 `HerdrChatClient` 都依赖它。
- Kotlin 那份（`android/net/PairPayload.kt`）跨语言无法共享代码，但把**字段定义与 golden 串**收敛为
  仓内单一 fixture 文件（如 `HerdrBridgeKit/Tests/Fixtures/pair-golden.txt`），三端测试都从它读，
  不再各持字面量。
- 在 spec 或新模块的 README 里单点写明格式（v/host/port/name，紧凑 JSON sortedKeys）。

**证据：** 两个 Swift 文件同日生成、字段重复；`PairPayloadTests.swift` 在三个 test target 各一份。

**验收标准：**
- [ ] Swift 侧只剩一份 `PairPayload` 类型定义，`rg 'struct PairPayload' HerdrBridgeKit/Sources` 命中 1 处
- [ ] 三端 golden 测试读取同一个 fixture 文件；改动 fixture 一处三端测试同时失效
- [ ] `swift test` 全绿 + `testDebugUnitTest` 全绿（含扫码配对相关测试）
- [ ] 配对行为真机未回归（用户眼验或既有真机记录为准）

**Blocked by:** 无（若 01 先落地则复用其领域 target，否则本票自建小 target）

**Status:** needs-triage
