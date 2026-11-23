# 09: hook 安装器和本机端点

**What to build:** 用户在菜单栏 app 里一键安装和卸载 PermissionRequest hook，卸载后 Claude 配置恢复原样；装上之后，Herdr 里的 Claude 要权限时，bridge 能收到经过鉴权的 hook 事件，并映射到对应的 Herdr 终端；bridge 不在时 Claude 不受影响（spec「hook 端点与安装」）。

**Blocked by:** 01

**Status:** ready-for-agent

- [ ] 菜单栏 app 增加安装和卸载 hook 的入口；写入 settings.json 前整份备份；只认领带本工具标记的条目；安装、卸载都幂等，卸载后文件回到安装前
- [ ] 合并与撤回是纯函数，测试覆盖：重复安装无重复条目、不碰他人 hook、卸载后复原
- [ ] bridge 在本机回环地址开 hook 端点，用安装时生成的密钥鉴权，错误密钥一律拒绝（测试覆盖）
- [ ] hook 脚本连不上端点时以秒计快速退出、不给 decision，Claude 照常在终端弹框（按 01 的结论实测）
- [ ] session_id 反查 pid 再映射到 Herdr 终端（与正向会话解析共用 sessions 目录的解析）；找不到终端时立即放行、不推送（测试覆盖）
- [ ] 按 01 选定的方式（阻塞或通知）实现 hook 侧行为，但本票不向设备推送，挂起审批只写日志；阻塞式时本票先立即放行，避免卡住 Claude
- [ ] 验收：在 Herdr 里的 Claude 触发一次权限请求，bridge 日志显示映射到的终端和工具信息；退出菜单栏 app 后再触发，终端照常弹框且没有延迟
