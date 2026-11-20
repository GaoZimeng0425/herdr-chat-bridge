# 05: mac app 收编——单进程 Swift，多进程体系下线

**What to build:** HerdrBridgeKit 内嵌进菜单栏 app：服务端随 app 启动、菜单启停、日志入口保留。删除 BridgeProcess 崩溃自愈、`--status-json` IPC、bridge-bin 嵌入与单独签名；构建链只剩 xcodebuild（build.sh 砍掉 bun compile 步骤）。崩溃面从「壳+子进程」缩到单进程。

**Blocked by:** 02, 03, 04

**Status:** ready-for-agent

- [ ] open .app → gRPC 端口在 Tailscale IP 上可被外部客户端连上（token 鉴权照常）
- [ ] 菜单栏启停生效；日志可打开且实时
- [ ] 无 bridge-bin 子进程（活动监视器验证单进程）
- [ ] 状态图标语义保留（hc 连接状态反映在菜单栏）
- [ ] build.sh 不再有 bun 步骤；重跑构建部署一键通过
- [ ] keepalive 参数生效：黑洞客户端连接在两个周期内被服务端清除（移植心跳判死测试到新服务端）
- [ ] min ping time 显式放宽：客户端 15s keepalive 长挂机不触发 GOAWAY/断连 churn（2026-11-21 调研，见 spec Further Notes）
- [ ] max message size 服务端显式配置：默认 ~4MB 收方向，长会话全量快照可超（>4MB 消息可传）
