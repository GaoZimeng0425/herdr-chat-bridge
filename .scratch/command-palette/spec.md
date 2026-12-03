# command-palette — 手机端命令/skill 快捷执行

> **2026-12-03 修订（用户拍板，推翻决策 1 与决策 5）**：清单口径改为 Claude Code Mods 的 `$.command.list()`——内置 / 插件 /
> 用户 / MCP 四类命令按 Claude 原生顺序全量列出，每行右端带来源小签（内置 / 插件 / 技能 / MCP）。bridge 侧的磁盘扫描器
> `ClaudeSkillScanner` 与 `CommandCatalog` 缓存整套删除；清单由 Mods 上报、存在实时会话台里，`CommandsService.List` 按终端直读。
> 快捷 chips 行（收藏胶囊）与面板条目的长按收藏整套删除。下文决策 1、决策 5 与「二期候选」里的内置命令条目按此理解，正文不逐句改。

> 2026-11-23 拍板（用户「好」）。形态两件套此前已拍板：`/` 触发候选面板 + 常用命令快捷
> chips。事实依据=zcode-agent spike 08 全部实测（`.scratch/zcode-agent/issues/08` +
> `samples/06`），本 spec 不重复推导。

## 一句话

手机上一键执行两端 harness 的 skill 命令：bridge 提供按来源的命令清单，输入框 `/` 弹
候选面板、常用命令收藏成 chips；发送仍是「送文本进会话」——Claude 原生 `/name`，
ZCode 发送侧改写 `/skill name`，**发送通道协议零改动**（新增的只有清单查询 RPC）。

## 决策清单

1. **清单口径=只列 skills**（两端统一）：Claude=扫 skills/commands markdown 目录
   （项目 `.claude/skills`、`.claude/commands`、`.agents/skills` + 用户 `~/.claude/skills`、
   `~/.claude/commands`、`~/.agents/skills`，frontmatter name+description）；ZCode=
   `zcode skills list --json`（复用 zcode 04 写路径的四 env 配方基建 spawn）。内置 REPL
   命令与 ZCode 自定义 commands 体系（本仓为 0）不进首期——local-only 命令实测会透传给
   模型，面板过滤它们的方式就是「根本不列」。
2. **协议新增一个 unary**：`CommandsService.List {source, workspace_path?} → {commands[]}`
   （name/description/scope）。additive；bridge 侧缓存 per (source, workspace) + TTL 60s
   （ZCode spawn 贵、目录扫描便宜但也没必要每开一次会话扫一遍）。proto 改动走
   AGENTS.md 新规：`HerdrBridgeKit/Protos/bridge/v1/bridge.proto` → `gen-proto.sh swift`
   → 三端同 commit。
3. **发送侧改写在客户端**：面板选中后按会话来源出模板——Claude 填 `/name `、ZCode 填
   `/skill name `（spike 08 实锤：ZCode `/name` 裸发被 command center 白名单拦不进模型，
   `/skill name` 是官方改写路径）；`$name` 点名等价，不用。
4. **面板交互照 ZCode 范式**（`android-chat-v2/benchmark-zcode.md` composer 节）：点选=
   补全名字不提交，参数补完手动发送；过滤=前缀>子串（skills 量级小，不上子序列模糊）。
5. **快捷 chips**：输入栏上方 LazyRow 横滚（Index chips 既有范式）；默认显示收藏，
   面板条目长按收藏/取消；收藏存 DataStore 全局（展示按会话 source 过滤）。
6. **失败反馈如实展示**：拼错命令两端形状不同（Claude=REPL 文案进会话流；ZCode=单行
   JSON「Unknown command: … Available: …」）——会话流里照常渲染，面板不做本地校验。
7. **新鲜度 caveat 标注**：Claude 的 skill 发现=会话启动扫描（spike 08）——清单是磁盘
   实况，新装 skill 对运行中会话不可用；面板空态文案带一句「新装 skill 需重启会话」。

## 工单

| 票 | 内容 | 依赖 |
|---|---|---|
| 01-protocol-and-catalog | proto List RPC + bridge 清单源（Claude 目录扫描器/ZCode spawn+缓存） | 无 |
| 02-android-palette-ui | `/` 面板 + chips 行 + 收藏 + 按源改写模板 + DESIGN.md 两行 | 01 |

单线串行 01→02（小 feature，一个会话跑完）。

## Further Notes

- iOS 跟进随 iOS 聊天页欠账票（spec `android-chat-v2` Further Notes 的清单）一起。
- 二期候选：ZCode 自定义 commands 体系（`commands list`，本仓 0）、内置 REPL 命令的
  「仅桌面」置灰列示（需 local-only 白名单硬编码，价值低）、面板内参数 hint（命令
  markdown 的 argument-hint frontmatter）。
- 手打 `/mode` 等透传给模型得到一句解释——面板外行为，不管（spike 08 已记录在案）。
- ZCode 清单 spawn 失败（版本嗅探守卫触发/超时）→ List 返回错误，UI 显示「清单拉取失败
  可重试」，不影响发送通道。
