# 07: 先监听再连 hc，回传真实版本

**What to build:** Mac 在线但 hc 没起来时，手机能连上 bridge 并提示"hc 未连接"，用户知道该去检查 Herdr 而不是网络；设置页显示真实的 bridge 和 hc 版本（spec「列表与连接」）。

**Blocked by:** None (can start immediately)

**Status:** done

- [x] mac app 启动时 gRPC 服务端先开始监听，hc 在后台连接和重连，不再等首个 hc 快照
- [x] hc 未连接期间，Watch 流和现有的 hc 状态字段让两端显示"hc 未连接"（确认两端现有呈现即可，缺了补上）
- [x] 回传真实 bridge 版本（取 app bundle 版本）和 hc 版本（取 hello 握手结果），不再恒为 dev / 空
- [x] 测试：hc 不可用时服务端仍可接受连接并返回 hc 未连接状态
- [x] swift test 全绿；mac/build.sh 构建；把 hc server 停掉再启动，手机上状态随之变化
- [x] 真机验收：用户的 Android 手机常连本机（adb 可见），需要时用 adb 装 debug APK、截屏、操作界面来验收；不要替用户在手机上做确认以外的操作。

## 实施记录（2026-11-23）

- **proto**：原有契约里**没有** hc 状态字段（两端也不读鉴权 metadata 里的版本），按「缺了补上」新增
  `AgentEvent.status = 4`（`BridgeStatus{hc_connected, bridge_version, hc_version}`）：Watch 首条快照后
  紧跟一条，hc 连上/断开各推一条。additive，旧客户端未知 oneof 分支跳过。
- **kit**：`HcClient.launch()` / `HcAgentSource.launch()` 非阻塞（同步在 actor 内登记 running 与监督任务，
  stop 一定收得到）；`start()` 保留「等首快照」语义供测试。`AgentSource.bridgeStatus()`。
- **mac**：先 `BridgeServer.start` 再 `agents.launch()`；bridge 版本取 bundle（0.2.0），鉴权 metadata
  `x-bridge-version/x-hc-version` 也接上真值（VersionBox）。
- **两端**：`connIndicator(state, status)` 纯函数双端镜像——bridge Ready 且 hc_connected=false →
  「hc 未连接」（warn）；status 未到不误报。Inbox 头部胶囊 + 空态文案 + 设置页状态行/版本行。
- **测试**：`ListenFirstTests`（hc 必死命令下 Watch 仍得 snapshot + hc 未连 status；fake hc 的 hello 版本
  回传；hc 掉线推 down status）、Loopback 契约「第二条=status」、两端 ConnIndicator/ProtoMapping/ChatStore。
- **真机**：设置页显示 `bridge 0.2.0 · hc 0.1.22`；hc 验收经用户拍板改为**只断 bridge 的 hc**（临时
  config.json 把 hcCommand 指向不存在路径并重启 app）——`hc server stop` 会停放所有 Herdr 终端里的程序
  （含并行 tab）。bridge 照样监听 7790，手机头部/设置/空态显示「hc 未连接」、版本 `hc —`；删配置重启后
  hc 重新订阅。流内 down→up 迁移由自动化测试覆盖（手机被用户占用，未再操作）。
- **已知既有 flake（非本票）**：`HcClientTests` 的 `subprocessDeathRestartsWithBackoff` /
  `hcStateGoesUpDownUp` 用固定 700ms 睡眠断言，多 tab 并行编译负载下 main 上 5/5 红、本分支 5/5 绿——
  应改 `awaitUntil`，另开票。
