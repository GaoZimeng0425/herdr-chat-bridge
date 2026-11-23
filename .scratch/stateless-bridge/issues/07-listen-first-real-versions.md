# 07: 先监听再连 hc，回传真实版本

**What to build:** Mac 在线但 hc 没起来时，手机能连上 bridge 并提示"hc 未连接"，用户知道该去检查 Herdr 而不是网络；设置页显示真实的 bridge 和 hc 版本（spec「列表与连接」）。

**Blocked by:** None (can start immediately)

**Status:** ready-for-agent

- [ ] mac app 启动时 gRPC 服务端先开始监听，hc 在后台连接和重连，不再等首个 hc 快照
- [ ] hc 未连接期间，Watch 流和现有的 hc 状态字段让两端显示"hc 未连接"（确认两端现有呈现即可，缺了补上）
- [ ] 回传真实 bridge 版本（取 app bundle 版本）和 hc 版本（取 hello 握手结果），不再恒为 dev / 空
- [ ] 测试：hc 不可用时服务端仍可接受连接并返回 hc 未连接状态
- [ ] swift test 全绿；mac/build.sh 构建；把 hc server 停掉再启动，手机上状态随之变化
- [ ] 真机验收：用户的 Android 手机常连本机（adb 可见），需要时用 adb 装 debug APK、截屏、操作界面来验收；不要替用户在手机上做确认以外的操作。
