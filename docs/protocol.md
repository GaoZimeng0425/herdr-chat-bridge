# bridge ↔ 手机 协议 v1（已归档）

> **归档注记（2026-11-23，迁移票 08 cutover）**：WS v1.1 随 bun/TS bridge 一并退役，
> 本文件仅作历史参考。现行契约 = `HerdrBridgeKit/Protos/bridge/v1/bridge.proto`
> （package `bridge.v1`，gRPC over h2c）——改协议看它，proto 头注释即改动纪律。

从 `docs/技术方案.md` 第 5 节独立成文，作为三端共同遵守的契约。改协议先改这里，再动代码，并重录 `protocol/fixtures/`。

- 传输：WebSocket，地址 `ws://<tailscale-ip>:7790/v1`，JSON 文本帧，一帧一条。
- 请求带 `rid`（自增整数），回执帧原样带回。
- 鉴权：连接后**第一帧**必须是 `auth`；token 错误服务端直接关连接（close code 4401）。

## 手机 → bridge

| `t` | 字段 | 作用 |
|---|---|---|
| `auth` | `token`, `client` | 鉴权 |
| `agents.list` | `rid` | 取 agent 列表 |
| `spaces.list` | `rid` | 取空间列表（含无 agent 的空间） |
| `chat.open` | `rid`, `terminal`, `limit?` | 打开会话：返回最近消息，并开始推送该会话增量 |
| `chat.history` | `rid`, `terminal`, `before`, `limit` | 往上翻页（`before` = 当前最旧消息 id） |
| `chat.close` | `terminal` | 停止推送该会话 |
| `chat.send` | `rid`, `terminal`, `text` | 发一句话（→ hc `terminal.send`） |
| `agent.label` | `rid`, `terminal`, `labels` | 设置/删除自定义 label（→ hc `terminal.label`；**value 传空串 = 删除该键**，与 hc `key=` 语义一致）。看板分类用 `index` 键 |
| `agent.interrupt` | `rid`, `terminal` | 打断（→ hc `terminal.interrupt`） |
| `prompt.answer` | `rid`, `terminal`, `keys` | 回答确认卡（→ hc `terminal.keys`） |
| `screen.read` | `rid`, `terminal`, `lines?` | 读原始屏幕（兜底） |

## bridge → 手机

| `t` | 字段 | 时机 |
|---|---|---|
| `auth.ok` | `bridgeVersion`, `hcVersion` | 鉴权通过 |
| `agents` | `rid?`, `agents: Agent[]` | 回 `agents.list`；hc 快照重建时主动推 |
| `agent.update` | `agent: Agent` | 状态/标题/turn 变化 |
| `spaces` | `rid?`, `spaces: Space[]` | 回 `spaces.list`；hc 快照重建时主动推。**含所有空间**（没有在跑 agent 的也列，`agents`=0） |
| `agent.gone` | `terminal` | 终端结束或被移除 |
| `chat.messages` | `rid`, `terminal`, `messages`, `hasMore` | 回 `chat.open` / `chat.history` |
| `chat.append` | `terminal`, `message` | 新消息 |
| `chat.update` | `terminal`, `message` | 已有消息追加了内容或工具结果（按 `message.id` 整条覆盖） |
| `chat.reset` | `terminal` | 会话切换（`/clear`、`/resume`），客户端清空后重新 `chat.open` |
| `prompt` | `terminal`, `screen`, `options` | agent 进入 `blocked`，带确认选项 |
| `ack` | `rid`, `ok`, `error?` | 指令回执 |

## 类型

```ts
type Agent = {
  terminal: string        // "t16y"
  title: string           // hc title
  where: string           // labels.where，如 "MEETING / 2"（space 名 / tab 号）
  space: string           // labels["herdr.space"]（space id，分组用，重名也稳）
  cwd: string
  app: 'claude-code' | string
  state: 'idle' | 'working' | 'done' | 'blocked' | 'error' | null
  stateSince: number      // 状态迁移时刻（epoch ms；chatv2 01 票起=bridge 观察到迁移的本地时钟，
                          // status_ms 刷新/hc 重连不归零；冷启首见 working 用 jsonl 末行 timestamp
                          // 近似。与 proto state_since 同语义——gRPC cutover 后以 proto 为契约源头）
  turn: number
  hasTranscript: boolean
  pinned: boolean         // labels["herdr.pinned"] == "1"（Herdr 置顶）
  helpers: number         // 子 agent 数（hc status.records）
  seen: number            // labels["herdr.seen"] 计数（Herdr 的已读游标）
  index: string | null    // 自定义看板分类（labels.index；null = 未分类）
}

type ChatMessage = {
  id: string              // 首条记录的 uuid
  terminal: string
  role: 'user' | 'assistant'
  ts: string              // ISO 时间
  parts: Array<
    | { kind: 'text'; text: string }
    | { kind: 'tool'; toolUseId: string; name: string; summary: string;
        result?: { ok: boolean; preview: string } }
  >
}

type Space = {
  name: string            // labels.where 的空间前缀，如 "MEETING"
  terminals: number       // 该空间全部终端数（含普通终端）
  agents: number          // 其中上报过状态的（可聊天的）终端数
  hottest: 'idle' | 'working' | 'done' | 'blocked' | 'error' | null  // agent 最热状态
}

type PromptOption = { label: string; keys: string[] }
type AckError = { code: string; message?: string }
```

错误码（`ack.error.code`）：`unauthorized`、`no_such_terminal`、`not_an_agent`、`hc_unavailable`、`send_failed`、`bad_request`。

## 客户端契约

- **重连序列**（固定）：`auth → agents.list → 对当前打开的会话 chat.open`；指数退避 1s→30s。bridge 不为单个连接保存状态。
- **`agents` 帧全量替换**本地列表；`agent.update` 按 `terminal` 覆盖单条。
- **发送对账**：`chat.send` 的 `ack.ok` 只代表 hc 收下（可能排队，最长 60s）；本地气泡 `发送中 → 已发出 →（收到同文本的 user `chat.append`）用规范消息替换`；`ack` 失败则标可重试。
- 服务端 WS ping 间隔 20s；客户端靠 ping 超时感知断线。
