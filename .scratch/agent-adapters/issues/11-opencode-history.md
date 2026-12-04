# 11: opencode 历史

**What to build:** 点开 opencode 会话能看到完整历史：bridge 作为 opencode 本机后台服务的客户端，启动时发现服务并认证，打开会话时把消息
分页拉全，经 opencode 词典翻成中立行。服务没开或连不上时，手机告诉你要怎么办。

来源：`.scratch/agent-adapters/spec.md`（opencode 适配器、安全）。

**Blocked by:** 10（opencode 对号插件）。

**Touches:** opencode 本机服务客户端（服务发现、认证、分页取消息、不可用状态）；opencode 词典的历史侧；opencode 适配器的历史；
HTTP 桩与 Fixtures。

**Status:** ready-for-agent

- [ ] 服务发现与认证：读本机 opencode 的服务配置取密码；密码只在内存里用，不落日志、不出现在任何上报与错误信息里；
      测试用假密码断言日志无泄漏
- [ ] 服务不可用（没开、关着共享服务、密码不对）→ 适配器状态 = 不可用，手机显示「确认 opencode 的本机服务在运行，或重新打开这条会话」；
      恢复后自动变为正常
- [ ] Fixtures 里有至少 3 条真实 opencode 会话的脱敏录制（HTTP 桩回放，含分页）；缺失时测试大声死
- [ ] 词典一致性测试加 opencode 一份：与 Claude、omp 那两份是「同一段对话」，整串相同
- [ ] 回环：打开 opencode 会话，首条整串与加载更早正确
- [ ] 长会话：上千条消息拉全的时间记在票面；超过 3 秒时在票面提出分批方案，经用户确认后再做
- [ ] 真机：点开一条真实 opencode 会话，历史与 opencode 终端里看到的一致
