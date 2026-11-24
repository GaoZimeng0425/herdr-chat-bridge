# 09: hook 安装器和本机端点

**What to build:** 用户在菜单栏 app 里一键安装和卸载 PermissionRequest hook，卸载后 Claude 配置恢复原样；装上之后，Herdr 里的 Claude 要权限时，bridge 能收到经过鉴权的 hook 事件，并映射到对应的 Herdr 终端；bridge 不在时 Claude 不受影响（spec「hook 端点与安装」）。

**Blocked by:** 01

**Status:** done（merge 0edd26b；真机验收过，hook 已在用户全局 settings.json 保留安装；菜单入口因 Thaw 不显示图标未眼验，2026-11-24 用户决定先不管）

- [x] 菜单栏 app 增加安装和卸载 hook 的入口；写入 settings.json 前整份备份；只认领带本工具标记的条目；安装、卸载都幂等，卸载后文件回到安装前
- [x] 合并与撤回是纯函数，测试覆盖：重复安装无重复条目、不碰他人 hook、卸载后复原
- [x] bridge 在本机开 hook 端点（评审改为 Unix 域套接字，用户拍板，见实施记录），用安装时生成的密钥鉴权，错误密钥一律拒绝（测试覆盖）
- [x] hook 脚本连不上端点时以秒计快速退出、不给 decision，Claude 照常在终端弹框（按 01 的结论实测）
- [x] session_id 反查 pid 再映射到 Herdr 终端（与正向会话解析共用 sessions 目录的解析）；找不到终端时立即放行、不推送（测试覆盖）
- [x] 按 01 选定的方式（阻塞或通知）实现 hook 侧行为，但本票不向设备推送，挂起审批只写日志；阻塞式时本票先立即放行，避免卡住 Claude
- [x] 验收：在 Herdr 里的 Claude 触发一次权限请求，bridge 日志显示映射到的终端和工具信息；退出菜单栏 app 后再触发，终端照常弹框且没有延迟

## 实施记录（2026-11-23）

- **形态**：`PermissionHookSettings`（合并/撤回纯函数，只认领 command 含 `herdr-chat-bridge-permission-hook` 标记的条目；重装语义不变就不写；卸载结果与安装前快照语义相等时原样还回快照字节，安装前没有文件则删文件）+ `PermissionHookInstaller`（写前整份备份 `settings.json.herdr-chat-bridge.bak`、首装留 `.pristine` 快照、原子写；脚本 700、密钥 600、目录 700）+ `HookEndpoint`（NIO HTTP/1，密钥常量时间比对，缺/错一律 401）+ `PermissionHookRouter`（session_id→`pids(forSession:)`，与正向解析共用 `readSessionId`，含 13 的尾部容忍→`HcTerminal.isAgent` 终端里按 foreground.pid 匹配；找不到立即放行不上报；映射到也立即放行只写日志）。
- **端点改 Unix 域套接字**（评审时用户拍板，spec 已同步 834ef72）：TCP 回环端口在 bridge 不在时可被本机任意进程抢占，收走密钥并回伪造 allow，违反用户故事「本机其他程序不能伪造确认」。`~/.config/herdr-chat-bridge/hook.sock`，目录 700、套接字 600（收不紧即失败）；脚本 `curl --unix-socket`，密钥经 `-H @文件` 不进 ps。
- **真机验收**（临时 `--permission-mode default` Claude 开在 Herdr 终端 t1c3）：
  - 安装：只追加我们一个组，NemoNotch / Orca 两条 PermissionRequest hook 原样，其余配置逐字段相同；`.bak`/`.pristine` sha 与安装前一致。
  - 触发 `touch probe-09.txt`：终端照常弹框，bridge 日志 `hook: 权限请求 t1c3 pid 19763 Bash {"command":"touch probe-09.txt",…}，本阶段放行`；三家 hook 并存无竞态（框照常出、我们的日志照常写）。
  - 退出 app 后再触发：脚本 0.01s 退出，send→弹框 2.1s（含模型生成），终端照常弹框。验收中发现退出后套接字文件残留（功能无害、connect 被拒），已补 `applicationWillTerminate` 同步删除。
  - 菜单入口：用户的 Thaw 把 HerdrChatBridge 图标收进了隐藏区且找不到，用户让我直接用同一安装器代码（`PermissionHookInstaller.standard().install()`）装；**菜单「安装/卸载手机审批 hook」入口的点击本身未经真机眼验**，留给用户放出图标后看一眼。
- 测试：Settings / Installer / Endpoint（含真跑 `/bin/sh` + curl 的脚本测试：bridge 停、残留套接字、无密钥文件三种都秒退不给 decision）/ SessionResolver 反查；`swift test` 178 + 43 全绿。满载（load ~120）下 RecoveryDiscipline/HcClient 几条时序测试会红，负载降下后基线与本分支都绿，非本票回归。

## Comments

**01 spike 结论对本票的影响（2026-11-23，协调者补）：**
- **选定阻塞式**。hook 配置 `"timeout": 1800` 被接受。本票阶段 bridge 收到事件后先立即回空响应（不给 decision），避免卡住 Claude，真正的挂起在 10 号票。
- 端点关闭时脚本 26ms 回落（ConnectionRefused → exit 0），满足快速失败。
- 热生效：已运行的会话装上 hook 后立即生效，不用重启。
- 用户全局 settings.json 里**已经有 NemoNotch 和 Orca 两个 PermissionRequest hook**（从脚本看都是即时返回、不给 decision）。安装器必须与它们并存、不碰它们；装好之后要实测并存时没有竞态（spike 没测这一项）。
- 负载字段：`session_id, transcript_path, cwd, prompt_id, permission_mode, tool_name, tool_input, permission_suggestions …`，**没有 tool_use_id**。
