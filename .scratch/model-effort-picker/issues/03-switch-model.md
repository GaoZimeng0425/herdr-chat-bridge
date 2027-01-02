# 03: 在手机上换模型

**What to build:** 点状态行的「模型 · effort」弹出弹窗，点一个模型就切换。切换中那一行转圈，成功后状态行和其他设备立刻更新，弹窗留着；
失败就退回原值并写明原因。终端里的「Switch model?」确认框由 bridge 自动放行，你在 Mac 上自己换时照样弹。

来源：`.scratch/model-effort-picker/spec.md`（实测结论、「切换走 hc 发命令」「跳过确认框」「协议」「确认切成」「界面」）。

**Blocked by:** 01（确认切成要用 `PostModelSwitch` 的上报）、02（同一个协议文件，排先后免冲突）

**Touches:** 协议契约（会话服务的切换请求、可选模型与各自档位、错误码）；会话服务与经 hc 的发送；Mods 的 `PreModelSwitch` hook 与 bridge 的应答入口；
状态行的点击区；新弹窗；`DESIGN.md`。

**Status:** ready-for-agent

- [ ] 一元请求：带终端和要换的一项，**确认切成才返回**；请求与回复的形状要容得下 04 的 effort，04 不再改协议
- [ ] 可选模型：Opus、Sonnet、Haiku、Fable 的最新版，连同各自支持的档位与存过的档位由 bridge 给；当前模型不在其中时单独列为「当前」
- [ ] 经 hc 发 `/model <别名>`；不记成「待落盘的发送」，不出占位
- [ ] `PreModelSwitch`：手机发起的回 `allow`；其余、问不到 bridge、超时都不表态，Claude 照常弹框。记号按终端记、用一次即作废、有短时限
- [ ] 以 `PostModelSwitch` 确认；选的就是当前模型时直接算成功，不发命令
- [ ] 空闲和回复进行中都能切；有确认卡等着、不是 Claude、会话已结束、还在启动：拒绝，各有明确的错误
- [ ] 等待有上限。上限要算进 hc 等 Mac 上没打完的草稿（最长 60 秒）；到点报「没能确认」，旧 Mods 的会话提示去 Mac 上看，不假装成功
- [ ] 同一终端同时只进行一次切换，后来的拒绝或排队，两台设备一起点不会串
- [ ] 弹窗：沿用底部抽屉；一行说明「换模型会重读全部上下文」，并说明会成为新会话的默认；有确认卡时整体不可点并写原因
- [ ] 状态行分两个点击区：左边模型 · effort 开弹窗，右边上下文与额度开会话信息；模型和 effort 都没有时左边显示「选择模型」；omp 会话没有切换入口
- [ ] 测试：回环测试覆盖成功、失败、超时、有确认卡、非 Claude、记号只用一次、Mac 自己切换不放行、第二台设备收到更新；Android 测退回与点击区。界面样式不测
- [ ] 用测试会话走一遍真 Claude：空闲、回复中、缓存有效三种。先备份默认设置，做完还原并核对，删掉测试会话
- [ ] 技术方案、HANDOFF 跟着更新；真机眼验留用户

## Comments

2027-01-02 实现记录（分支 `feature/me-03-switch-model`）

**实测（Claude Code 2.1.358；临时 bridge + `--plugin-dir` 开的测试会话，装着的那份插件在该会话里停用；验完会话、临时目录、临时测试代码已删）**
- 插件 `hooks.json` 的命令钩子收得到 `PreModelSwitch` / `PostModelSwitch`；回 `allow` 不弹框。
- 回复进行中发 `/model`，`PreModelSwitch` 有时连问两次（相隔几十毫秒，第二次 `from_model` 是旧的）。记号严格只用一次时第二次
  不放行、照样弹框（复现过两回）。现在是：一次切换第一次放行后 2 秒内再认同一目标。与票面「用一次即作废」的出入在此。
  单次询问的回复中切换试过 5 回、全部不弹；连问两次的情形改完后没在真机上再撞到，由回环测试钉。
- Mac 上自己 `/model`（缓存有效）：钩子回空，照样弹框。
- 四个模型 `/effort` 面板都是 low / medium / high / xhigh / max（另有 ultracode 开关，不做）。Opus 5.6 没存过档位时的默认档没测（本机存过 high），留空。
- 默认设置：测试把 `model` 写成了 haiku，已删掉该键，与备份一致；`modelSettings` 没变。`~/.claude.json` 里留着测试目录
  `/private/tmp/me03-live/proj` 的信任记录（目录已删），没有动它。

**验收项**
- [x] 一元请求 `SwitchSetting`，确认换成才返回；`oneof` 里已有 effort，`SwitchSettingReply.confirmed` 给 `max` 的「已发送未确认」。
- [x] 可选模型与档位 `SwitchOptions`；当前不在其中时单列在最前。
- [x] 经 hc 发 `/model <别名>`，不记待落盘的发送。
- [x] 放行：按终端记、对目标系列、对会话号、限时 75 秒；见上面与「用一次即作废」的出入。
- [x] `PostModelSwitch` 确认；选当前模型直接成功。
- [x] 拒绝的几种情形各有错误码（回环测试）。
- [x] 时限 75 秒；旧 Mods 提示去 Mac 上看。**等 Mac 上草稿的那 60 秒没在真机上试**（只给这条 hc 请求放长了限时）。
- [x] 同一终端同时一次，后到的拒绝。
- [x] 弹窗（界面没真机看过，只看过截图基线）。
- [x] 状态行两个点击区、「选择模型」、omp 没有入口。
- [x] 测试：`ModelSwitchLoopbackTests`、`ChatScreenModelSwitchTest`。
- [x] 真 Claude：空闲、缓存有效、回复中。手机端那一段（Android → bridge）只有测试，没有对着真 bridge 走过。
- [x] 技术方案 §4.6、HANDOFF、DESIGN.md。
- [ ] 真机眼验（留用户）：部署 Mac app、装 APK、开着的会话 `/reload-plugins` 后换一次模型。
