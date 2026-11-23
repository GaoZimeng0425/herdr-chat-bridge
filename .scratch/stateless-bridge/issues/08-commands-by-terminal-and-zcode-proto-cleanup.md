# 08: 命令面板按终端推导 workspace，清理 zcode 的 proto 残留

**What to build:** 命令面板列出的是该终端所在项目的 skill，服务端不再接受客户端传来的任意路径；proto 和三端去掉 zcode 移除后遗留的字段和界面分支（spec「列表与连接」）。

**Blocked by:** None (can start immediately)

**Status:** done（merge 0772d6b；真机验收待手机重连 adb）

- [x] ListCommandsRequest 改为传 terminal；服务端用该终端的 cwd 扫描，未知终端返回 NOT_FOUND；缓存键为工作目录，条目数有上限
- [x] proto 删除 Source 枚举、ListCommandsRequest 的 source 字段、服务端从不赋值的 durationMs 和 providerExecuted（字段号 reserved）；kit 侧去掉 CatalogSource 这一维
- [x] Android 删除依赖上述字段的分支（"已思考 Ns"、MCP 标签）和"按会话 source"一类过时注释；iOS 删除 zcode 注释和空分支
- [x] proto、生成码、Android、iOS 同一个 commit
- [x] 测试：ListCommands 按 terminal 返回该终端 cwd 下的 skill；未知终端 NOT_FOUND
- [x] swift test、Android testDebugUnitTest 全绿；Android 截图测试如有变化按 DESIGN.md 更新
- [ ] 真机验收：用户的 Android 手机常连本机（adb 可见），需要时用 adb 装 debug APK、截屏、操作界面来验收；不要替用户在手机上做确认以外的操作。

## 完成记录（2026-11-23）

- merge `0772d6b`（e08f6aa + 7f98ec8）。proto：ListCommandsRequest `terminal = 3`，1/2 号 reserved；删 Source 枚举；`Reasoning.duration_ms`(2)、`ToolCall.provider_executed`(5) reserved。
- 服务端：CommandsService 从 agent 表 snapshot 查终端 cwd（未知终端 NOT_FOUND，cwd 空=仅用户级）；CommandCatalog 缓存键=工作目录、上限 32（超限挤最早写入）。查 agent 用 snapshot 而非扩 AgentSource 协议——避开并行 02 票改同一协议。
- 验证：swift test 134/134；Android testDebugUnitTest 全绿（ThinkingCard/ToolCluster 两张基线按预期重录：去「Ns」与 MCP 签）；mac / iOS xcodebuild 编译通过。
- 真机：APK 已构建（`android/app/build/outputs/apk/debug/app-debug.apk`），但手机未出现在 adb 列表，未装机。**旧 APK 与新 bridge 不兼容 ListCommands**（旧客户端发 workspace_path → 服务端读不到 terminal → NOT_FOUND，面板显示失败可重试），装新 APK 即恢复。
