# 01: 模型和 effort 的当前值实时准确

**What to build:** 新会话一启动、还没发第一句时，手机的状态行和会话卡片就显示真实的模型和 effort；在 Mac 终端里换模型，手机立刻跟着变，
不用等下一条回复。本票只管「显示得对」，还不能从手机切。

来源：`.scratch/model-effort-picker/spec.md`（实测结论、「当前值」）。

**Blocked by:** None (can start immediately)

**Touches:** Mods（新增 `SessionStart`、`PostModelSwitch` 两个事件的上报，版本号）；上报格式与实时会话台；会话卡片数据里模型与 effort 的取值；
默认设置的只读读取。不改协议。

**Status:** ready-for-agent

- [ ] 新会话没有任何回复时，模型取 `SessionStart` 带的值，effort 取默认设置里该模型存过的档位；没存过时用 Claude 给该模型的默认档
      （实测：Sonnet 5.6、Haiku 5.5、Fable 5.2 是 medium，不跟随顶层 `effortLevel`）；都取不到就留空，不编
- [ ] `PostModelSwitch` 到达后，模型立刻更新并经现有的 Agent 更新推给所有设备，优先于从回复记录推出的值
- [ ] 之后的回复记录带来更新的值时以它为准（例如 Claude 自动换了模型）；新旧按时间判，不会被旧记录盖回去
- [ ] `/clear` 后 `SessionStart` 可能不带模型：沿用这个终端上一次已知的值
- [ ] bridge 重启后能重新拿到当前值：靠现有的报到补上，不留到下一次切换
- [ ] 在 Mac 上换 effort：空闲时从命令的输出行得到新值；回复中等下一次请求或回复
- [ ] 验证 `turn.step` 带不带实际的模型与 effort（类型定义里有，还没实测），把结论写进 Comments，04 要用
- [ ] 旧 Mods、没有 Mods、不是 Claude 的会话：行为与现在完全相同
- [ ] 测试：回环测试从上报入口打进去，看真实客户端收到的 Agent；Mods 契约测试与官方 `claude plugin validate` 通过
- [ ] 真机眼验留用户：新建会话后直接看状态行；在 Mac 上 `/model` 后看手机

## Comments
