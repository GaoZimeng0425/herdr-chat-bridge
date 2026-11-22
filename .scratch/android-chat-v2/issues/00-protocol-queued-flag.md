# 00: 协议前哨——消息帧透传排队标记（promptSource → queued）

**What to build:** 排队可见性的数据链（grill Round 2 拍板）。事实依据（2026-11-22 探查实锤）：
Claude jsonl 的排队消息**发出即落盘**、记录级带 `promptSource: "queued"`（普通输入是
`"typed"`）、**消费时不重写不复制**（扫全部 390 个 jsonl，3 例时间戳铁证 + 近 200 文件
72 条佐证，Claude Code 2.1.322–327）。

- proto：消息（UserPart/ChatMessage，实施时定挂点）加 **optional `queued` bool**——映射
  规则 `promptSource == "queued"` → true，其余/缺省 false。additive 可选字段，老客户端
  不受影响；不引入 enum（现无第二值要区分，YAGNI）。
- bridge：HerdrBridgeKit `Normalize.swift` 归一化时读记录级 `promptSource` 透传。旧 TS 层
  （`bridge/`）是 08 cutover 待删死代码，**不改**（票面注明，避免双改）。
- gRPC 时代的协议同步义务（AGENTS.md「改 WS 协议三端同 commit」条款针对旧 WS 层）= proto
  注释即文档 + Android 桩（符号链接自动重生成）+ iOS `HerdrBridgeKitProto` 重跑 codegen
  提交，同一个 commit。
- iOS 无需业务码改动（字段 additive，iOS 排队 UI 随 iOS 聊天页跟进票）。

**Blocked by:** 无（线 A 首票；01 票的排队标签子项压本票）

**Status:** done（2026-11-22，merge 77c141d；两轴评审 APPROVED @077b7d0，返修 fbfd659）

- [x] loopback 契约测试：jsonl fixture 带 `promptSource:"queued"` 的 user 记录 → Open 流
  快照/事件里对应消息 `queued=true`；`typed`/缺省 → false
  （`LoopbackTests.openCarriesQueuedFlagFromPromptSource`：快照+append 双断言，hasQueued
  鉴别 optional 语义；单测 `NormalizeTests.queuedPromptSourceFlagsUserMessage` 同步红绿）
- [x] proto optional 字段 + 两端生成码更新同 commit（Android 桩重生成、HerdrBridgeKitProto
  codegen）；旧 TS 层不动（77b7d0：bridge.pb.swift 重生成提交；Android 符号链接构建期
  重生成，compileDebugKotlin + 评审员独立跑 generateDebugProto 验证 hasQueued() 在桩里；
  bridge/ 零触碰）
- [x] swift test 全绿；Android UI 消费验收在 01 票（两轮全绿 226 passed；备注：
  `watchStreamBehaviourAcrossServerRestart`（ZombieFactsTests）间歇 flake **在 merge-base
  9226c82 未改动树上同样复现**，zcode 会话领域预存问题非本票引入，Standards 评审员独立
  复核同结论——建议另立票，不在本票修）

评审附注：P3 GLOSSARY「排队」词条 spec 决策 9 说「随项落定」——词条已在 main 工作区
（grill 会话写入、未提交），本票不加避免与未提交改动顶牛，01 收口时核对已提交即销账。
