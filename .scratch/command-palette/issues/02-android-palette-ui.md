# 02: Android 命令面板 UI——`/` 候选 + 快捷 chips + 按源改写

**What to build:** 面板两件套落地（用户已拍板形态）。spec 决策 3-7；交互参考
`../android-chat-v2/benchmark-zcode.md` Composer 节（点选=补全不提交）。

1. **`/` 候选面板**：输入框文本以 `/` 开头（且非 zcode 围观态）时，输入栏上方弹候选列
   表（清单=该会话 source 的 `CommandsService.List` 结果，打开会话时拉取+失败重试态）；
   过滤=前缀>子串；点选按源填模板——**Claude 填 `/name `，ZCode 填 `/skill name `**
   （spike 08：ZCode 裸 `/name` 被白名单拦不进模型）——只补全不发送，参数补完手动发。
   空清单/拉取失败有明确空态文案（含「新装 skill 需重启会话生效」caveat）。
2. **快捷 chips 行**：输入栏上方 LazyRow 横滚（对齐 Index chips 既有范式）；默认显示
   收藏条目（按会话 source 过滤），无收藏时空态引导；面板条目长按收藏/取消（带视觉
   反馈）。收藏存 DataStore（全局列表：name+source），重启仍在。
3. **DESIGN.md**：交互模式表补「`/` 命令面板」「快捷 chips 行」两行；如需新 token 与
   `Theme.kt` 同 commit。
4. 环境与门槛：`JAVA_HOME=/opt/homebrew/opt/openjdk@17` + `ANDROID_HOME=~/Library/Android/sdk`；
   spotlessCheck + Roborazzi verify（`roborazzi.output.dir` 注入防假绿）。

**Blocked by:** 01（List RPC）

**Status:** done-机器侧（2026-11-23，merge 70d2b36；Standards 返修后 P2 清零、Spec APPROVED
@39af4db+9859424）。**真机项留用户**：装新 APK 后眼验下述前四条（cutover 后旧包失连，
装机是前置）。

- [ ] `/` 面板：Claude 会话真机选一条无副作用 skill（如 wait-what 类）发送→命令真实执行、
  会话流可见；ZCode 会话同验（改写为 `/skill name` 后执行）——**留真机**（数据链已机器验证：
  生产 bridge E2E 直打 List 双源真拉，claude 107 / zcode 137 条与磁盘实况对上）
- [ ] 拼错命令发送：两端失败反馈如实出现在会话流（Claude REPL 文案 / ZCode 单行
  Unknown command JSON），面板不崩不拦——**留真机**（发送链路零改动=既有路径，面板不做
  本地校验是 spec 决策 6）
- [ ] chips：收藏→重启 app 仍在；按 source 过滤正确；长按取消生效——**留真机**（FavoriteStore
  单测 3 条钉 DataStore seam 往返/按源隔离/顺序保持；APK 已含）
- [ ] 清单失败态：断 bridge/守卫触发时面板显示失败重试，不影响正常发送——**留真机**（loopback
  已钉失败透传 UNAVAILABLE + 面板 Failed 态点重试真重拉；refreshCommands agent 未到时
  显式 Failed 不残留旧清单——评审返修）
- [x] Roborazzi 序列截图（面板弹出/过滤/选中填入/chips 行）+ spotless 绿；DESIGN.md
  两行同 commit——新基线 3 张（CommandPaletteReady/States/ChipsRow）+ 既有 5 张重录
  （2 张 Selected=chips 引导行引入；3 张 Settings 系=既有环境渲染漂移，main 干净
  verify 本红，两端重录字节一致 AE<0.1% AA 噪声，顺手修复）；spotlessCheck +
  cleanTestDebugUnitTest 强制重跑全绿

## Comments

- 2026-11-28：What to build 第 2 条「无收藏时空态引导」被 pad 真机反馈推翻——引导胶囊
  撤掉，无收藏时 chips 行整行不出现，`/` 入口提示改放输入栏占位符（「发一句话 ·
  输入 / 选命令」）。merge `2607b21`；DESIGN.md「快捷 chips 行」已同步。
