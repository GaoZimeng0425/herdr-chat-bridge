# 08: Slash 命令经写路径注入的展开机制验证（Claude hc 路径 + ZCode -p 路径）

**What to build:** throwaway 验证（不动产品码），回答一个问题：`/name` 文本经**程序注入**（非 UI 键入）后，两端 harness 各走哪条展开路径，效果是否等价手敲。这决定「手机直接发 slash 命令」是否零改动可用，以及未来命令面板（清单=扫 `.agents/skills/` frontmatter，两端共认同一目录）的发送侧要不要特判。

背景认知（2026-11-22 会话结论，无需重推导）：

- slash command 不是可调用 API，本体是磁盘上的 SKILL.md/命令 markdown；`/name` 只是以 `/` 开头的用户输入。展开有两条路：
  **A** = harness 前置展开（UI 输入时变成指令块注入对话；Claude jsonl 里 user message content 数组的 text 块即此形状，transcriptReader 已知并跳过）；
  **B** = 模型看到文本里的 `/name` 点名 → 自行调 Skill 工具加载（ZCode 给模型的指令明说「用户以 `/name` 点名即请求调用」）。
- app-server 方法表（samples/03）无 skill/command 专用方法——`session/send` / `-p` 的文本就是接口，无需新增。

**源码实锤（2026-11-22，开源仓 `~/Documents/Learn/macos/ZCode`，官方 web 远程源码考古）**：

- 官方 web 远程 = 与 Desktop **共享同一套 composer**（`packages/ui/src/v4/ConversationComposer.tsx`），经云 relay（payload 联合类型 bootstrap/workspace-bridge/…，`packages/shared/src/web-remote-control.ts`）桥到 Desktop，桥上跑 v4 协议。所有输入面最终都是 v4 `sendText`：`{text, attachments?, inputOrigin: "desktop"|"mobile", requestedDelivery: startNow|queue|guide, …}`（`packages/shared/src/zcode-protocol-v4/command.ts`）——mobile 是协议一等公民。
- `/` 由 CLI/bootstrap 的 **command center 服务端拦截**（`apps/zcode-cli/docs/design/v2/commands.md`）：UI 只消费只读命令目录（`available_commands_update`），App 层仅拦 `/compact` `/goal` 显示（`ui/v4/slashCommands.ts`）；`/skill <name> [task]` 被改写为显式 Skill 工具调用；未知命令**不进 LLM**。官方文档实锤 `--prompt "/goal ..."` 支持 slash 形态。
- `@ # $` 是 composer 补全（`ui/mentions/MentionPlugin.tsx:173-178`：@=上下文/文件、#=引用会话、$=点名 skill），产物是 **markdown 文本**（`mentionMarkdown.ts`）：文件 `[label](./path)` + 附件参数（legacy `session/send` 也透传 attachments，server-operations.ts:2330）、会话 `[#label](#sess_id)`、skill `[$Label](path)`（裸 `$slug` 已废弃）。
- ⚠️ `--prompt` headless **缺省 yolo 权限**（文档明说避免卡审批）；`--resume` 下权限 mode 语义未写明 → 本票实测。
- local-only 命令（`/mode` `/model` `/resume` `/mcp`）不广播给协议客户端，远程文本注入可能不可执行 → 本票实测。
- 命令面板清单官方接口：`zcode skills list --json`、`zcode commands list --json`。

实验（**两端一律自建测试会话，绝不动 Desktop/生产真会话**；测试 skill 选 `.agents/skills/` 里轻量无副作用的，推荐 `wait-what`）：

1. **Claude（hc 路径）**：起一个测试 Claude 会话，经 hc `terminal.send`（或现有 bridge `chat.send`，取最短路径）发 `/wait-what ...`。预期：REPL 原生执行（terminal.send = 打字+提交，步骤③已证提交语义）。证据 = jsonl 出现 skill 注入形状 + 命令效果可见。
2. **ZCode（`-p --resume` 路径）**：复用 spike 01 四 env 配方 + 自建测试会话（samples/01、02 有完整复现命令；`-p` 吞后续旗标的参数序陷阱照旧），发 `/wait-what ...`。按 stream-json 事件族三态判定：
   **A** = 首帧即展开指令、无 Skill 工具调用痕迹；**B** = 出现 `Skill` tool_use；**都不是** = skill 未触发，记录原始行为。
3. **边缘采样**：skill 名拼错/不存在，两端报错形状各存一段（决定命令面板的失败反馈样式）。

**Blocked by:** 无（可立即开工；与 02-04 无依赖，ZCode 侧结论供 04 引用）

**Status:** done（2026-11-22，全部实验完毕，证据与复现在 `samples/06-slash-injection.md`）

- [x] Claude 侧结论落档：**A 路径原生展开、零改动可用成立**——REPL 把 `/cmd args` 改写为
  `<command-*>` 标签串（user string content）→ skill 正文以 list text 块注入（transcriptReader
  已知形状）→ 模型执行（探针暗号往返实证）；skill 发现=会话启动扫描（建后要重启会话）
- [x] ZCode 侧三态判定落档：**`/name` 裸发=未触发**（command center 白名单拦、不进模型、
  附可用命令清单）；**`/skill name` = B 路径**（改写为显式 `Skill` tool_call，input={skill:name}）
- [x] 边缘报错形状两端各一段入 samples/：Claude=REPL「Unknown command + Args from unknown
  skill」；ZCode=单 JSON「Unknown command: /name. Available commands: …」
- [x] 结论写回 spec.md Further Notes（新小节「Spike 08 结论」），04 票引用行同步落地
- [x] `$name` 裸点名与 `[$Label](path)` mention 形态各发一次：**两种都可用且等价**（B 路径，
  探针暗号往返；裸 $ 虽被源码标废弃但 -p 注入下模型仍识别）
- [x] `skills list --json`（全量机器可读）/`commands list --json`（本仓 0，自定义 commands 与
  skills 是两个体系）采样入档
- [x] `--prompt` 权限模式实测：**引用票 05**（缺省 yolo；0.18.0 显式 guarded 也不拦；开源仓
  HEAD=同步 deny）+ **resume 语义源码实锤**：`-p` 恒以 mode 作 modeOverride 压过会话存储
  （create-app.ts:716-718、resume.ts:232）——手机续推回合一律 yolo，与 05「手机回合永不
  blocked」互为因果
- [x] local-only 命令（`/model`）实测：**推翻「报错」预期**——不拦不执行、**透传进模型**，
  模型回一句「由界面处理，不会经过我」；命令面板发送侧须过滤 local-only 集（/mode /model
  /resume /mcp /new /fork /rewind）
- [x] 全程未触碰 Desktop/生产真会话（实验会话清单附 samples/06 备查；探针 skill 已删）

## 产品结论（详见 samples/06「产品结论」节）

1. Claude 侧 `/命令` 零改动可用；ZCode 侧 `/name` 裸发被拦，发送侧把 `/name <args>`
   改写成 `/skill name <args>`（或用户直接 `$name`）即两端体验对齐。
2. 命令面板清单源：ZCode=`skills list --json`；Claude=扫 skills 目录（无清单 CLI）。
3. 发送侧过滤：ZCode local-only 命令透传只会得到模型解释，面板置灰或标「仅桌面」。
