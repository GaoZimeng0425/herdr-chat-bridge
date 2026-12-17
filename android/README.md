# HerdrChat (Android)

Kotlin + Jetpack Compose。协议类型在 `app/src/main/kotlin/dev/local/herdrchat/net/Frame.kt`，
测试直接读仓库根 `protocol/fixtures/`。

## 首次构建

```sh
gradle wrapper --gradle-version 8.11.1   # 生成 wrapper（一次性）
./gradlew :app:assembleDebug
./gradlew :app:testDebugUnitTest         # 含 fixtures 解码测试
```

命令行跑 gradle 前要指 JDK（本机 Homebrew 的 JDK 没进系统 java_home）：
`export JAVA_HOME=/opt/homebrew/opt/openjdk@17`。Android Studio 自带 JBR，不受影响。

或直接用 Android Studio 打开本目录。

## 注意

- 明文 gRPC 在清单里全局放开（`AndroidManifest.xml` 的 `usesCleartextTraffic`），不再按 Mac 的地址逐个放行；
  能连谁由 bridge 那头的来源准入把（`docs/技术方案.md` 第 5.1 节）。
- 配对码里的 `hosts` 是这台 Mac 全部能连的地址（multi-network，按优先级排）。app 把它们都存下，先试上次连上的那个，
  6 秒内没就绪就换下一个（`net/AddressRotation`、`GrpcBridgeClient`），连上的记住（设置页显示的就是它）；小部件刷新
  同样挨个试。手输的单个地址等价于只有一个地址的名单。没升级的 app 只认排第一的那个。
- 部署用 `adb install -r app/build/outputs/apk/debug/app-debug.apk`。
