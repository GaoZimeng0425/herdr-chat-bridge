# 01: Mac app 改由 SwiftPM 构建并组包

**What to build:** `HerdrBridgeKit` 包新增可执行 target `HerdrChatBridge`（源码经符号链接留在
`mac/HerdrChatBridge/`）；`mac/build.sh` 改为 `swift build -c release` → `assemble-app.sh` 组 `.app` →
稳定身份重签 → 原部署尾段；删 `mac/project.yml` 与 `mac/HerdrChatBridge.xcodeproj`；AGENTS.md /
HANDOFF 与新流程对齐。

**Blocked by:** None

**Status:** done（2026-12-04 用户定：main 的包已反复部署、手机 / Pad 一直连着用，免眼验）

- [x] `swift build --package-path HerdrBridgeKit -c release --product HerdrChatBridge` 成功，产物在 `HerdrBridgeKit/.build` 内
- [x] `zsh mac/scripts/assemble-app.test.sh` 全过（27 条）
- [x] `swift test` 全绿（现含 `HerdrChatBridge` target 的调试构建）
- [x] `zsh mac/build.sh` 全程不调用 xcodegen / xcodebuild，不再产生 `mac/build/DerivedData`
- [x] 部署后：进程来自 `/Applications/HerdrChatBridge.app`；`codesign -dv` 的 Identifier=`dev.local.herdr-chat-bridge`、Authority 含 `HerdrChatBridge Local Code Signing`；Info.plist 的 `CFBundleIdentifier` / `LSUIElement` / `CFBundleShortVersionString` 与迁移前一致；7790 恢复监听；`sfltool dumpbtm` 里登录项仍 enabled
- [x] iOS 工程仍能解析包：`xcodebuild -resolvePackageDependencies`（`ios/HerdrChat.xcodeproj`）成功（实际做了更强的验证：`xcodebuild build -destination 'generic/platform=iOS'` 完整构建成功）
- [x] 真机眼验（用户）：菜单栏图标三态、配对二维码窗口、登录项开关、手机回连（2026-12-04 用户免验）

## 实施记录（2026-11-25）

- 实现：merge `9acc793`（`0631698` + 评审修正 `2e7df84`）。
- 验证：`swift test` 277 条（215 + 62）全绿，调试产物里多了 `HerdrChatBridge` 可执行文件；部署后
  进程、端口、签名者、plist、登录项逐项对上，签名要求与迁移前逐字一致；部署后连续运行 15 分钟
  日志无新类型错误。
- 评审：spec 轴由独立子代理评审，APPROVED，6 条 P3 均已落到文档。规范轴的评审子代理跑约 25 分钟
  未返回，已停掉，改由实施者自评——找出并修掉 1 个真 bug（输出路径带尾斜杠时，临时目录会建进包里，
  替换那一步连已有的包一起删），另删掉一条从未生效的兜底搜索。
- 留给用户：真机眼验四项（日志显示 2026-11-25 12:28 菜单的启停开关被点过一次，其余未见逐项确认）。
  迁移前的 app 备份已按用户要求删除；如需回退，`git revert 9acc793` 后按旧流程重建。部署租约已释放。
- 迁移手册（给其他项目复用）：`docs/swiftpm-mac-app-migration.md`。
- 2026-12-04 收官：用户定免眼验（main 的包自 11-25 起反复部署，手机 / Pad 一直连着用），Status 改 done。
