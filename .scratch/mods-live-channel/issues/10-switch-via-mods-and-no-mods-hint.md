# 10: 切换之后的两件事——会话切换靠 Mods 发现、没装 Mods 的提示行

**What to build:** 原 08 里「删除」之外的部分（删除已按用户 2026-11-29 的要求提前到票 08）：Mods 报来的会话号与终端
当前的不同 → `reset` + 新快照 + 重放；没装 Mods 的会话在手机上只有历史，列表底部有一行不显眼的提示；发送与打断照常。

**Blocked by:** 02, 04（要有 Mods 在上报，且 `mods_connected` 已进协议）

**Touches:** 实时会话台 / 会话数据源对会话切换的处理；Android 提示行。

**Status:** ready-for-agent

- [ ] 会话切换：Mods 报来的会话号与终端当前的不同 → `reset` + 新快照 + 重放（主缝测试）。
- [ ] 没装 Mods：`mods_connected=false`、无实时事件；Android 显示提示行（「这条会话没有实时内容：在 Claude Code 里敲
      `/reload-plugins`，或重开会话」）；发送与打断可用。
- [ ] 性能：手机开着一条会话、Claude 没在说话时，bridge 在 30 秒窗口内 CPU 累计时间增量为零（对着已部署的 bridge 实测，
      数字写进票面）。
- [ ] 真机眼验（留用户）：`/clear` 后手机自动清空并显示新会话；没装 Mods 的会话显示提示行。

## Comments
