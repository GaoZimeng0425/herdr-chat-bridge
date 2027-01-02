# 01: 模型和 effort 的当前值实时准确

**What to build:** 新会话一启动、还没发第一句时，手机的状态行和会话卡片就显示真实的模型和 effort；在 Mac 终端里换模型，手机立刻跟着变，
不用等下一条回复。本票只管「显示得对」，还不能从手机切。

来源：`.scratch/model-effort-picker/spec.md`（实测结论、「当前值」）。

**Blocked by:** None (can start immediately)

**Touches:** Mods（新增 `SessionStart`、`PostModelSwitch` 两个事件的上报，版本号）；上报格式与实时会话台；会话卡片数据里模型与 effort 的取值；
默认设置的只读读取。不改协议。

**Status:** ready-for-agent

- [ ] 新会话没有任何回复时，模型取 `SessionStart` 带的值，effort 取默认设置里该模型存过的档位；没存过时用 Claude 给该模型的默认档
      （实测：Sonnet 5.6、Haiku 5.5、Fable 5.2 是 medium，不跟随顶层 `effortLevel`）；都取不到就留空，不编
- [ ] `PostModelSwitch` 到达后，模型立刻更新并经现有的 Agent 更新推给所有设备，优先于从回复记录推出的值
- [ ] 之后的回复记录带来更新的值时以它为准（例如 Claude 自动换了模型）；新旧按时间判，不会被旧记录盖回去
- [ ] `/clear` 后 `SessionStart` 可能不带模型：沿用这个终端上一次已知的值
- [ ] bridge 重启后能重新拿到当前值：靠现有的报到补上，不留到下一次切换
- [ ] 在 Mac 上换 effort：空闲时从命令的输出行得到新值；回复中等下一次请求或回复
- [ ] 验证 `turn.step` 带不带实际的模型与 effort（类型定义里有，还没实测），把结论写进 Comments，04 要用
- [ ] 旧 Mods、没有 Mods、不是 Claude 的会话：行为与现在完全相同
- [ ] 测试：回环测试从上报入口打进去，看真实客户端收到的 Agent；Mods 契约测试与官方 `claude plugin validate` 通过
- [ ] 真机眼验留用户：新建会话后直接看状态行；在 Mac 上 `/model` 后看手机

## Comments

### 2027-01-02 实现记录（分支 feature/me-01-live-model）

**实测（Claude Code 2.1.358，临时探针 Mods，用后已删）**
- `turn.step` 的事件带实际的模型与 effort：`e.model` 是完整模型号（`claude-sonnet-5-6`），`e.effort` 是 `"low"` / `"medium"` 等字符串；
  键只有 `turnId / index / model / effort / messageCount`。没给 `--effort`、默认设置里没存过时，Haiku 5.5 与 Sonnet 5.6 都是 `medium`。
  返回值（`step.done`）不带模型和 effort。类型定义注明 `e.effort` 是钩子看到的值，请求发出时可能被上限压低。04 的 `max` 确认可以用它。
- **Mods 收不到 `classic.*` 事件**：`classic.SessionStart`、`classic.UserPromptSubmit` 等在调试日志里是
  `bypassed by cc-plugin-sec-default (tier user)`（内置安全插件越过 user 层）。**03 打算用的 `PreModelSwitch` 走 Mods 的 `classic.*`
  同样收不到**；但 `hooks.json` 里声明的普通命令钩子会照常执行（探针实测 `SessionStart` 命令钩子跑了），03 应走那条路并先实测 `allow` 生效。
- `$.session.model()` 返回当前模型并随切换变化；没有读 effort 的接口。
- 命令的输出行走 `command` 门，`content` 是文本块数组，文本以 `<local-command-stdout>` 开头。

**做法与票面的差别**：没有订 `SessionStart` / `PostModelSwitch`（上面的原因），改为 Mods 0.12.0 读 `$.session.model()`
（会话开始、心跳、命令行落下之后）加 `turn.step`，当前值跟着 `hello` 报（`model` / `effort`，各带看到它的时刻），变了立刻再报一声。

**验收项**
- [x] 新会话模型与 effort：模型取 `$.session.model()`；effort 取 `modelSettings` 里存过的档，没存过时只对实测过的三个模型给 `medium`，其余留空。
- [x] 换模型立刻更新并推给所有设备：靠命令行落下时重读；没留下命令行的切换最迟一个心跳（5 秒）。
- [x] 回复记录与上报按时间取新。已知：回复中途换模型时，正在生成的那条记录时间更晚，手机会短暂显示旧模型，到下一次请求为止。
- [x] `/clear` 沿用这个终端上一次的值（按终端 + 前台进程号记）。
- [x] bridge 重启靠心跳 `hello` 补上。
- [x] 换 effort：空闲时取命令输出行（只认 `Set effort level to …`；`/effort auto` 不认，等下一次请求），回复中等下一次请求或回复。
  换档那一句输出行的原文取自本机会话记录，没有在真机上走一遍「换档 → 手机」。
- [x] `turn.step` 结论见上。
- [x] 旧 Mods / 没有 Mods / 非 Claude：不带这两项时卡片与从前一样（回环测试钉住旧 Mods）。装 0.12.0 后，开着的旧会话按现有机制报「版本旧」。
- [x] 测试：`ModelFactsLoopbackTests`（上报解析入口 → 真实 gRPC 客户端的 Agent）、`ModsContractTests`、`claude plugin validate`、
  `scripts/mods-spike/model-reports-check.mjs`。手机端未改（状态行与卡片本就读 Agent 的这两项）。
- [ ] 真机眼验（留用户）：新建会话直接看状态行；在 Mac 上 `/model`、`/effort` 后看手机。
