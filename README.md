# herdr-chat-bridge

手机聊天界面遥控 Mac 上 Herdr 里跑的 Claude Code。（zcode 第二来源已于 2026-11-23 移除。）

```
Android(Kotlin/Compose) ─┐
                         ├─ gRPC bridge.v1 (h2c, :7790) ─→ HerdrChatBridge.app(菜单栏, 内嵌纯 Swift
iOS(SwiftUI) ────────────┘                                 bridge: hc 协议 + Claude jsonl)
```

| 目录 | 内容 |
|---|---|
| `HerdrBridgeKit/` | 纯 Swift bridge（SPM 三 target：服务端 / proto 契约 `bridge.v1` / 客户端） |
| `mac/` | Mac 菜单栏 app（内嵌服务端，`zsh mac/build.sh` 构建即部署） |
| `android/` | Android 客户端（Kotlin + Compose，grpc-kotlin，proto 符号链接同源） |
| `ios/` | iOS 客户端（SwiftUI，共用 kit 生成码） |
| `docs/技术方案.md` | 总体设计（架构/数据源/部署/开发顺序；§5 WS 协议已退役注记） |
| `docs/protocol.md` | （归档）WS v1.1 契约；现行契约 = `HerdrBridgeKit/Protos/bridge/v1/bridge.proto` |

## 快速开始

```sh
# 取公共连接库（私有仓库 remote-link 的子模块），没有它两端都编不过
git submodule update --init

# Mac bridge（菜单栏 app：构建 + 部署 /Applications + 拉起）
zsh mac/build.sh

# iOS(生成工程后用 Xcode 打开)
cd ios && xcodegen && open HerdrChat.xcodeproj

# Android
cd android && gradle wrapper && ./gradlew :app:assembleDebug
# 或直接用 Android Studio 打开 android/
```

开发顺序按 `docs/技术方案.md` 第 10 节：bridge 的 hcClient → transcriptReader → wsServer → launchd，`websocat` 手动走通协议后再做两个客户端 UI。
