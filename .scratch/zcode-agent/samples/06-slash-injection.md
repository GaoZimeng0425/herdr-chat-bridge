# 样例 06：slash 命令程序注入的展开机制（票 08 spike）

> 2026-11-22 实测，Claude Code v2.1.330 / ZCode.app 3.19.1（CLI 0.18.0）。
> 两端一律自建测试会话；探针 skill 实验后已删。复现命令照抄可用
> （ZCode 侧四 env 配方见 samples/01；Claude 侧 hc 在 ~/.local/bin/hc、
> claude 要绝对路径 ~/.bun/bin/claude——hc 守护进程不吃调用方 PATH）。

## 实验会话清单（备查，均非生产会话）

- Claude：t19w/t19x（名 slashspike，cwd /tmp/slash-spike-proj，**已 kill**；
  jsonl `~/.claude/projects/-private-tmp-slash-spike-proj/814244b9-….jsonl`）
- ZCode（cwd /private/tmp/zcode-slash-spike/proj）：
  z1=sess_3ae208a2…（未触发不落库，resume 报 not found）
  z2=sess_03515c05…、z3=sess_4c2e8059…、z4=sess_3526a8e9…、
  z5=sess_f8a7273b…、z6=sess_46467499…（Desktop 列表可见，可随手删）

## Claude（hc 路径）：A 路径原生展开，零改动可用

`hc run --bg --name x --cwd /tmp/... ~/.bun/bin/claude` → `hc keys <t> down enter`
（信任弹窗）→ `hc send <t> "/spike-probe hello-from-injection"`。

- **已知命令**（探针 = `~/.claude/skills/spike-probe/SKILL.md`，自建）：
  REPL 原生改写，jsonl 两级形状——
  ① user content 为 **string**：`<command-message>spike-probe</command-message>
  <command-name>/spike-probe</command-name><command-args>hello-from-injection</command-args>`
  ② 下一 user 消息 content 为 **list text 块**：SKILL.md 全文 + `ARGUMENTS: …`
  （即 transcriptReader 已知并跳过的 skill 注入形状）；
  ③ assistant 回 `SPIKE-PROBE-OK hello-from-injection`。
- **未知命令**：REPL 原生拒绝、不进模型（屏幕直接出）：
  `Unknown command: /wait-what` + `Args from unknown skill: …`。
- **skill 发现时机 = 会话启动扫描**：会话开着时新建的 skill 不可见（实测
  Unknown command，重启会话后同命令即成功）。

## ZCode（`-p` 路径）：`/name` 裸发被拦，点名形态全通（B 路径）

| 形态 | 结果 | 证据 |
|---|---|---|
| `/wait-what <task>` | **未触发**：command center 白名单拦截，不进模型，单 JSON 输出 exit 0 | `{"response":"Unknown command: /wait-what. Available commands: /help, /login, /logout, /compact, /init, /expert, /effort, /dwf, /fork, /locale, /mcp, /plugins, /mode, /model, /new, /resume, /rewind, /skill, /goal."}` |
| `/skill zspike-probe <task>` | **B 路径**：改写为显式 `Skill` tool_call → 暗号返回 | stream-json `tool_call`：`{"input":{"skill":"zspike-probe"},"toolName":"Skill"}`；result=`ZSPIKE-PROBE-OK hello-z2` |
| `$zspike-probe <task>`（裸 $，源码标废弃） | **可用**，等价 B 路径 | result=`ZSPIKE-PROBE-OK bare-form-test` |
| `[$zspike 探针](/path/SKILL.md)`（mention markdown） | **可用**，等价 B 路径 | result=`ZSPIKE-PROBE-OK mention-form-test` |
| `/model`（local-only） | **透传进模型**（不拦不执行）：模型回复「`/model` 是 CLI 内置命令，由界面本身处理，不会经过我…」 | 单 JSON、有 turnId、exit 0 |

- 边缘：z2 用项目 skill 名 wait-what 经 `/skill` 注入——机制走通（Skill 调用
  发生）但工具结果报 skill 不在可用清单（cwd 隔离 + 发现范围）；换
  `~/.agents/skills/zspike-probe`（自建）即成功——**机制与环境要分开判**。
- 清单接口：`zcode.cjs skills list --json` → `{cwd, diagnostics, skills:[{name,
  description,…}…]}` 全量机器可读；`commands list --json` → 本仓
  `totalDiscovered: 0`（自定义 slash commands 与 skills 是两个体系）。

## `--prompt` 权限模式（票 05 已实测，此处引用）

- 0.18.0：`-p` 缺省 yolo；显式 `--mode guarded` 也不拦（rm 项目外/写 /tmp 均
  permissionWaitMs:0）——samples/05 实验①。
- 开源仓 HEAD：headless deny broker（ask 即同步 deny 不挂起）。
- **resume 语义（源码）**：`-p` 恒以 mode 作 modeOverride 压过会话存储的模式
  （create-app.ts:716-718、resume.ts:232 `modeOverride ?? restoredMode ?? session.permission?.mode`）
  ——手机续推回合一律 yolo，与 05 票「手机回合永不 blocked」互为因果。

## 产品结论（手机发命令/命令面板）

1. **Claude 侧零改动可用**：hc terminal.send=真键入+提交，`/命令` 走 REPL 原生
   A 展开；未知命令 REPL 拒绝（错误即反馈，形状友好）。
2. **ZCode 侧需发送侧轻改写**：`/name` 裸发会被白名单拦——等价姿势是
   `/skill name <task>`（command center 改写为显式 Skill 调用）或 `$name`
   点名（模型自行调 Skill）。手机发送侧对 zcode 会话把 `/name <args>` 改写成
   `/skill name <args>` 即与 Claude 侧体验对齐；不改写也可用 `$name` 直发。
3. **命令面板清单源**：ZCode=`skills list --json`（官方接口）；Claude=扫
   `~/.claude/skills/` 与项目 `.claude/skills/`（无清单 CLI）。
4. **发送侧过滤**：ZCode local-only 命令（/mode /model /resume /mcp /new /fork
   /rewind…）透传给模型只会得到一句解释——面板应置灰或标注「仅桌面」。
   Claude 侧未知命令 REPL 自拒，无需过滤。
5. mention 前缀（@ 文件 / # 会话 / $ skill）产物是 markdown 文本，纯文本注入
   即等价（源码实锤 + $ 实测），面板做 @/# 补全时产物按
   `mentionMarkdown.ts` 形状拼即可。
