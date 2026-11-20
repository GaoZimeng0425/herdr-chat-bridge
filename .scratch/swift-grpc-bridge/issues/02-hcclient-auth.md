# 02: 真实 agent 视图——HcClient 移植 + 鉴权/whois

**What to build:** 把 01 的内存假 agent 源换成真 HcClient：两条 `hc connect` 子进程（事件订阅/普通请求）各自监督——心跳 45s 判死、退避 1s→30s、重连重订阅；hc 事件形状解析（foreground data 扁平、labels 嵌套、status 不带 status_ms 等）以现有 bridge 的 hc 测试为规格逐条移植。同时接上鉴权：每 RPC `authorization` metadata 带 token，服务端拦截器校验 + `tailscale whois` 对端校验（loopback 放行、失败按权限错误拒）。

**Blocked by:** 01

**Status:** ready-for-agent

- [ ] hc 子进程监督与事件解析的移植测试全绿（假 hc 子进程脚本先例照搬）
- [ ] 错 token 被拒、无 token 被拒、loopback 放行——鉴权拦截器测试
- [ ] whois 失败/未通过按对端错误拒绝（假 tailscale 可执行文件先例照搬）
- [ ] 对真 hc 起服务端，测试客户端 Watch 流能反映真实终端的增减与状态变化
- [ ] hc 重启场景：子进程被杀后自动重连、agent 流恢复（监督语义对齐 bun 版）
