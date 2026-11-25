# macOS app 迁到 SwiftPM：原因、过程与后果

> 给其他项目复用的迁移手册。来源：herdr-chat-bridge 于 2026-11-25 做的一次真实迁移
> （工单 `.scratch/swiftpm-mac-app/`，成品的组包脚本在 `mac/scripts/assemble-app.sh`）。
> 适用于**小的 macOS app**：纯 Swift 源码加一个 `Info.plist`，没有资源目录、entitlements、扩展。
> 实测环境：Xcode 27.2 / Swift 6.4.2 / Apple 芯片。换个环境不保证成立的地方，文中单独标注。

## 一句话

把 app 做成 `Package.swift` 里的一个可执行 target，用 `swift build -c release` 产出，再由脚本组成 `.app`。
xcodegen 和 xcodebuild 从这个 app 的构建链里退出；部署命令、签名证书、bundle id、登录项都不变。

## 原因

| 问题 | 迁移前 | 迁移后 |
|---|---|---|
| 改了 app 源码，`swift build` / `swift test` 却不报错 | 两套构建系统互不覆盖，要单独跑 xcodebuild 才编得到 | app 是包内 target，`swift build` 一并编译 |
| 构建物存两份 | SwiftPM `.build` 1.7G + Xcode DerivedData 1.5G，22 个依赖的源码各存一份 | 只剩 `.build` 2.4G，调试版和正式版共用一份依赖源码 |
| 删掉 worktree 后留下孤儿 | DerivedData 按工程路径存放，worktree 没了它还在（清出过 1.1G） | Mac 侧不再产生 DerivedData |

省的磁盘有限：本例 Swift 侧从 3.2G 降到约 2.5G。**真正值得做的理由是第一行**，只为省磁盘不值得。

### 先判断值不值

| 适合 | 不适合 |
|---|---|
| app 很小：几个 Swift 文件加 `Info.plist` | 有资源目录（`.xcassets`）、entitlements、扩展、嵌入的 framework |
| 包已经存在，app 依赖它 | 团队习惯在 Xcode 里对这个 app 一键运行、打断点 |
| 多个 worktree 并行，受「每份都重编」困扰 | 只想省磁盘 |
| 想让一条 `swift build` 覆盖全部 Mac 侧源码 | app 还要上架 App Store（见「后果」里的隐私清单） |

「不适合」右列不是做不了，是这次迁移没覆盖那些形态，做之前要各自先做小实验。

## 过程

按顺序做，每步的「完成判据」过了再走下一步。下文 `<App>` 指可执行文件名，`<包>` 指 `Package.swift` 所在目录。

### 0. 记录迁移前的包

后面每一步都要拿它对照。

```zsh
A=/Applications/<App>.app
plutil -p "$A/Contents/Info.plist"              # Xcode 往里注入了哪些键
find "$A/Contents" -maxdepth 2                  # 包里有什么（Frameworks/、Resources/）
codesign -d -r- "$A"                            # 签名要求，迁移后要逐字一致
lipo -archs "$A/Contents/MacOS/<App>"           # 架构
sfltool dumpbtm | grep -B3 -A3 '<bundle id>'    # 登录项状态
```

**完成判据**：五项输出都存下来了。

### 1. 包里加可执行 target

源码可以不搬家。SwiftPM 不允许 target 的 `path` 指到包目录外（报错 `… is outside the package root`），
但包内放一个符号链接指过去可以正常构建：

```zsh
ln -s ../../<app 源码目录> <包>/Sources/<App>
```

```swift
.executableTarget(
  name: "<App>",
  dependencies: ["<你的库>"],
  exclude: ["Info.plist"]
),
```

这个包如果还被 iOS 工程引用，给每个 app 源文件的首尾加上 `#if os(macOS)` 和 `#endif`，
否则 iOS 那边会去编 AppKit、ServiceManagement 这些只有 macOS 才有的模块。

**完成判据**：`swift build --package-path <包> -c release --product <App>` 成功。

批量给文件加首尾行之后，逐个核对首行、末行和花括号数量。我用编辑工具批量加 `#endif` 时，
有一处被插到了最后一个 `}` 前面，直到构建才报出来。

### 2. `Info.plist` 改成字面值

xcodegen 生成的 plist 里有 Xcode 的占位符（`$(PRODUCT_BUNDLE_IDENTIFIER)`、`$(EXECUTABLE_NAME)` 等），
以前由 Xcode 在构建时替换。现在没有这一步了，要写成实际值，并补上 `CFBundleSupportedPlatforms`
（`MacOSX`）。`CFBundleDevelopmentRegion` 填 `en`。第 0 步的 `plutil -p` 输出就是对照清单。

**完成判据**：plist 里搜不到 `$(`。

### 3. 链接时加搜索路径

```zsh
swift build --package-path <包> -c release --product <App> \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks
```

这是给下一步嵌入的兼容库准备的。一定要在链接时给：事后再用 `install_name_tool -add_rpath` 补，
依赖 Mach-O 头部恰好留有空位，真产物碰巧够用，小程序就不够（报 `changing install names or rpaths can't be redone`）。

**完成判据**：`otool -l <产物> | grep -A2 LC_RPATH | grep path` 里有 `@executable_path/../Frameworks`。

### 4. 写组包脚本

Xcode 构建时自动做、现在要自己做的只有一件实质的事：**嵌入二进制依赖的 Swift 兼容库**。
用较新的工具链编译、部署目标又比较低时，二进制可能引用 `@rpath/libswiftCompatibility*.dylib`
（本例是 `libswiftCompatibilitySpan.dylib`）。不嵌的话，在系统里没有这个库的旧 macOS 上启动即崩；
在较新的系统上碰巧能跑，所以很容易漏掉。

脚本要做的事：

1. 校验输入：可执行文件在、plist 合法、有 `CFBundleExecutable`、没有残留占位符。任何一项不对就非零退出，
   **并且不动已有的输出包**。
2. 在临时目录里组包：`Contents/MacOS/<CFBundleExecutable>`、`Contents/Info.plist`、`Contents/PkgInfo`
   （内容 `APPL????`）。输出路径先去掉尾斜杠——带着它，临时目录会建到包里面，替换那一步就连已有的包一起删掉。
3. 读出二进制依赖的 `libswiftCompatibility*.dylib`，依次到「可执行文件所在目录 → 工具链的
   `usr/lib/swift-*/macosx`」找副本，拷进 `Contents/Frameworks/`；找不到就拒绝。
4. 校验二进制带第 3 步的搜索路径；缺了就拒绝并提示该加的链接参数。
5. 全部成功后，用临时目录替换输出包。

成品见本仓 `mac/scripts/assemble-app.sh`，配套 27 条行为测试 `mac/scripts/assemble-app.test.sh`。
测试里值得照搬的一条：用 `clang` 现编一个依赖「假兼容库」的小程序，组包后把原件删掉再运行包内的程序，
证明这个包离开构建目录也能启动。

**完成判据**：组包脚本的行为测试全过。

### 5. 改构建脚本

把原来的 `xcodegen generate` + `xcodebuild build` 换成：

```zsh
swift build --package-path <包> -c release --product <App> \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks
BIN="$(swift build --package-path <包> -c release --show-bin-path)/<App>"
zsh mac/scripts/assemble-app.sh "$BIN" <包外那份 Info.plist> <暂存路径>.app
dsymutil "<暂存路径>.app/Contents/MacOS/<App>" -o "<暂存路径>.app.dSYM"
codesign --force --deep --sign "<签名身份>" "<暂存路径>.app"
codesign --verify --deep --strict "<暂存路径>.app"
```

后面的退出旧实例、替换 `/Applications`、拉起，原样保留。

三个细节：

- **签名改成无条件执行。** 以前 xcodebuild 阶段关了签名、重签那一步在 ad-hoc 回退（签名身份为 `-`）时跳过；
  现在组出来的包没有整体签名，回退时要真的签一次（`--sign -`）。
- **`dsymutil` 失败不挡部署。** SwiftPM 的 release 产物自带调试信息，`dsymutil` 不加任何参数就能出 dSYM（本例 87M）。
- **重写脚本后，先拿它和原版做一次完整 diff 再运行。** 我重写时把「求仓库根目录」那行抄掉了一截
  （漏了 `/..`），直到真正运行才在第一步报出来。

**完成判据**：`git diff` 里只有预期的改动。

### 6. 验证

| 验证 | 怎么做 | 过的标准 |
|---|---|---|
| 全量测试 | `swift test --package-path <包>` | 全绿，且调试产物目录里多出 `<App>` 可执行文件 |
| iOS 不受影响 | `xcodebuild build -project <ios 工程> -scheme <scheme> -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO` | 退出码 0 |
| 部署前演练 | 只跑第 5 步的四条命令，输出到临时目录 | 包里有 `Contents/Frameworks/`，`codesign --verify` 通过 |
| 签名要求没变 | `codesign -d -r-` 对比第 0 步的输出 | 逐字一致（一致则系统权限和登录项沿用） |

**完成判据**：四行都过。然后备份现装包（`ditto`），再跑真实的部署。

### 7. 部署后核对

```zsh
ps -axo pid,comm | grep '<App>'                       # 进程来自 /Applications
lsof -nP -iTCP:<端口> -sTCP:LISTEN                     # 服务恢复监听
codesign -dvv /Applications/<App>.app | grep Authority # 签名者
plutil -p /Applications/<App>.app/Contents/Info.plist  # bundle id、LSUIElement、版本
sfltool dumpbtm | grep -B3 -A3 '<bundle id>'           # 登录项仍是 enabled
lsappinfo info "$(lsappinfo find bundleid=<bundle id>)" # type="UIElement"
```

**完成判据**：进程、端口、签名者、plist 四项对上；日志里没有新类型的错误。

`lsappinfo` 在进程刚启动的几秒内会显示不完整（路径为空、带 `!cgsConnection`），
那是登记滞后，隔十几秒再查。

### 8. 清理

旧流程的构建目录（DerivedData）不会再被用到，删掉。验证 iOS 时如果让 xcodebuild 往
`~/Library/Developer/Xcode/DerivedData` 写了东西，而工程所在的 worktree 随后要删，那一份也一起删：
它按工程路径认，worktree 没了就成了孤儿。对 `xcodebuild -list` 也要小心，它会触发包解析并建出这个目录。

## 后果

### 变好的

- 一条 `swift build` 覆盖 Mac 侧全部源码，「改了 app 却只有 xcodebuild 才编得到」这个坑从根上消失。
- 构建物只剩一处，Swift 侧少两成多。新 worktree 里只有一份 `.build`。
- 部署不再依赖 xcodegen 和 Xcode 工程文件。

### 变差的

- **这个 app 没有 Xcode 工程了。** Xcode 能打开包来编和调，但那样跑出来的不是 `.app`：
  菜单栏模式、登录项、从 plist 读的版本号都不生效。要调真实的 app，把调试器附加到已部署的进程上。
- **app 编不过时，所有人的 `swift test` 都会红。** 以前测试不看 app 源码。
- **组包是自己的脚本**，Xcode 默认替你做的事（嵌入兼容库、搜索路径、隐私清单）要自己想到。

### 和迁移前不同、要知道的

| 差异 | 影响 |
|---|---|
| 依赖带的隐私清单（`PrivacyInfo.xcprivacy`）不随包带入 | 只在上架 App Store 时被检查。本机自签部署没有运行期影响 |
| 产物只有本机架构 | Xcode 的 Release 可能出通用包。用 `lipo -archs` 对照第 0 步的输出确认 |
| 二进制里多一条指向工具链的绝对搜索路径 | 本机构建、本机运行，没有影响 |
| 新 worktree 首次构建仍是全量 | 调试版、正式版各编一次。本例实测 release 约 13 分钟、调试版不到 10 分钟（当时机器上还有别的构建在跑）。这次迁移不解决这个问题 |
| 部署多了一道签名校验 | 校验不过会中止部署，坏包不会被装进去 |

## 没走的路

| 方案 | 为什么没选 |
|---|---|
| 在 `mac/` 下单独建一个包 | 两个包各有一份 `.build`，依赖源码还是存两份 |
| 让测试改走 `xcodebuild test` | 所有会话的测试命令都要换，而省下的只有依赖源码那一份 |
| Tuist、Bazel、Buck2 | 对这个体量是杀鸡用牛刀 |

## 复核清单

迁移完成后逐项打勾：

- [ ] `swift build --product <App>`（调试）和 `-c release` 都成功
- [ ] `swift test` 全绿，调试产物里有 `<App>`
- [ ] iOS 工程仍能完整构建
- [ ] 部署全程没有调用 xcodegen / xcodebuild
- [ ] 签名要求与迁移前逐字一致
- [ ] 登录项状态与迁移前一致
- [ ] 旧流程的构建目录已删，`~/Library/Developer/Xcode/DerivedData` 下没有本次产生的孤儿
- [ ] 文档与规则（构建链描述、部署说明）已对齐
- [ ] 真机眼验：菜单栏图标、各窗口、登录项开关、手机端回连
