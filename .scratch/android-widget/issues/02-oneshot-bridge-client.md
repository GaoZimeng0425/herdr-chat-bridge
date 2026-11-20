# 02 一次性 bridge 客户端（短连接拉取）

Status: done（2026-11-20，feature/android-widget；四条路径测试全绿）

Widget 数据通路 2 的取数层：一条活做完就断的 WS，供刷新按钮/Worker 调用。

## What

`android/app/src/main/kotlin/dev/local/herdrchat/net/OneShotBridge.kt`：

```kotlin
suspend fun fetchAgents(url: String, token: String, timeoutMs: Long = 10_000): Result<List<Agent>>
```

- 时序（protocol.md 客户端契约的短连接形态）：connect → 首帧 `auth` →
  `auth.ok` 后发 `agents.list` → 收到 `Agents` 帧 → **主动 close，resolve**。
- 帧编解码复用 `Frame.kt`；与 `BridgeClient` 不共享任何连接/重试状态
  （BridgeClient 长连接模型不动）。
- 失败即 `Result.failure`：错 token 被 4401 关闭、连接失败、超时、收到 `Agents` 前连接断。
- **任何路径都要 close/disconnect**（okhttp `WebSocket.cancel()` 兜底），不留悬挂连接；
  协程取消同样要收拾连接（suspendCancellableCoroutine 的 invokeOnCancellation）。
- 实现：okhttp WS listener + CompletableDeferred（或 suspendCancellableCoroutine），不引新依赖。

## Tests（TDD）

`app/src/test/.../net/OneShotBridgeTest.kt`，`testImplementation` 加 `mockwebserver`
（okhttp 4.12 配套 `com.squareup.okhttp3:mockwebserver:4.12.0`，与现有 okhttp 同版本）：

- happy path：假 server 回 `auth.ok` → 被发 `agents.list` → 回 `Agents` 帧 → resolve 且客户端已 close。
- 错 token：server 回 close 4401 → failure 不抛。
- 超时：server 收 `auth` 后闭嘴 → timeoutMs 后 failure，连接被 cancel。
- `Agents` 前断连 → failure。

（超时用例用小 timeoutMs，如 200ms，测试不拖慢。）

## Out of scope

- 写 DataStore / 更新 widget（03 串）。
- bridge 侧任何改动。

## Done when

`testDebugUnitTest` 绿，四条失败路径都有覆盖且无悬挂连接（测试进程能正常退出）。
