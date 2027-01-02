# 04: 在手机上调 effort

**What to build:** 弹窗里模型下面多一条分档滑动条，松手就生效。只有当前模型支持的档位；换模型后滑动条自动跳到该模型存过的档位，没存过就用它的默认档。

来源：`.scratch/model-effort-picker/spec.md`（「确认切成」「界面」）。

**Blocked by:** 03

**Touches:** 03 的切换请求与弹窗；分档滑动条（新形态，先登记进 `DESIGN.md`）。

**Status:** ready-for-agent

- [ ] 档位为 low、medium、high、xhigh、max 中该模型支持的那些，每档有名字；没有 `auto`、`ultracode`
- [ ] 拖动途中不发请求，松手才发；松在原来的档位上不发
- [ ] 经 hc 发 `/effort <档>`；转圈、失败退回、不可用的情形与 03 同一套
- [ ] 确认：空闲时看命令的输出行；回复中看默认设置里该模型的档位
- [ ] 选 `max` 时写明「只对当前会话有效」。回复中切到 `max`：先显示「已发送，未确认」，再按 01 验证的 `turn.step` 结论转为确认；
      如果那条路不通，就等下一条回复，并写进 Comments
- [ ] 换模型成功后滑动条跳到新模型的档位；换模型途中滑动条不可拖
- [ ] `CLAUDE_CODE_EFFORT_LEVEL` 或组织设置锁住档位时，命令会说没改成：如实显示原因
- [ ] 测试：回环测试覆盖空闲、回复中、`max`、失败；Android 测松手才发、原档不发、随模型跳档。界面样式不测
- [ ] 用测试会话走一遍真 Claude，做完还原默认设置；真机眼验留用户

## Comments

2027-01-02 实现记录（分支 `feature/me-04-switch-effort`）

**实测（Claude Code 2.1.358；临时 bridge + `--plugin-dir` 开的测试会话，装着的那份插件在该会话里停用；验完会话、会话文件、临时目录、临时测试代码已删）**
- 空闲：输出行原话 `Set effort level to high (saved as your default for new sessions): …`、
  `Set effort level to max (this session only): …`。
- 回复进行中：没有命令行与输出行；默认设置立刻被改写。
- `turn.step` 结论成立：回复中切 `max` 后，同一轮的下一次请求报来 `max`，卡片随之变。
- **会话记录里的 `effort` 是这一轮开始时的值**：回复中换过档后，本轮后续记录仍写旧档，下一轮才写新档。不处理的话卡片会被
  盖回去，现在 `ModelFacts` 记着换过去之前的各档，记录里的它们不算数（回环测试钉）。
- 环境变量锁档（`CLAUDE_CODE_EFFORT_LEVEL=low`）：空闲时输出行是 `CLAUDE_CODE_EFFORT_LEVEL=low overrides this session — clear it
  and high takes over` 或 `Not applied: …`（max）；**回复中看不到输出行，默认设置却照样被改写**，按设置确认会假装成功。
  为此 Mods 升到 0.14.0，`hello` 带 `effortLock`，回复中锁着就回 `effort_refused`（真机复验过）。
- 默认设置：测试写过 `model` 与 Sonnet / Haiku 的档位，已按备份还原，与备份逐字节一致。

**验收项**
- [x] 五个档位（四个系列一致），没有 `auto` / `ultracode`。当前模型不在可选之列时不知道它支持哪几档，**不出滑动条**。
- [x] 拖动途中不发、松手才发、原档不发。
- [x] 经 hc 发 `/effort <档>`；转圈、失败退回、不可用与 03 同一套。
- [x] 确认两路。
- [x] `max` 的说明与「已发送，未确认」。
- [x] 换模型后跳到新模型档位、换模型途中不可拖（Android 测试；bridge 一侧真机看过卡片档位随模型变）。
- [x] 环境变量锁档如实显示原因。**组织设置锁档没有条件实测**：空闲时靠输出行（不是 `Set effort level to <档>` 就按没换成），
  回复中看不出来，可能误报成功。
- [x] 测试：`EffortSwitchLoopbackTests`、`ChatScreenModelSwitchTest`。
- [x] 真 Claude：空闲、回复中、`max`、锁档。手机端那一段（Android → bridge）只有测试，没有对着真 bridge 走过。
- [ ] 真机眼验（留用户）：部署 Mac app、装 APK、开着的会话 `/reload-plugins`。

**其它**：分档滑动条直接用 M3 `Slider`（够用，没有引第三方库），登记在 `DESIGN.md` 的 `effort-slider`；协议字段没变，只改了注释。
