# HerdrBridgeKit

Mac 侧 bridge 的 Swift 包（Swift 原生 bridge + gRPC 迁移，spec 见 `.scratch/swift-grpc-bridge/`）。

- **HerdrBridgeKitProto**：`herdr.chat.v1` proto 生成代码，独立模块供 iOS 客户端共享（不带入服务端实现）。
- **HerdrBridgeKit**：gRPC 服务端（plaintext h2c + keepalive）+ 数据源 seam（01 票为内存假实现；02/03 票换 HcClient / ChatHub）。
- **测试**：进程内 loopback 契约测试（真服务端随机端口 + 真客户端），是整个迁移的最高测试 seam。

## 改协议

改 `Protos/herdr/chat/v1/bridge.proto` → 跑 `scripts/gen-proto.sh [swift|android]` 重新生成 →
三端代码同步改，同一个 commit。Swift 生成文件提交进仓；Android 命令留档在脚本里（06 票接 gradle 插件）。

## 跑测试

```
cd HerdrBridgeKit && swift test
```

首编要拉齐 NIO 全家依赖，约 15 分钟（版本组合约束见 `Package.swift` 头注释：grpc-swift-2 ≥ 2.4
+ nio-transport ≥ 2.13 + grpc-swift-protobuf ≥ 2.5，不配平会报「extra argument 'type'」）。
