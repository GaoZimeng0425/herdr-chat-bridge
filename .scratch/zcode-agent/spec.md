# ⚠️ 本 feature 已整体移除（2026-11-23 用户拍板）

用户决策原文：「把 ZCode 相关代码全部都删除吧, 没法审批就等于没有任何用处, 还不如没有」——05 票 mini-spike 终审代答三路全死，手机端只有围观价值。三端代码与 proto 已删（Source 枚举 ZCODE 值、Agent/ChatMsg source 字段 reserved）；本目录工单保留作历史档案。

2026-11-24 用户补充放弃理由：「zcode 因为无法实现和 web 端一致的体验, 所以放弃了」——未完结工单统一标 wontfix。回滚钩子：官方开放本地宿主应答面后 git 历史全套可捞。

# Spec: 手机遥控 ZCode（zcode-agent，第二个 agent 来源）

> 2026-11-20/21 经 /grill-with-docs 两轮拷问定稿（十决策全按推荐拍板）。依赖：Swift 原生 bridge + gRPC
> 迁移（`.scratch/swift-grpc-bridge/`）05 落地后实施——proto 已在该 spec 预留 `source` 枚举
> （`claude_code` / `zcode`）。术语见根 `GLOSSARY.md`（来源/活会话/续推/只通知）。

## Problem Statement

用户在 Mac 上同时跑 Claude Code（hc 终端）和 ZCode（Desktop 会话）两类 agent。Claude 已有手机遥控（本仓库）；ZCode 官方的远程手段只有「手机远控」——把桌面窗口投到手机浏览器（云 relay 透传 + 窗口共享），在小屏上操作桌面 UI，体验差。用户要在手机上以原生聊天 UI 续推 Mac 上的 ZCode 会话，并与 Claude 会话统一管理。

## Solution

新架构上的第二个 agent provider（source=zcode）：读路径走 ZCode 自己的会话库（SQLite），写路径走 `zcode app-server` stdio 协议（spike 验证中），状态/权限从 ZCode 的 presence 与 permission 数据派生。手机端零新交互范式——同一套三视图 + 聊天页 + 确认卡。

## User Stories

1. 作为手机用户，我想在会话列表看到 ZCode 会话和 Claude 会话同屏混排、带来源徽章，不用切换入口。
2. 作为手机用户，我想点开一个 ZCode 会话看到完整对话历史（快照）。
3. 作为手机用户，我想给空闲的 ZCode 会话发消息续推，回复流式长出。
4. 作为手机用户，我想打断正在工作的 ZCode 会话。
5. 作为手机用户，打开一个正在跑的 ZCode 会话时我想围观全部内容、能打断，发送按钮置灰显示「会话进行中」。
6. 作为手机用户，ZCode 会话在等权限时我想在手机上看到确认卡并放行/拒绝（完整远程确认）。
7. 作为手机用户，若写路径验证失败降级，我至少要在手机上看到「在等什么确认」的只通知卡片。
8. 作为手机用户，我想看到 ZCode 会话的状态分组（idle/working/blocked/done），和 Claude 会话同一套分组规则。
9. 作为手机用户，列表只给我看活跃 ZCode 会话（或最近 7 天更新），别让历史淹掉。
10. 作为手机用户，断线重连后当前 ZCode 会话自动恢复（连接管理层内建，无感）。
11. 作为 Mac 用户，手机续推过的 ZCode 会话在 Desktop 里照常可见、历史连续（同一会话库）。
12. 作为 Mac 用户，ZCode 升级把 provider 弄坏时，bridge 禁用 ZCode 源并明确通知我，Claude 侧不受影响。

## Implementation Decisions

（★ = grill 拍板，两轮十决策）

- ★ **范围**：首期只做已有会话的消费（列表/围观/续推/打断），手机新建会话、fork、重命名、贴图、todo 面板全部二期。
- ★ **呈现**：与 Claude 会话同屏混排（Inbox/Spaces/Index 三视图不动）+ 来源徽章；ZCode 会话按其 cwd 进 Spaces 分组。
- ★ **操作集**：发送 + 打断，封顶。
- ★ **活会话并发**：围观优先——活会话可看可打断，发送置灰等空闲；若 spike 证明并发安全，二期放开插话。
- ★ **状态模型**：对齐现有五态，派生规则：presence 有活进程 + 近期消息活动 = working；permission 待确认 = blocked；presence 退场 = done/idle 按 last_outcome。
- ★ **会话列表**：只列活跃会话（presence 存在或 7 天内更新）；历史搜索二期。
- ★ **权限确认**：目标完整远程确认（映射现有 PromptCard 语义）；**降级条件 = 写路径 spike 失败**，降级为只通知（GLOSSARY 已定义）。
- ★ **版本跟进**：不做兼容矩阵不锁版本；schema/协议嗅探守卫——不认识的结构 → 禁用 ZCode 源 + 通知（Claude 源不受影响）。
- ★ **依赖顺序**：骑新架构，等 swift-grpc-bridge 05 落地；不在现行 WS bridge 上做临时版。
- ★ **spike 先行**：实施票等 spike 结论后再拆（见 issues/01）。
- **读路径**（侦察已定型）：`~/.zcode/cli/db/db.sqlite` 只读（WAL 并发读安全），session/message/part 三级表，`sequence` 自增列做增量游标轮询；`rollout/*.jsonl` 是模型 I/O 留档**不是**会话转录，不用。
- **写路径**：`zcode app-server`（stdio 协议，本机路径 `/Applications/ZCode.app/Contents/Resources/glm/zcode.cjs`，`--help` 已验可用；开源仓库 zai-org/ZCode 有 CLI 文档）。备选退路：`-p --resume <sessionId> --output-format stream-json` per-turn spawn。已知风险：headless 凭据（feedback#907）、与 Desktop 活会话并发写——spike 验证。**（spike 01 后修正：主路线与退路对调——app-server 对 Coding Plan 账号模型不可用，`-p --resume` 四 env 组合实测可行，见 Further Notes。）**
- **已判死的路**（侦察结论，别再试）：65230 宿主端口（动态选端口、纯 HTTP/1.1 全 404、实为 subagent 模型网关代理）；宿主 stdio 通道（只对会话进程自身可用，外部进程无份）；官方云 relay（窗口共享语义，非聊天协议）。
- **proto**：`source` 枚举已在 swift-grpc-bridge spec 预留；本 feature 不改协议形状，只实现新枚举值。

## Testing Decisions

- 好测试只测外部行为，不 mock 内部。
- **Seam 沿用迁移 spec 的层级**：最高 seam = HerdrBridgeKit 进程内 gRPC loopback 集成测试（ZcodeProvider 挂上后照旧从这层验协议行为）；模块 seam = ZcodeProvider 自身（假 SQLite fixture 文件 + 假 app-server 子进程脚本——照搬 test/hc 假子进程先例）。
- 状态派生与列表过滤是纯函数，单测直接钉。
- 真机验收复用迁移 06 的全链路清单 + ZCode 专属项（围观置灰/权限卡/禁用降级通知）。

## Out of Scope

- 手机新建 ZCode 会话 / fork / 重命名 / 贴图 / todo 面板（二期）
- 历史会话搜索与翻阅（二期）
- 活会话插话（等 spike 证明并发安全，二期）
- ZCode 版本兼容矩阵、版本锁定
- 官方 Bot Channel / 云 relay 集成
- 65230 / 宿主 stdio 等已判死路径

## Further Notes

- 侦察事实（2026-11-20，两路 sub-agent）：
  - **官方能力**：无官方移动 app（开源仓库有未宣布的 Android 原型）；「手机远控」=云 relay（`wss://zcode.z.ai/api/v1/remote/ws2`，只透传）+ 桌面窗口共享，操作的是桌面本地会话；ZCode 开源（zai-org/ZCode，Apache-2.0），有 `app-server` stdio、独立 server 包、`--resume`/`--output-format stream-json` CLI 文档；headless 凭据缺口 feedback#907（open）。
  - **本机事实**：ZCode.app 3.19.1；`zcode.cjs --help` 可用（0.18.0，桌面内置构建不支持开源仓库文档里的 `--web`）；db 3.4GB WAL 活跃写入；session/message/part 带 sequence 自动触发器；permission 表按项目一行 JSON；`session_runtime_presence` 记录活进程；65230 实为动态端口的本地模型网关（subagent 场景），非会话 API。
- **spike 未知数 → 决策联动**：spike ①（凭据继承）失败 → 写路径退 per-turn `-p --resume`；再失败 → 只通知降级（Q3 降级开关）+ 只读围观。spike ②（并发安全）通过 → 二期放开插话。结论由 spike 票写回本节。**（已由 spike 01 裁决，见下节。）**
- 实施票在 spike 结论后由 /to-tickets 拆出；依赖 swift-grpc-bridge 05。

## Spike 01 结论（2026-11-21，issues/01，全部实测于 ZCode.app 3.19.1 / CLI 0.18.0）

样例入档 `samples/01–04`（含最小复现命令与打码帧样例）。三问裁决：

1. **凭据继承 = 条件可行**。默认 `-p`/`app-server` 都拿不到账号（feedback#907 复现：`Select a model before sending a message`）。可行配方 = 四个环境变量：
   `ZCODE_CREDENTIALS_FILE`（凭据店副本：全部值按 env 方案重加密 + 补三个 standalone 键 `account-provider:<id>:identity` / `:auth-source` / `account-provider:coding-plan:…:api-key`——Desktop 登录不写这些键，是 standalone 授权的根因缺口）、
   `ZCODE_CREDENTIAL_SECRET`、`ZCODE_BUILTIN_PROVIDER_CONFIG_FILE`（指向 `~/.zcode/v2/runtime/provider/darwin-aarch64/<ver>/endpoint-*/zcode-builtin.json` 的副本）、
   `ZCODE_PERSONAL_PROVIDER_CONFIG_FILE`（含 `defaultModelSelection`；此 env 与 builtin 必须**成对**提供）。
   凭据加密为 `enc:v2:os|env:<keyId>:<nonce>.<tag>.<ct>`（AES-256-GCM，keyId=sha256(key).hex[0:24]）；
   os 方案密钥在登录钥匙串条目 `ZCode Credential Encryption`，**外部进程免弹窗可读**（已验证解密）。
   关键不对称：**`-p` 在此配方下完整可用（真实模型回合成功）；`app-server` 仍不可用**——其 Provider Registry
   账号源 fail-closed，等宿主推 `provider/updateAccountConfig`（Desktop 内嵌宿主会推，CLI app-server 宿主不推，
   协议侧推送无应答；`provider/refreshRegistry` 通了但不添账号 provider）。cipher 反向请求
   （`interaction/requestCredentialCipher`）外部客户端可实现并被接受，不是瓶颈。
2. **协议形状已采齐**。app-server：NDJSON、无握手、`{id,method,params}`/`{id,result|error}`/通知无 id/
   服务端反向请求（`session/requestRuntimePreferences` 必答否则 15s 超时；`interaction/requestCredentialCipher` 等）；
   全方法表与生命周期时序见 `samples/03`。`-p`：`--output-format json|stream-json`（帮助未列出但有效），
   stream-json 事件族 `session.resumed → turn.started → model.streaming(块级 delta)×N → session.updated×N →
   turn.completed → result`，见 `samples/02`。
3. **活会话并发 = 不拒绝、排队、尾部有重叠**（自建会话实测，绝未触碰真实会话）：第二进程对进行中回合的会话
   `--resume`+写，输入进 pending 队列（`pendingInputId` 事件）等待后执行；在途回合不受打断；观测到 ~10s
   模型流重叠（两 turn 区间嵌套），库无损伤无串扰（单次实验）。详见 `samples/04`。

**决策联动开关落定**：
- **Q3 降级开关 = 完整远程确认（写路径可用，不降级）**——写路径经 `-p --resume` per-turn spawn 落地
  （app-server 从主路线降为「协议参考 + 可能的 API-key 场景」）；权限确认卡的前提（能写）成立。
  注意 `-p` 无法推送「等权限」的实时通知——permission 状态仍从读路径（presence/permission 表）派生，确认动作
  走写路径入队，实时性受排队语义约束。
  **（05 票终审修订，2026-11-22：完整确认不可行，降级开关落「只通知」并已实现。**
  ①headless `-p` 从不弹权限（0.18.0 实测 guarded 下直过；开源仓 HEAD 为同步 deny，两版皆不挂起）
  ——手机驱动回合永不 blocked；②Desktop 等确认**有**落库信号：`tool_usage` 观测镜像
  `approval_status='requested' AND status='running'` + 等待期 part 的 input（权威请求体
  只在宿主内存，够通知不够代答）；③代答三路全死（app-server 反向 RPC 单宿主不可旁挂、
  规则库改动不触发重评、`-p` 输入排队卡冻结回合）。卡片 options 恒空 = 只通知语义，
  AnswerPrompt 对 zcode 恒 UNIMPLEMENTED。机制与复现见 issues/05。）
- **Q6 插话二期开关 = 有保留地放行**：排队机制现成且安全（不拒绝不冲突），但重叠窗口存在，「严格串行」
  不能当不变量；二期实现为「插话进队 + UI 标注排队中」，首期「围观优先、发送置灰」不变。

**新增高价值侦察事实**（写实施票要用）：
- `-p` 参数序陷阱：`-p` 会吞后续旗标，须写 `--resume <sid> -p "<text>"`。
- Desktop 的 runtime 是 Electron 内嵌 NodeService（argv 仅 `zcode-cli`），不是 zcode.cjs 子进程；外部 CLI 属
  standalone 宿主，账号栈按 standalone 键判定。
- 会话 id `sess_<uuid>`、回合 `turn_<uuid>`；`session/list` 与 Desktop 共库全量可见（读路径备份源）。
- CLI 无 `--model` 旗标（unsupported）；`--surface terminal|desktop` 只是呈现面，与凭据无关。

## Spike 08 结论（2026-11-22，issues/08，slash 命令程序注入实测）

证据与复现在 `samples/06-slash-injection.md`；要点：

- **Claude（hc 路径）零改动可用**：`hc terminal.send`=真键入+提交，`/cmd args` 走 REPL 原生
  A 展开（`<command-*>` 标签串 + skill 正文 list text 块注入，transcriptReader 已兼容）；
  未知命令 REPL 原生拒绝不进模型。
- **ZCode（`-p` 路径）`/name` 裸发被拦**（command center 白名单、不进模型）；等价姿势=
  `/skill name <task>`（改写为显式 `Skill` tool_call，B 路径）或 `$name` / `[$Label](path)`
  mention（实测两种都通且等价）。手机发送侧对 zcode 会话轻改写 `/name`→`/skill name` 即两端对齐。
- **local-only 命令**（/mode /model /resume /mcp 等）注入后**透传进模型**（不拦不执行，模型
  自行解释「由界面处理」）——命令面板发送侧须过滤。
- **清单源**：ZCode=`zcode skills list --json`（全量机器可读）；Claude=扫 skills 目录（无 CLI）。
- **`-p --resume` 模式语义（源码）**：mode 恒作 modeOverride 压过会话存储
  （`modeOverride ?? restoredMode ?? session.permission?.mode`）——手机续推回合一律 yolo，
  与票 05「手机自驱回合永不 blocked」互为因果。

