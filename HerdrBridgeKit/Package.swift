// swift-tools-version: 6.0
import PackageDescription

// 版本组合（配平踩坑结论，见记忆 grpc-swift-toolchain / spec Further Notes）：
//   grpc-swift-2 ≥ 2.4 + grpc-swift-nio-transport ≥ 2.13 + grpc-swift-protobuf ≥ 2.5 + swift-protobuf ≥ 1.41
// 不配平会报「extra argument 'type'」（生成代码与库不匹配）。平台 macOS 15+ / iOS 18+。
let package = Package(
  name: "HerdrBridgeKit",
  platforms: [.macOS(.v15), .iOS(.v18)],
  products: [
    // macOS 服务端全套（05 票由 mac app 依赖）
    .library(name: "HerdrBridgeKit", targets: ["HerdrBridgeKit"]),
    // proto 生成代码独立模块：iOS 客户端只 import 这份，不带服务端实现（07 票）
    .library(name: "HerdrBridgeKitProto", targets: ["HerdrBridgeKitProto"]),
    // 手机客户端连接层（07 票）：放同一包内换 swift-test-on-macos 可测性（本机无
    // iOS 模拟器 runtime），ios/ app 只 link 这份，不带服务端实现
    .library(name: "HerdrChatClient", targets: ["HerdrChatClient"]),
  ],
  dependencies: [
    .package(url: "https://github.com/grpc/grpc-swift-2.git", from: "2.4.0"),
    .package(url: "https://github.com/grpc/grpc-swift-nio-transport.git", from: "2.13.0"),
    .package(url: "https://github.com/grpc/grpc-swift-protobuf.git", from: "2.5.0"),
    .package(url: "https://github.com/apple/swift-protobuf.git", from: "1.41.0"),
    // 09 票 hook 本机端点（HTTP/1）：grpc 传输层本就传递依赖它，这里显式声明直接用的产品
    .package(url: "https://github.com/apple/swift-nio.git", from: "2.105.0"),
    // 在哪些地址上听、放谁进来、配对码（几个应用共用的私有库，git submodule，见 docs/adr/0005）
    .package(path: "../remote-link"),
  ],
  targets: [
    .target(
      name: "HerdrBridgeKitProto",
      dependencies: [
        .product(name: "GRPCCore", package: "grpc-swift-2"),
        .product(name: "GRPCProtobuf", package: "grpc-swift-protobuf"),
        .product(name: "SwiftProtobuf", package: "swift-protobuf"),
      ]
    ),
    .target(
      name: "HerdrBridgeKit",
      dependencies: [
        "HerdrBridgeKitProto",
        .product(name: "RemoteLinkCore", package: "remote-link"),
        .product(name: "RemoteLinkHost", package: "remote-link"),
        .product(name: "GRPCCore", package: "grpc-swift-2"),
        .product(name: "GRPCNIOTransportHTTP2", package: "grpc-swift-nio-transport"),
        .product(name: "GRPCProtobuf", package: "grpc-swift-protobuf"),
        .product(name: "NIOCore", package: "swift-nio"),
        .product(name: "NIOPosix", package: "swift-nio"),
        .product(name: "NIOHTTP1", package: "swift-nio"),
      ]
    ),
    .target(
      name: "HerdrChatClient",
      dependencies: [
        "HerdrBridgeKitProto",
        .product(name: "RemoteLinkCore", package: "remote-link"),
        .product(name: "GRPCCore", package: "grpc-swift-2"),
        .product(name: "GRPCNIOTransportHTTP2", package: "grpc-swift-nio-transport"),
        .product(name: "GRPCProtobuf", package: "grpc-swift-protobuf"),
      ]
    ),
    .testTarget(
      name: "HerdrBridgeKitTests",
      dependencies: [
        "HerdrBridgeKit",
        "HerdrBridgeKitProto",
        .product(name: "RemoteLinkCore", package: "remote-link"),
        .product(name: "RemoteLinkHost", package: "remote-link"),
        .product(name: "GRPCCore", package: "grpc-swift-2"),
        .product(name: "GRPCNIOTransportHTTP2", package: "grpc-swift-nio-transport"),
      ],
      resources: [
        .copy("Fixtures/fake_claude.py"),
        .copy("Fixtures/fake_hc.py"),
        .copy("Fixtures/fake_tailscale.sh"),
        .copy("Fixtures/omp_probe_harness.mjs"),
        .copy("Fixtures/opencode_probe_harness.mjs"),
      ]
    ),
    .testTarget(
      name: "HerdrChatClientTests",
      dependencies: [
        "HerdrChatClient",
        // 恢复纪律测试要起真服务端（BridgeServer）走全链路（InMemory source，无子进程）
        "HerdrBridgeKit",
        .product(name: "RemoteLinkCore", package: "remote-link"),
        .product(name: "GRPCCore", package: "grpc-swift-2"),
        .product(name: "GRPCNIOTransportHTTP2", package: "grpc-swift-nio-transport"),
      ]
    ),
    // 对拍/排障小工具（工单 03 live 对拍用；05 票后也可当 dump 调试口）
    .executableTarget(
      name: "herdr-chat-dump",
      dependencies: ["HerdrBridgeKit", "HerdrBridgeKitProto"]
    ),
    // mac 菜单栏 app（部署入口，仅 macOS）：源码留在 mac/HerdrChatBridge，经 Sources 下的
    // 符号链接进包，与 swift test 共用同一份 .build；iOS 工程也引用本包，源文件以 #if os(macOS) 包住
    .executableTarget(
      name: "HerdrChatBridge",
      dependencies: [
        "HerdrBridgeKit",
        .product(name: "RemoteLinkCore", package: "remote-link"),
        .product(name: "RemoteLinkHost", package: "remote-link"),
      ],
      exclude: ["Info.plist"]
    ),
  ]
)
