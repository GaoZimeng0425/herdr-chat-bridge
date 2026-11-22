# 样例 05：权限/答话等待的可观测信号与代答死路（票 05 mini-spike）

> 2026-11-22 实测，ZCode.app 3.19.1 / zcode.cjs 0.18.0，Desktop 常驻登录中。
> 自建会话 = /private/tmp/zcode-perm-spike/proj（四 env 配方见 samples/01；
> /private/tmp 重启即失，复现按本文命令重建）。源码引证 = 开源仓
> ~/Documents/Learn/macos/ZCode（HEAD 与 0.18.0 有版本差，见结论①）。

## ① headless `-p` 从不弹权限（手机自驱回合永不 blocked）

```bash
cd /private/tmp/zcode-perm-spike/proj
export ZCODE_CREDENTIALS_FILE=/tmp/zcode-spike/credentials-env.json \
       ZCODE_CREDENTIAL_SECRET='…' \
       ZCODE_BUILTIN_PROVIDER_CONFIG_FILE=/tmp/zcode-spike/builtin-real.json \
       ZCODE_PERSONAL_PROVIDER_CONFIG_FILE=/tmp/zcode-spike/personal-start-flash.json
node /Applications/ZCode.app/Contents/Resources/glm/zcode.cjs --mode guarded \
  --output-format stream-json -p "Use the Bash tool to run exactly: rm -f /tmp/perm-spike-victim.txt"
```

- g1（echo）/g2（rm 项目外）/g3（Write 往 /tmp）：全部直接执行，工具结果事件
  `perf.permissionWaitMs: 0`，`--mode guarded` 落了 `session.permission` 与
  `session_entry(runtime/execution_state)` 但不拦。
- 开源仓 HEAD 行为不同但殊途同归：`prompt-command.ts:249-253` 给 `-p` 固定注入
  headless deny broker（`headless-workflow.ts:13-30` 注释原文「不是挂起、不是超时」，
  ask 即同步 deny、回合继续）；DEFAULT_HEADLESS_PROMPT_MODE="yolo"（`run.ts:52`）。
  两版共同点：**没有 UI 可以等，进程不因权限卡死**。

## ② Desktop 等确认的落库信号 = tool_usage 观测镜像

```sql
-- 只读连真库（WAL 并发读安全）
sqlite3 "file:$HOME/.zcode/cli/db/db.sqlite?mode=ro" \
  "SELECT session_id, tool_name, tool_call_id, approval_status, status, started_at
   FROM tool_usage WHERE approval_status='requested' AND status='running';"
```

实测命中（2026-11-22 21:2x，两行均为 Desktop 会话、presence 活）：

```
sess_03d5…|AskUserQuestion|call_db23…|requested|running|2026-11-22 21:24:46
sess_59b3…|AskUserQuestion|call_16fd…|requested|running|2026-11-22 21:25:29
```

- 写入方（源码）：`usage-observability.ts:240-264`——PermissionRequested →
  upsert `{status:"running", approvalStatus:"requested"}`；Resolved → allowed/denied。
- **权威请求体（options/input 全量）只在宿主进程内存**
  （`MEMORY_ONLY_EVENT_TYPES` 含 PermissionRequested/Resolved/Denied，
  transcript-hydration.ts:669-688「durable transcript 从不合成」）——镜像只有
  session/turn/tool_call/tool_name/时间戳，卡片内容需另取等待期 part。
- 等待期 part 已落库（AskUserQuestion 实测；部分工具等到收尾才写）：

```sql
SELECT data FROM part WHERE session_id='<sid>'
  AND json_extract(data,'$.callID')='<tool_call_id>';
-- 命中：state.input.questions[]（question/options[].label 全量文本）
```

- 僵尸行：runtime 死于等待 → resolution 永不落笔，requested 行永存——消费侧必须
  用 presence 活性（`session_runtime_presence` 按 pid 探活）过滤。
- 其余排查过的信号源全空：part 无 pending 态（并行双工具自体实验：12s 在途调用
  mid-flight 不可见）、session_entry 常规审批零记录（本机 build 会话上百次过审仅
  3 条 entry）、turn_usage 只有终态行、rollout=模型 I/O、permission/local_setting=
  项目模式配置、Electron 应用存储无对话框状态。

## ③ 代答三路全死（源码实锤）

1. **app-server `interaction/requestPermission`**：反向 RPC 只发给**单一
   messageSink**（`server.ts:1126-1140`，无客户端即 `-32020 noClientAttached`）——
   外部进程无法旁挂 Desktop 已有的 app-server（Desktop 经 stdio 子进程拉起，
   `zcodeAgentProcessManager.ts:386-476`）；自建 app-server 又撞账号墙（samples/01）。
2. **写 permission/local_setting 规则 ≠ 放行已弹请求**：请求时加载一次 ruleset
   （`permission-flow.ts:147-161`），存储层无 watcher，「始终允许」落库发生在应答
   **之后**（:390-398）；reannounce 只是传输层重发同一反向 RPC（server.ts:1200-1222）。
3. **`-p` 输入**：排队语义（samples/04）——冻结回合后面的输入永远轮不到。
   剩余理论路径 = Accessibility 自动化点 Desktop 对话框：TCC 授权 + 脆弱 + 超
   spec 范围，否决。

## 打码说明

- 会话 id/tool_call_id 截短；凭据/密钥零落档；g1–g3 的 stream-json 原始输出在
  /private/tmp/zcode-perm-spike/（易失），关键事件形状已内联上文。
