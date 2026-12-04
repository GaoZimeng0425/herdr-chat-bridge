# 10: opencode 对号插件

**What to build:** Mac app 自动装一个很小的 opencode 界面插件，装上即生效、不用重启会话；它只做一件事：报「这个终端里现在是哪条会话」，
切换会话时再报。bridge 的 opencode 适配器据此对号，空闲的 opencode 会话也对得上。

来源：`.scratch/agent-adapters/spec.md`（opencode 适配器的对号）。

**Blocked by:** 09（omp 提问）——安装器、上报入口分流、适配器登记处都是 omp 那几张立起来的，且用户定了先 omp 后 opencode。

**Touches:** opencode 界面插件源码；安装器（复用 omp 探头那一套）；上报入口分流；opencode 适配器的对号。

**Status:** ready-for-agent

- [ ] 插件装在 opencode 界面插件的发现位置（子目录）；卸载对称；不写 opencode 的配置
- [ ] 上报带：agent 种类、插件版本、opencode 版本、终端号、进程号、会话号；新建、恢复、切标签时再报
- [ ] 实验先行：确认插件在每次切换会话时都能拿到新的会话号（结果写在票面）
- [ ] 空闲的 opencode 会话也能对上号（本票的核心场景）；hc 状态里带的会话号只作核对，不一致时记日志、以插件为准
- [ ] 没报到 → 手机显示 opencode 的提示；一报到自动重开（此票之后内容在 11 起才有，可见结果是提示消失）
- [ ] 热重载：装上或升级插件后，已开着的 opencode 会话不用重启就报到
- [ ] opencode 升级后插件仍被加载；失效时把版本与现象记在票面
- [ ] 回环用例 + 真机：对着现在那条空闲的 opencode 会话，手机上从提示变为可打开
