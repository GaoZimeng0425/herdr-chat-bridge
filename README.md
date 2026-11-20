# herdr-chat-bridge

手机聊天界面遥控 Mac 上 Herdr 里跑的 coding agent（首期只支持 Claude Code）。

```
Android(Kotlin/Compose) ─┐
                         ├─ ws://<tailscale-ip>:7790/v1 ─→ bridge(TS/bun, launchd) ─→ hc 协议 + Claude jsonl
iOS(SwiftUI) ────────────┘
```

| 目录 | 内容 |
|---|---|
| `bridge/` | Mac 常驻服务（TypeScript，bun 跑，launchd 托管） |
| `android/` | Android 客户端（Kotlin + Compose） |
| `ios/` | iOS 客户端（SwiftUI，零三方依赖） |
| `protocol/` | 三端共享的协议 fixtures，各端单元测试消费同一份文件 |
| `docs/技术方案.md` | 总体设计（架构/数据源/部署/开发顺序） |
| `docs/protocol.md` | bridge ↔ 手机 线上协议契约（v1） |

## 快速开始

```sh
# bridge
cd bridge && bun install && bun run dev

# iOS(生成工程后用 Xcode 打开)
cd ios && xcodegen && open HerdrChat.xcodeproj

# Android
cd android && gradle wrapper && ./gradlew :app:assembleDebug
# 或直接用 Android Studio 打开 android/
```

开发顺序按 `docs/技术方案.md` 第 10 节：bridge 的 hcClient → transcriptReader → wsServer → launchd，`websocat` 手动走通协议后再做两个客户端 UI。
