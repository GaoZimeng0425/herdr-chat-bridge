# swiftpm-mac-app — Mac app 改由 SwiftPM 构建并组包

> 2026-11-25 拍板（用户「好，做」）。动机：让 `swift build` 覆盖 Mac app 源码（根除「改了 `mac/` 却
> 只有 xcodebuild 才编得到」），顺带让 Mac 侧构建物只剩 `HerdrBridgeKit/.build` 一处。

## 一句话

Mac 菜单栏 app 成为 `HerdrBridgeKit` 包里的可执行 target `HerdrChatBridge`，`build.sh` 用
`swift build -c release` 产出后自己组 `.app`，再走原有的重签/部署尾段；`mac/` 不再依赖 xcodegen 与
xcodebuild。iOS、Android 不变。

## 决策清单

1. **源码留在 `mac/HerdrChatBridge/`**，经 `HerdrBridgeKit/Sources/HerdrChatBridge` 符号链接进包
   （SwiftPM 实测拒绝 target path 指向包外，包内软链接可构建；同 Android proto 符号链接做法）。
   同包才有同一个 `.build`。
2. **仅 macOS 的 target 进多平台包**：6 个源文件以 `#if os(macOS)` 包住（iOS 工程也引用本包）；
   `Info.plist` 在 target 里 `exclude`。
3. **`Info.plist` 是无占位符的字面文件**（原由 xcodegen 生成，含 `$(PRODUCT_BUNDLE_IDENTIFIER)` 等）：
   bundle id、可执行名、`LSUIElement`、最低系统版本保持原值；补 `CFBundleSupportedPlatforms`。
4. **组包是独立脚本 `mac/scripts/assemble-app.sh`**（行为测试 `assemble-app.test.sh`）：输入有问题
   （文件缺失、plist 非法、缺 `CFBundleExecutable`、残留占位符、缺兼容库或搜索路径）一律非零退出，
   已有的输出包不动。
5. **Xcode 自动做、脚本要自己做的两件事**：嵌入二进制依赖的 Swift 兼容库 `libswiftCompatibility*.dylib`
   （否则没有该库的旧系统上启动即崩）；`@executable_path/../Frameworks` 搜索路径在**链接时**由
   `build.sh` 的 `-Xlinker -rpath` 给出——事后用 `install_name_tool` 补依赖 Mach-O 头部留白，不可靠，
   所以脚本只校验、缺了拒绝。
6. **部署尾段不变**：稳定身份重签（签名要求与迁移前逐字一致）、部署租约、退出旧实例、替换
   `/Applications`、拉起。签名改成无条件执行——ad-hoc 回退（`HERDR_SIGNING_IDENTITY=-`）时也签，
   迁移前此时跳过重签，因为 xcodebuild 阶段已经签过；重签后加 `codesign --verify --deep --strict`，
   不过则中止部署。调试符号用 `dsymutil` 落到 `mac/build/`，失败不挡部署。

## 与迁移前的已知差异（评审时确认，均无运行期影响）

- 依赖带的隐私清单（`PrivacyInfo.xcprivacy`）不随包带入——只在上架 App Store 时被检查。
- 产物架构仍是 `arm64`，与迁移前一致（迁移前也不是通用包）。
- 二进制里多一条指向工具链的绝对搜索路径（`…/usr/lib/swift-6.2/macosx`）。
- Swift 侧占用：`.build` 1.7G + DerivedData 1.5G → `.build` 2.4G + 每次部署约 0.12G 暂存产物。
