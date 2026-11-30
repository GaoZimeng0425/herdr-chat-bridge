# 02: bridge 端到端——Mods 上报到会话流

**What to build:** 「Mods 上报 → bridge → 会话流」整条路打通，先只做正文。手动装上 Mods（用 00 定下的方式）后，Claude 在 Mac 上说话，bridge 的会话流上依次出现：快照 → 重放 → 正文片段 → 落盘取代 → 说完了。这一张做完手机界面还不变，验证靠测试与客户端探针。

**Blocked by:** 01

**Touches:** Mods 本体（只报会话开始、正文片段、落盘、一轮结束）；上报入口（回环端口、口令、体积上限、认不出的内容跳过并记下大致形状、测试注入口）；实时会话台（按会话号存状态、扇出、一轮结束丢掉进行中内容）；会话号反查的接线（对不上时暂存与丢弃）；会话数据源的打开路径（定时看文件已随票 08 删除，打开只出快照；这里把实时会话台接上去）。

**Status:** ready-for-agent

- [ ] 主缝测试（喂一条上报，看客户端那条流）：打开说到一半的会话 → 快照 → 重放（快照里没有的已完成消息、进行中的全文）→ 之后的增量。
- [ ] 主缝测试：重连与重新打开后不重复、不缺口（按编号）；落盘取代（一条正式消息取代一个、以及多个临时块）；一轮结束；没装 Mods 的会话没有实时事件且 `mods_connected=false`。
- [ ] 对不上终端的上报被暂存、超时丢弃并记日志；子代理的上报不混入；同一会话两条连接各收各的。
- [ ] 上报入口测试：口令错或缺失、超限、坏 JSON、未知事件种类各自的状态码；「跳过并记形状」有日志断言。
- [ ] 一轮结束后进行中内容被丢掉：用计数断言（断言实时会话台里的条目数归零），不用全进程内存。
- [ ] 此时 Claude 没说话，bridge 不为这条会话做任何周期性工作（定时看文件已随票 08 删除；这里钉住它没有回来）。
- [ ] 用真实 Claude Code（00 的实验脚本）跑一轮：正文片段的到达顺序与数量和实验一致。
- [ ] 每个新测试做过变异验证；全量测试全绿。
- [ ] bridge 部署后，用客户端库探针对已部署的 bridge 看到完整事件序列，数字写进票面。

## Comments

**来自票 01 的输入（2026-11-30）**

- 协议已定：`ChatEvent.live` 六种（`started / delta / commit / drop / turn_done / mods_state`）与快照的 `mods_connected`，
  字段和语义看 `HerdrBridgeKit/Protos/bridge/v1/bridge.proto` 的头部注释（「实时内容」一节写了重放顺序与顺序保证）。
- 内存假源 `InMemoryChatSource` 已有两个驱动口：`seed(terminal:messages:modsConnected:)`、`live(terminal:_:)`；
  真实现现在不产生 `live`、快照的 `mods_connected` 恒为 false，这一张把实时会话台接到 `HcChatSource.open` 上。
- `LiveCommit` 是 append 还是 update 由 bridge 判定：同一条流已经发过这条消息的编号就发 update（同一条消息分几行
  落盘时先 append 后 update），所以实时会话台要记住每条流发过哪些消息编号（票 01 规格轴评审提醒）。
- Android 那头六种事件已全部映射成 `LiveEvent`（`Commit.overwrite` 对应协议里的 update），界面到票 03 才用。
