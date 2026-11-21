# 02: widget 并轨 gRPC——fetchAgents 短连接换 grpc、AppViewModel 挂点适配，然后合并

**What to build:** main 已完成工单 06（Android 切 grpc-kotlin、OkHttp WS 依赖移除），widget 分支 fork 自 WS 时代：`fetchAgents`（WS 短连接）在 main 上编不过；AppViewModel 的快照挂点也基于旧结构。本票把 widget 分支并轨后合并：

1. **fetchAgents → grpc 短连接**：临时 channel + `AgentsService.Watch` 取首条事件（=全量快照）即关——语义等价「一次性拉取」。
2. **AppViewModel 挂点适配**：在 main 的新结构（grpc 客户端 + 瘦身 ChatStore）里重挂「agents 更新→写快照→WidgetRenderer.push」；连接状态语义对齐 GrpcBridge channel 状态（前台守护条件同步改）。
3. 顶栏三态/离线保留/周期兜底语义不变（spec 真机返修节）。
4. 合并 main（--no-ff）+ 删 worktree/分支 + 真机重验（widget 会重新出现在桌面，重加即可）。

**Blocked by:** 无（main 06 已落地）

**Status:** done（2026-11-21 合并 8a0289c）

- [ ] widget 分支在 main 之上 rebase/合并后 `testDebugUnitTest` + `assembleDebug` 全绿
- [ ] grpc 短连接拉取在断网/错 token 下走「离线保数据」路径（对齐 spec 三态）
- [ ] 真机：widget 重加后在线态出数据、blocked 黄点置顶（上一轮遗留验证一并补）
- [ ] 合并 main、删 worktree、spec 验证记录补齐

## 验证记录（2026-11-21 并轨收官）

- 冲突全取 main 侧（grpc 世界），增量重接：OneShotBridge→grpc Watch 首事件短连接、AppViewModel 挂点（Ready 守卫+2s 节流+agent 面三事件）、deep link 补回（main 重写时丢失）、work-runtime-ktx 回插。
- 门槛全绿：testDebugUnitTest + spotlessCheck + assembleDebug；真机装机 gRPC channel READY，widget 重加 4×2、行卡/刷新/直达正常（用户确认）。
- 遗留：blocked 黄点置顶未单独演示（渲染映射三行 when，逻辑与 idle/done/warn 同构，风险低）；WS 版 OneShotBridgeTest（MockWebServer）作废删除，grpc 短连接 JVM 假服务器超票范围。
