# 08: 图片

**What to build:** 新路下 Claude 看过的截图、你粘贴给 Claude 的图片都能在对话里看到；滑到时才加载，没加载好时有占位框、列表不跳。

来源：`.scratch/message-model/spec.md`（决定依据见 `findings.md` 第六节）。

**Blocked by:** 07

**Touches:** Mods（图片机械省略并标明）；投影层（图片引用）；协议（按引用取图）；bridge 从会话文件读图；手机图片占位与按需加载

**Status:** ready-for-agent

- [ ] 列表里只放图片引用（哪一行、第几张、大小、格式），打开会话的整串不含图片数据。图片的两种位置（01 实测）：你粘贴的在 prompt 门用户行的顶层块（`[text "[Image #1]…", image]`）；工具看的在 Code Mode 下是 **Poll 的 tool_result 内层块**（`[text, image]`），Read 的合成结果是空串——引用要能写成「行 `uuid` + 块下标（+ tool_result 内层下标）」。体积参考：375 KB 的 PNG 在事件里 base64 约 50 万字，粘贴的一张约 57 万字
- [ ] 新增按引用取图的请求，bridge 从会话文件读出发送；引用失效（会话换号等）有明确的失败
- [ ] 手机：占位框 → 滑到时加载 → 显示；大小与列表布局稳定
- [ ] 截图基线：图片占位与加载后
- [ ] 主缝测试覆盖引用与取图；全量测试全绿
