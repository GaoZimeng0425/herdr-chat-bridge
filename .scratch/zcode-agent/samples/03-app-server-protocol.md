# 样例 03：`zcode app-server` stdio 协议形状（Q2a）

> 2026-11-21 实测 + bundle（`zcode.cjs` 0.18.0）考古互证。协议自称 **ZCode Protocol v1**
> （`session/create` 应答里 `protocol:{name:"ZCode Protocol",version:1}`）。
> 启动：`node /Applications/ZCode.app/Contents/Resources/glm/zcode.cjs app-server`，stdin/stdout NDJSON。
> **无需 initialize 握手**，首帧可直接发请求；stdin EOF 即优雅退出（exit 0）。

## 信封

```jsonc
// 客户端 → 服务端（请求）
{"id": 1, "method": "session/list", "params": {}}
// 服务端 → 客户端（应答；成功/失败同形）
{"id": 1, "result": {"…": "…"}}
{"id": 1, "error": {"code": -32602, "message": "Invalid params — …", "data": {"name": "ZodError", "message": "…"}}}
// 通知（双向，无 id）
{"method": "session/lifecycle/changed", "params": {"…": "…"}}
// 服务端 → 客户端（反向请求！id 为 "server-N" 字符串）
{"id": "server-1", "method": "session/requestRuntimePreferences", "params": {"sessionId": "sess_…", "scope": "runtime-materialization"}}
```

错误码实测：`-32602` 参数错（zod 细节在 data）、`-32603` 内部错（带 stack）、`-32004` runtimeNotReady /
Session is not active、`-32022` 客户端应答超时、`-32031` modelUnavailable。错误应答是最好的 schema 预言机。

## 方法表（bundle `so`/`iPs` 注册表 + 实测）

**客户端 → 服务端**（`session/` 系全部实测可达）：

| 方法 | 说明 / params 要点 |
|---|---|
| `session/list` | `{}` → `{sessions:[{sessionId, sessionKind, status, mode, title, titleSource, createdAt, updatedAt, traceId, workspace:{workspaceKey, workspacePath}}]}`（与 Desktop 共库，全量） |
| `session/create` | `{workspace:{workspacePath, workspaceKey}}`（都必填）→ 先发 lifecycle 通知 + 反向请求偏好，成功后应答 `{messages, projection, protocol, runtime:{eventSeq,…}, session:{…}}` |
| `session/resume` | `{sessionId, workspace?}` |
| `session/subscribe` | `{sessionId, deliveryKind:"desktop-continuous"\|"web-remote-replayable"}` → `{eventSeq, events:[…]}`；**要求 runtime ready**，否则 -32004（先 `session/lifecycle/ensureReady`） |
| `session/send` | `{sessionId, content: string, modelSelection?{providerId, modelId, options?{reasoningLevel}}, mode?, …}`（strict，字段名是 `content` 不是 `text`） |
| `session/stop` | 打断当前回合（未单测，注册表存在） |
| `session/lifecycle/getState` / `ensureReady` / `stop` / `restart` | `{sessionId}`；状态机 `unloaded→starting→ready→stopping`（通知见下） |
| `session/messages` / `session/events` / `session/read` / `session/debug` | 读消息/事件（`session/events` 采过：按 eventSeq 回放） |
| `session/setModel` / `setThoughtLevel` / `setMode` / `compact` / `fork` / `goal` / `close` / `cancelBackgroundTask` / `subagents` / `releaseUnderDirectory` | 注册表在册，未逐一单测 |
| `provider/refreshRegistry` | `{reason}` → `{refreshed:true}`（实测通，但不给注册表添账号 provider） |
| `provider/updateAccountConfig` | `{revision, basedOnZCodeBuiltinRevision, providers:{id:{providerId, config:{group, access, api, builtinModelIds}}}, states:{id:{availability, entitled, current}}}`——**CLI 宿主下无应答**（Desktop 专属接线） |
| `provider/testModelConnectivity` | `{workspace, selection}` |
| `workspace/updateInteractionPreferences` 等 `workspace/*` | 偏好/杂项 |
| `appControl/listProjects` `listSessions` `readSession` `createSession` `forkSession` `sendToSession` `waitSessions` `interruptSession` `renameSession` `openSession` `setSessionArchived` `setSessionPinned` `appControl/cancel` | app 控制面（未单测；`UN(name)` 工厂拼 `appControl/<name>`） |
| `runtime/capabilities` | `{}` → 能力旗标 map（实测：sessionLifecycleWorkspace / sessionWorkspaceRouting / worktreeCwd…） |

**服务端 → 客户端（反向请求，必须应答否则 15s 超时）**：

| 方法 | params | 应答 |
|---|---|---|
| `session/requestRuntimePreferences` | `{sessionId, scope:"runtime-materialization"}` | 桌面偏好子集，**strict**；实测最小合法 `{nativeSearchEnhancementsEnabled:true}`（唯一必填）；全量 setting.json 会被拒（unrecognized_keys） |
| `interaction/requestCredentialCipher` | `{requestId, operation:"encrypt"\|"decrypt", value}` | `{requestId, result:{ok:true,value}\|{ok:false,error:{code,message}}}`；os/env 两方案见样例 01 |
| `interaction/requestOfficialMcpAuthHeaders` | `{mcpKey, pluginId, requestId, targetOrigin, workspace}` | 空 `{}` 可容忍（只是官方 MCP 鉴权拿不到） |
| `interaction/requestProviderRuntimeHeaders` / `interaction/requestPermission` / `interaction/requestUserInput` | 模型 API 鉴权头/权限/用户输入（未在本实验触发） | — |
| `mcp/ui*`、`workspace/hooks/trustGrant`、`workspace/mcp/trust` 等 | MCP UI 桥/信任授予 | 见 bundle `iPs` 注册表 |

**通知（服务端 → 客户端）**：

| method | 时机 / payload 要点 |
|---|---|
| `startup/storageState` | 启动即发（storage 检查流水，可忽略） |
| `session/lifecycle/changed` | `{sessionId, state: unloaded\|starting\|ready\|stopping, generation, revision, lastError:{operation, code, message}\|null}` |
| `session/event` | 订阅后的事件流（`{eventId, deliveryKind, payload, type, seq…}`，delta 有批量 flush 逻辑） |
| `process/resourceSample` | 周期资源采样（~60s） |
| `process/mcpTelemetry` | MCP 进程启停 |

## create→send 全链路实测时序（摘录，id/内容打码）

```jsonc
> {"id":1,"method":"session/create","params":{"workspace":{"workspacePath":"/tmp/…","workspaceKey":"/tmp/…"}}}
< {"method":"session/lifecycle/changed","params":{"sessionId":"sess_…","state":"starting","generation":1,"revision":1,"lastError":null}}
< {"id":"server-1","method":"session/requestRuntimePreferences","params":{"sessionId":"sess_…","scope":"runtime-materialization"}}
> {"id":"server-1","result":{"nativeSearchEnhancementsEnabled":true}}
< {"method":"session/lifecycle/changed","params":{"sessionId":"sess_…","state":"ready","generation":1,"revision":2,"lastError":null}}
< {"id":1,"result":{"messages":[],"projection":{"activeToolCalls":[],"backgroundJobs":[],"contextUsed":0,"contextWindow":200000,"mode":"build","pendingPermissions":[],"sessionId":"unknown","status":"idle","target":null,"totalTokenCount":0,"turnCount":0},"protocol":{"name":"ZCode Protocol","version":1},"runtime":{"eventSeq":0,"pendingRequestIds":[],"goalVerifications":[],"goalVerificationTimeline":[],"stateRevision":0},"session":{"createdAt":…,"mode":"build","traceId":"…","sessionId":"sess_…","sessionKind":"interactive",…}}}
> {"id":3,"method":"session/subscribe","params":{"sessionId":"sess_…","deliveryKind":"desktop-continuous"}}
< {"id":3,"result":{"eventSeq":0,"events":[],"sessionId":"sess_…"}}
> {"id":4,"method":"session/send","params":{"sessionId":"sess_…","content":"<提示>","modelSelection":{"providerId":"account:…","modelId":"GLM-5.3"}}}
< {"id":4,"error":{"code":-32031,"data":{"code":"ZCODE_RUNTIME_MODEL_UNAVAILABLE","reasonCode":"modelUnavailable",…},"message":"Provider Registry 中不存在 Model: account:…/GLM-5.3"}}
```

## 已知限制（对 provider 实现的直接影响）

- **账号模型在 CLI 宿主下不可用**（fail-closed 账号源，详见样例 01）——app-server 路线当前只能服务
  API-key 型 provider；对 Coding Plan 账号，写路径必须走 `-p`（样例 02）。
- 会话生命周期由 `session/lifecycle/*` + `requestRuntimePreferences` 反向请求驱动，
  provider 必须实现：偏好应答、cipher 应答（os 方案）、lifecycle 状态机跟踪。
- `session/list`/`session/read` 等读面与 Desktop 共库，读路径仍以 SQLite 直读为准（spec 既有决策）。
