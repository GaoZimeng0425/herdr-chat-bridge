# 08: 命令面板按终端推导 workspace，清理 zcode 的 proto 残留

**What to build:** 命令面板列出的是该终端所在项目的 skill，服务端不再接受客户端传来的任意路径；proto 和三端去掉 zcode 移除后遗留的字段和界面分支（spec「列表与连接」）。

**Blocked by:** None (can start immediately)

**Status:** ready-for-agent

- [ ] ListCommandsRequest 改为传 terminal；服务端用该终端的 cwd 扫描，未知终端返回 NOT_FOUND；缓存键为工作目录，条目数有上限
- [ ] proto 删除 Source 枚举、ListCommandsRequest 的 source 字段、服务端从不赋值的 durationMs 和 providerExecuted（字段号 reserved）；kit 侧去掉 CatalogSource 这一维
- [ ] Android 删除依赖上述字段的分支（"已思考 Ns"、MCP 标签）和"按会话 source"一类过时注释；iOS 删除 zcode 注释和空分支
- [ ] proto、生成码、Android、iOS 同一个 commit
- [ ] 测试：ListCommands 按 terminal 返回该终端 cwd 下的 skill；未知终端 NOT_FOUND
- [ ] swift test、Android testDebugUnitTest 全绿；Android 截图测试如有变化按 DESIGN.md 更新
- [ ] 真机验收：用户的 Android 手机常连本机（adb 可见），需要时用 adb 装 debug APK、截屏、操作界面来验收；不要替用户在手机上做确认以外的操作。
