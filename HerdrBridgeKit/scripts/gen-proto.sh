#!/bin/zsh
# herdr.chat.v1 三端代码生成。改 Protos/ 后重跑对应端，生成的 Swift 文件提交进仓。
# 依赖（brew）：protoc、swift-protobuf（protoc-gen-swift）、protoc-gen-grpc-swift（装出 protoc-gen-grpc-swift-2）
# 版本组合见 Package.swift 注释：grpc-swift-2≥2.4 + nio-transport≥2.13 + grpc-swift-protobuf≥2.5。
set -euo pipefail
cd "$(dirname "$0")/.."
PROTO="herdr/chat/v1/bridge.proto"

case "${1:-swift}" in
  swift)
    # macOS（HerdrBridgeKit 服务端）。iOS 客户端不单独生成：直接依赖本包
    # HerdrBridgeKitProto 模块（07 票接），两端共用同一份生成代码。
    protoc --proto_path=Protos \
      --swift_out=Sources/HerdrBridgeKitProto --swift_opt=Visibility=Public \
      --plugin=protoc-gen-grpc-swift-2="$(command -v protoc-gen-grpc-swift-2)" \
      --grpc-swift-2_out=Sources/HerdrBridgeKitProto --grpc-swift-2_opt=Visibility=Public \
      "$PROTO"
    ;;
  android)
    # Android（06 票接 protobuf-gradle-plugin 时的参考命令；本票只留档，未在本端验证）：
    #   依赖：com.google.protobuf gradle 插件 + grpc-kotlin（io.grpc:protoc-gen-grpc-kotlin）
    #   产物：java（消息）+ grpc-kotlin（suspend 客户端）
    protoc --proto_path=Protos \
      --plugin=protoc-gen-grpc-kotlin=/path/to/protoc-gen-grpc-kotlin \
      --grpc-kotlin_out=ANDROID_OUT_DIR \
      --java_out=ANDROID_OUT_DIR \
      "$PROTO"
    ;;
  *)
    echo "用法: $0 [swift|android]" >&2
    exit 2
    ;;
esac
