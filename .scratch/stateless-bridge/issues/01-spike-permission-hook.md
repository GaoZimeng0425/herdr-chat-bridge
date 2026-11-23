# 01: spike：PermissionRequest hook 实测

**What to build:** 在本机真实的 Claude Code 上回答确认流程设计依赖的几个事实，结论写回本工单，选定"阻塞式"或"通知式"实现（spec「确认流程」一节）。这是 throwaway spike，不进主线代码。

**Blocked by:** None (can start immediately)

**Status:** done（2026-11-23，结论：阻塞式）

- [x] 记录本机 Claude Code 版本
- [x] 在一个**非 bypass 权限模式**的临时 Claude 会话里（建议开在 Herdr 终端，用 `hc read` 看屏幕）装一个只写日志的阻塞 PermissionRequest hook，触发一次工具权限请求，回答：hook 挂起期间终端里的权限框是否**同时**显示
- [x] 在电脑上直接作答时，挂着的 hook 进程和它的连接发生了什么（被杀 / 收到信号 / 继续挂着）；jsonl 里 tool_result 何时出现
- [x] hook 返回 allow / deny 的 decision 实际格式（对照 botbus-io/botbus-protocol 的 ClaudeHooks 中 2.1.273 的格式）
- [x] 触发一次 AskUserQuestion：用 `updatedInput` 带原入参加 `answers` 回答是否生效；多选与自由文本的格式
- [x] 装上 hook 之后，**已经在运行**的 Claude 会话是否立即生效
- [x] hook 脚本连不上端点时（端口关闭），Claude 是否立即回落到终端弹框
- [x] 从 jsonl 末尾按块往前读，遇到超大单行（base64 图片 / 长工具结果）时能否稳定切到消息边界（拿本机真实大会话文件试）
- [x] 结论：阻塞式 or 通知式，写在本文件 `## Answer` 下；如果硬约束"终端提问框同时显示"两种方式都满足不了，停下来找用户
- [x] 实验完把 settings.json 恢复原样（先备份）

## Answer

**结论：采用阻塞式。** 硬约束「终端提问框同时显示」在阻塞式下天然满足，不需要通知式的按键注入。

实测环境：Claude Code **2.1.330**，hc 读屏；临时目录项目级 `.claude/settings.json` 装 PermissionRequest hook（Python 脚本，只写日志，轮询控制文件决定何时吐 decision），Claude 用 `--setting-sources project,local --permission-mode default` 起，隔离用户级配置（全局 `~/.claude/settings.json` 未动；它里面已有 NemoNotch、Orca 两个 PermissionRequest hook，正式安装时会与之并存，见末尾）。

### 1. 挂起期间终端框是否同时显示：**是**
- hook 阻塞期间，终端照常显示 `Do you want to proceed?` 权限框和 AskUserQuestion 选择框。hc 状态为 `blocked`，kind 分别是 `permission`、`question`，msg 为 `approve Bash: touch a1.txt` 这类文字。
- hook 先给出 decision 时，终端框**自动撤掉**，屏幕显示 `Allowed by PermissionRequest hook` 或 `Denied by PermissionRequest hook`。

### 2. 在电脑上直接作答时 hook 发生了什么
- **hook 不会被杀，也收不到信号**，会一直挂着（实测挂了 260s）。stdin/stdout 仍连着 Claude，直到自身超时，或 Claude 进程退出（退出时收到 SIGTERM）。
- 挂着期间**下一个权限请求照常触发新的 hook 进程**，互不阻塞。
- 这个已作废的 hook 迟到再写 decision（试过 `deny`+`interrupt:true`），**会被 Claude 静默忽略，没有副作用**。所以 bridge 晚了回写也不会误答下一个确认框，但仍应主动结束这条连接。
- tool_result 在终端作答后约 **0.5s** 写进 jsonl。
- **打断（Esc）时**，挂起的 hook **立即收到 SIGTERM**，进程退出，bridge 侧表现为连接被关闭。
- 推论：bridge 判定「已在别处作答」**不能指望 hook 连接关闭**，要靠 jsonl 出现 tool_result 或 hc 状态离开 blocked。判定后 bridge 回一个空响应（不给 decision）让 hook 退出即可。spec「结束信号」一节已列这两条，确认它们是电脑作答场景下的**主信号**。

### 3. decision 格式（2.1.330 实测生效）
```json
{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}
{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"手机端拒绝"}}}
```
- deny 的 `message` 原样变成 tool_result 的错误文本（`Error: 手机端拒绝`），Claude 会读到。另有 `interrupt: true` 可用来停掉 Claude（未单独测）。
- 负载字段：`session_id, transcript_path, cwd, prompt_id, permission_mode, effort, hook_event_name, tool_name, tool_input, permission_suggestions, scratchpad_dir`。**没有 `tool_use_id`。**
  - 关联 tool_result 的方法：hook 触发前 130–230ms，jsonl 已写入该 tool_use 的 assistant 记录。bridge 取 transcript 中最后一个尚无 tool_result、且 `name` 与 `input` 跟负载一致的 tool_use，拿它的 id 作为关联键。
- `permission_suggestions` 里有 `addDirectories`、`setMode(acceptEdits)` 之类的建议，可以对应「Yes, and always allow…」选项；本 spec 不用。

### 4. AskUserQuestion：`updatedInput` 加 `answers` **生效**
- 负载 `tool_input.questions[]`：`{question, header, options:[{label, description}], multiSelect}`。
- 作答方式：`decision: {behavior:"allow", updatedInput: <原 tool_input> + {answers: {"<问题原文>": "<答案>"}}}`。
  - 单选：`"绿"`。
  - 多选：labels 用 `", "` 连接，例如 `"苹果, 橙子"`，Claude 那边确认收到 `苹果, 橙子`。
  - 自由文本：直接把文字作为值，例如 `"都不要，吃饺子"`，Claude 原样收到。
- tool_result 文本为 `Your questions have been answered: "选哪种颜色？"="绿", ...`。`toolUseResult` 里带完整的 questions 和 answers。

### 5. 已运行会话是否立即生效：**是**
Claude 已经启动后再写入项目级 settings.json 的 hook，下一次权限请求就会触发，**不用重启**。

### 6. 端点关闭时的回落：**立即**
脚本连 127.0.0.1 上已关闭的端口：26ms 后 ConnectionRefused，`exit 0`，不给 decision。终端照常弹框，作答后命令正常执行。

### 7. 从 jsonl 末尾往前读的边界
用本机最大的三个真实会话测试（114MB/17987 行、单行最长 1.9MB；96MB/1.29MB；81MB）：64KB 块往前读，跨块拼接不完整的行头。
- 所有行逐字节与正向读取一致，游标全部落在行首；从末尾一路翻到文件头，页数和消息数完整。
- 首页（50 条）耗时 41–232ms。
- 实现注意：
  1. 跨块用 `chunk + buf` 拼接，遇到 MB 级单行会退化成平方复杂度（全量倒扫要 3–4s），实现时改用块列表，找到换行再拼。
  2. **同一 message.id 的记录不一定连续**：并行工具调用的形态是 `assistant A → user(tool_result) → assistant A`，中间还可能夹着 `attachment` 和 `isMeta` 的 user 记录（图片元信息）。分组时把「只含 tool_result 的 user 记录」「isMeta 的 user 记录」和非 user/assistant 记录都排除在「消息」之外，6 个大文件里还剩 7 处不连续，全部来自 isMeta 记录夹在中间；按上面规则一起排除后归零。分页切点只能放在一个消息组的首条记录上，否则一个组会被拆到两页。

### 对后续工单的影响
- 阻塞式 hook 默认超时设 1800s 可行（已实测 hook 配置 `"timeout": 1800` 被接受）。
- 与全局配置里已有的 NemoNotch、Orca PermissionRequest hook 并存时的竞态**未测**（为了不影响用户其他会话，实验隔离了用户级配置）。正式安装前要确认：它们都是即时返回、不给 decision（从脚本看是 `exit 0`/`{}`），预期不冲突。
- 清理：临时目录和实验终端已删除；全局配置从未修改，所以没有可恢复的项。
