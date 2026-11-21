# 04: 聊天写路径与透传——Send/Interrupt/Label/AnswerPrompt

**What to build:** 四个 unary 透传到 hc（terminal.send / terminal.interrupt / terminal.label / terminal.keys），错误语义换成 gRPC 状态码（no_such_terminal、not_an_agent、hc 不可达等对齐现有 ack error code 清单）。发送后 Claude 的回复通过 03 的 Open 流长出来——写路径的验收依赖读路径可见。

**Blocked by:** 03

**Status:** done

- [x] 测试客户端发消息 → claude 回复实时出现在同终端 Open 流（对真 hc 端到端一次）
- [x] interrupt 对正在工作的会话生效（真 hc 验证一次）
- [x] label 设置/删除（空=删）→ Mac 侧 hc 能读到同一份（v1.1 惯例复验）
- [x] 错误 terminal、hc 不可达的拒绝语义各有测试，状态码清单对齐 spec

## Comments

- 2026-11-21 完成。交付物：`HcChatSource.forwardToHc`（send/interrupt/answerPrompt 透传
  `hc terminal.send/interrupt/keys`，requireAgent 两档错误）；错误码映射补全——
  **not_an_agent → FAILED_PRECONDITION**（本票新定；01 的 no_such_terminal→NOT_FOUND、
  02 的 UNAUTHENTICATED/UNAVAILABLE、03 的 INVALID_ARGUMENT 不变），
  bun 的 send_failed/hc_unavailable 合并为 UNAVAILABLE（message 前缀带方法来源，
  如 `hc send: …`）；proto 头注释落了全表（生成物差异纯注释）。
  连带把 03 遗留的「非 agent 终端」两处合并档拆开：`ChatSource.open` 协议加 throws
  （HcChatSource 对无 status 终端抛 notAnAgent → Open 返回 FAILED_PRECONDITION；
  03 时误并进 NOT_FOUND）、`HcAgentSource.setLabel` 同拆（label t9 → FAILED_PRECONDITION）。
- live 验证记录（`HC_LIVE=1`）：LiveChatTests 4/4（含 3 条新增）、LiveHcTests 3/3，无终端残留。
  - **send**：两轮对话全走 gRPC Send（连 jsonl 落盘触发器都是客户端），事件序列
    `["snapshot(2条)", "append(user)", "append(assistant)"]`——第二句的 user 回声先落、
    assistant 回复后到，同一条 Open 流。
  - **interrupt**：三遍数到 150 的长任务 → working → gRPC Interrupt → 状态落 **done**
    （hc 语义：回合被掐也算这轮结束；完整回复后常态是 idle）+ 完成度检查
    「150」行 ×0/3——证明生成真被掐，不是自然跑完。
  - **label**：gRPC Label 设 `index=swift04板` → `hc get --json` labels 读到同值；
    空串删除后 hc 侧也没了（独立于 bridge 的验证口）。
- **live 排障踩坑两条**：①hc `--name` 只收 `a-z 0-9 - _ .`——UUID 大写前缀被
  invalid_params 拒，且测试的 `hc()` 辅助函数吞退出码导致 20s 查名超时才暴露
  （已修：名字 lowercased + `hc()` 非零退出抛错）；②「回合完成后回 idle」是错觉——
  完成一轮后 hc 上报 done，idle 只在开机初态出现，等状态的闸门应改等
  「第一轮 user+assistant 都落盘」（transcript 语义精确且与状态上报解耦）。
- fake_hc.py 扩展（env 编排）：`FAKE_REQ_LOG`（terminal.* 请求账本，每行 {method,params}，
  透传断言用）+ `FAKE_FAIL_METHODS`（命中即回 JSON-RPC error，编排「hc 报错」档）。
  连带修一条 02 遗留：HcConnectionTests 的「未知方法」探针原用 terminal.keys，
  本票实装后换 terminal.no_such_method。
- 观察记录（环境，非本票缺陷）：满负载下连跑两轮 `swift test` 曾卡死一次
  （112 started/74 passed，主线程楔在 02 的 Whois.runProcess waitUntilExit、
  子进程已退出；单跑复位后 7 次全绿）。02/03 也有负载 flake 前科；
  若复现，优先怀疑并发池被子进程类测试打满，而不是业务逻辑。
- **2026-11-21 两轴 code-review（并行 sub-agent，均亲跑 swift test 104/104）**：
  双 pass-with-findings（Standards 1×P2+5×P3；Spec 1×P2+4×P3）——已全部处置
  （hermetic 105/105 三连绿 + live 复跑 4/4、3/3）：
  - **Standards P2（CancellationError 被 catch-all 包成 UNAVAILABLE）**：抽
    `HcClient.passthrough` 共用 helper（显式 `catch let cancelled as
    CancellationError { throw cancelled }`），`HcChatSource.forwardToHc` 与
    `HcAgentSource.setLabel`（02 票同款缺陷）一起改走它——顺带消掉两处重复形状
    （P3）。
  - **Spec P2（INVALID_ARGUMENT 是错误码全表唯一无测试的档）**：补
    `historyOnUnopenedSessionIsInvalidArgument`（未 open 先 history →
    INVALID_ARGUMENT + message 含「会话未打开」）。
  - Standards P3：forwardToHc 文档补「查本地表，hc 未连表空时同 NOT_FOUND」
    （proto 头同步）；live 探针异常路径改同步 kill（fire-and-forget 在测试进程
    退出时可能没送达）；`expectCode` 加 messagePrefix 钉合并档前缀
    （t1 档显式断言 `hc send:`/`hc interrupt:`/`hc keys:`）；探针就绪判定从
    宽匹配 `contains("idle")` 改 JSON 解析 `status.state`（03 旧用例同步换）。
  - Spec P3：透传断言补齐三个请求的 terminal 字段；proto 头措辞矛盾修正
    （「message 保留原码字样」改为「非合并档保留」）。两条记录性处置：
    ①「表内有终端+请求连接死 → UNAVAILABLE」不另造慢测试——与 FAKE_FAIL_METHODS
    档走 passthrough 同一 catch，连接层行为 02 票 HcClientTests 已覆盖；
    ②**有意偏差补记**：bun route 外层 catch-all 把一切意外归 hc_unavailable，
    Swift 服务层只映射 ChatSourceError 两档、其余意外异常按 INTERNAL 冒出
    （bug 不该伪装成 hc 故障；03 票同方向先例）。
