# tailscale-feilian：让 bridge 同时走 Tailscale 和飞连

> 2026-12-17 写，当天实现并部署。第 11 节是实施记录；第 1–10 节保持写时的原样，作为这份工作的规格。起因：用户要 herdr-chat-bridge 也支持飞连，和 RemoteSync 一样两种网都能用。
> 这台 Mac 上 Tailscale 应用已经删了（用户 2026-12-12 说的；2026-12-17 实测 `/Applications/Tailscale.app` 不存在，`/usr/local/bin/tailscale` 只是个失效的包装脚本）。所以 bridge 现在只能绑回环。
> 实现的参照是 RemoteSync，在 `/Users/aa00930/Documents/Learn/macos/remotesync`，它的两种网在真机上走通过。下文 RemoteSync 的路径都相对这个根目录，herdr 的路径相对本仓库根目录。
> herdr 的现状读自 HEAD `3e3dedc`，RemoteSync 读自 `b33ade3` 之后，连接层此后没人动过。标「实测」的是量过或跑过的，标「推断」的是读代码得出的，没做对照。

Status: 两轮都已合并 main 并部署（2026-12-17：第一轮 main `e528183`、bridge 19:12；第二轮「飞连下一并监听局域网地址」main `1889488`、bridge 20:21）。四个取舍按第 6 节每条里的建议做法落地，**用户没有逐条拍板**（只说了「开始实现」）。APK 已装手机。待用户：真机核验、定「Tailscale 与飞连同时在线」做不做——见第 11 节。

## 1. 目标

Mac 上的 bridge 在两种网里都能被手机连上：

- Tailscale：行为和现在完全一样，包括 `tailscale whois` 这一层。
- 飞连：Mac 和手机都连着飞连，或者在同一个局域网里，手机能扫码连上。

不做的：协议不改。herdr 的鉴权令牌（`authorization` metadata）和 PairPayload 的字段都照旧。

## 2. herdr 现在卡在哪

四处把 Tailscale 写死了。都是读代码量的：

| 位置 | 现在的做法 | 飞连下的后果 |
| --- | --- | --- |
| `mac/HerdrChatBridge/BridgeRuntime.swift:151` 调 `checkListenHost`，定义在 `HerdrBridgeKit/Sources/HerdrBridgeKit/Whois.swift:51` | 监听地址不是回环时，必须是 `tailscale ip -4` 给的，否则写一条启动错误「监听 … 不是本机 Tailscale IPv4（tailscale ip -4），拒绝启动」，bridge 不起来。函数注释写明「绝不退回监听所有网卡」 | tailscale 命令跑不起来，`try?` 得到 nil，返回 false，只能绑回环 |
| `HerdrBridgeKit/Sources/HerdrBridgeKit/BridgeConfig.swift:22` | `listenHost` 默认是 `100.119.43.15`，这台 Mac 的 Tailscale 地址 | 飞连的地址不是它，每次重连还会变 |
| `HerdrBridgeKit/Sources/HerdrBridgeKit/AuthServerInterceptor.swift:61`，缓存在同文件 `PeerGate`（第 92 行） | 令牌对了以后，非回环来源都要过 `tailscale whois`，命令失败一律拒 | 没有 whois 可跑，手机的每个请求都被拒 |
| `mac/HerdrChatBridge/PairQrView.swift:82` | 配对码里放 `runtime.listenHost`，也就是上面那个 Tailscale 地址 | 手机存下的地址连不上 |
| `android/app/src/main/res/xml/network_security_config.xml` | 明文连接只对 `100.119.43.15` 放行 | Android 的这份配置写不了网段，Mac 换了地址，手机连明文都发不出去 |

另外三处只是文案：`android/app/src/main/kotlin/dev/local/herdrchat/ui/OnboardingScreen.kt` 第 36、82 行，`ios/HerdrChat/Features/OnboardingScreen.swift` 第 15 行，`ios/HerdrChat/Info.plist` 第 33 行的 `NSLocalNetworkUsageDescription`。

iOS 端没验证：`Info.plist` 第 25 到 29 行开的是 `NSAllowsLocalNetworking`，它覆不覆盖飞连的私网地址没测过。

## 3. RemoteSync 是怎么做的

规矩在 `design/SPEC.md`：§3.1「传输与准入」（第 38 到 52 行）、§3.6「配对二维码」（第 114 到 131 行）、§4 的「准入」「边界」「链路」三段（第 148 行起）、§4.3 里「打招呼」那一条。两端的规则文件里各有一条对应：`mac/AGENTS.md` 的「连接方式」「认对端」「打招呼」，`android/AGENTS.md` 的「连接方式与认对端」「手填的对方地址」。

### 3.1 准入：按来源地址判放不放行

`mac/Sources/RemoteSyncCore/Admission.swift`（62 行）和 `NetPolicy.swift`（122 行）。Android 是同一套逻辑，在 `android/app/src/main/kotlin/dev/local/remotesync/data/` 下的 `Admission.kt`、`NetPolicy.kt`。

每种网一个类型，登记在一处：

```swift
// Admission.swift 第 4 行
public protocol Admission: Sendable {
    func admits(_ address: String) -> Bool
    /// 不放行时回给对方的 403
    var rejection: ProtocolError { get }
}

// Admission.swift 第 54 行
public extension ConnectionMode {
    /// 这种连接方式下的网。加一种网只要加一个实现 Admission 的类型，在这里登记
    var network: any Admission {
        switch self {
        case .tailscale: TailscaleNetwork()
        case .feilian: FeilianNetwork()
        }
    }
}
```

网段的判法：

```swift
// NetPolicy.swift 第 105 到 116 行
/// 100.64.0.0/10
static func isTailscaleV4(_ v4: [UInt8]) -> Bool { v4[0] == 100 && (64 ... 127).contains(v4[1]) }

/// fd7a:115c:a1e0::/48
static func isTailscaleV6(_ v6: [UInt8]) -> Bool {
    Array(v6[0 ... 5]) == [0xfd, 0x7a, 0x11, 0x5c, 0xa1, 0xe0]
}

/// 10.0.0.0/8、172.16.0.0/12、192.168.0.0/16。飞连分给设备的虚拟地址取在公司自己选的私网网段里
static func isPrivateV4(_ v4: [UInt8]) -> Bool {
    v4[0] == 10 || (v4[0] == 172 && (16 ... 31).contains(v4[1])) || (v4[0] == 192 && v4[1] == 168)
}
```

接收端在请求头阶段就问它（`mac/Sources/RemoteSyncCore/HTTPServer.swift:242`）。准入做成闭包，每次请求现读设置，所以换了连接方式不用重启（`mac/Sources/RemoteSync/AppModel.swift:225`，Android 在 `RemoteSyncApp.kt:63`）：

```swift
guard let host = Self.remoteHost(channel.remoteAddress), network.admits(host) else {
```

经验：

- 飞连按私网三段放行，是实测出来的。飞连分给设备的是公司自己选的私网地址；两台在同一个局域网时也是这些网段。分到的不是私网地址时这种放行法没用。
- 两档互斥。选了飞连，Tailscale 网段的来源照样拒。回环两种都放行，给本机自测用。
- 飞连只分 IPv4，纯 IPv6 不算私网。
- 比地址前先规范化。双栈监听时回环来源是 `::ffff:127.0.0.1`，直接比字符串会和 `127.0.0.1` 对不上。看 `NetPolicy.canonicalAddress`（第 30 行）和 `IPv4.mapped`（第 68 行）。herdr 现有的 `isLoopbackIP`（`Whois.swift:47`）已经把这三种写法都列了。
- 给配置加「连接方式」这个键时，解不出来不能让整份配置作废，否则令牌会被换掉、配过对的设备全失效。看 `mac/Sources/RemoteSyncCore/Models.swift:206` 起的 `init(from:)`，用的是 `decodeIfPresent` 加缺省值。

用例：`mac/Tests/RemoteSyncCoreTests/AdmissionTests.swift`、`NetPolicyTest`（在 `ProtocolTests.swift` 里），Android 的 `AdmissionTest.kt`。两端是同一组输入和期望值，可以照搬。

### 3.2 本机在哪种网上、地址是什么

`mac/Sources/RemoteSyncCore/NetworkLink.swift`（261 行）、`LocalAddresses.swift`（86 行）、`TailscaleStatus.swift`（跑 `tailscale status --json`）。Android 在 `data/NetworkLink.kt` 和 `data/LinkAddresses.kt`。

对外报哪个地址，两端规则一样：

```kotlin
// android/app/src/main/kotlin/dev/local/remotesync/data/LinkAddresses.kt 第 31 到 41 行
fun of(interfaces: List<InterfaceAddress>, defaultInterface: String? = null): LinkAddresses {
    val tunnel = interfaces.firstOrNull { isTunnel(it.name) && NetPolicy.isPrivateIPv4(it.address) }
    val lan = interfaces.firstOrNull { it.name == defaultInterface && NetPolicy.isPrivateIPv4(it.address) }
        ?: interfaces.firstOrNull { !isTunnel(it.name) && NetPolicy.isPrivateIPv4(it.address) }
    return LinkAddresses(
        tunnelPrivate = tunnel?.address,
        lanPrivate = lan?.address,
        hasPrivate = tunnel != null || lan != null,
        tailscale = interfaces.map(InterfaceAddress::address).filter(NetPolicy::isTailscaleAddress),
    )
}
```

Mac 读网卡用 `getifaddrs`，取默认网卡用 `SCDynamicStore`，都在 `LocalAddresses.swift`。

经验：

- 先隧道网卡，后普通网卡。隧道网卡的名字，Mac 上是 `utun*`，Android 上是 `tun*` 或 `ppp*`。
- 普通网卡要先取当前默认网络那张。手机上蜂窝的地址也是私网地址，不这样它会排在 Wi-Fi 前面。
- 飞连读不到自己的状态。「连没连上」只能看有没有私网地址（`LocalAddresses.hasPrivate`）。
- 按连接方式分叉的逻辑全收进两种链路的类型，调用方只问 `link.ownAddress()` 这类方法，不自己判断是哪种网。
- 界面问链路时要保持对连接方式的观察。Android 上链路是 `StateFlow`，页面用 `collectAsStateWithLifecycle` 订阅；Mac 上 `model.link`（`AppModel.swift:177`）是读设置的计算属性。不这样做，开着页面切方式文字不会换。这一条是测试抓出来的。

### 3.3 认对端：按令牌认，跟住会变的地址

飞连能用的关键。`mac/Sources/RemoteSyncCore/Stores.swift` 第 161 到 190 行：

```swift
// Stores.swift 第 166 行起，注释是原文
/// 认对端（SPEC §3.1），发消息、传文件、取截图和 /v1/info 走同一条路：先按发送方令牌头认，
/// 认出而来源地址是没见过的就把它挪过去——飞连的地址每次重连都会变，靠这一条跟住对端；
/// 没带头或对不上，再按来源地址认（旧版本的对端）；都对不上就是没配过对
public func peer(senderToken: String?, from address: String) throws -> Peer {
    if let token = senderToken.map(Tokens.normalize), !token.isEmpty, let matched = peer(matchingToken: token) {
        let known = NetPolicy.sameAddress(matched.host, address)
            || (matched.addresses ?? []).contains { NetPolicy.sameAddress($0, address) }
        if !known {
            try move(id: matched.id, to: address)
            return peers.first { $0.id == matched.id } ?? matched
        }
        return matched
    }
    guard let byAddress = peer(matchingAddress: address) else { throw ProtocolError.unauthorized }
    return byAddress
}

/// 把一条对端挪到新地址：host 换成规范形式的新地址，addresses 换成只有它
public func move(id: UUID, to address: String) throws {
    guard let index = peers.firstIndex(where: { $0.id == id }) else { return }
    let canonical = NetPolicy.canonicalAddress(address)
    peers[index].host = canonical
    peers[index].addresses = [canonical]
    try persist()
}
```

发送方每个请求带两个头（`mac/Sources/RemoteSyncCore/PeerClient.swift` 第 21 到 33 行，Android 在 `net/PeerClient.kt` 第 44、46 行）：

```swift
client = HTTPClient(
    baseURL: { HTTPClient.baseURL(host: peer.host, port: peer.port) },
    headers: {
        var headers: [String: String] = [:]
        if !peer.token.isEmpty { headers["Authorization"] = "Bearer \(peer.token)" }
        let token = ownToken()
        if !token.isEmpty { headers["X-RemoteSync-From"] = token }
        return headers
    },
    session: session
)
```

接收端取这个头在 `mac/Sources/RemoteSyncCore/RouteTable.swift:57`。Android 对应 `data/PeerStore.kt` 第 38 行的 `identify`、第 52 行的 `reattach`。

经验：

- 两个头是两个令牌。`Authorization` 是接收方的，`X-RemoteSync-From` 是发送方自己的。herdr 只有前一个。
- 认对端靠令牌，不靠地址。地址只用来发现「变了」。
- 令牌比较用常量时间（`Tokens.swift`）。
- 局限（写在 §3.1）：一台设备的令牌，和它配过对的设备都知道。要彻底拒绝某台设备，得重新生成令牌。

### 3.4 打招呼：地址变了，对方怎么跟上

定时向对端发一次 `GET /v1/info`，带上那两个头，对方认出来就记下新地址。`mac/Sources/RemoteSyncCore/Announcer.swift`（97 行）：

```swift
// 第 39 到 51 行
public func start() {
    guard loop == nil else { return }
    loop = Task { [weak self] in
        guard let self else { return }
        await self.announceOnce()
        lastAddress = await currentAddress()
        while !Task.isCancelled {
            try? await Task.sleep(for: interval)
            await announceIfTheAddressChanged()
        }
    }
}

// 第 86 到 95 行
private func announceIfTheAddressChanged() async {
    if probesEveryRound() {
        await announceOnce()
        return
    }
    let current = await currentAddress()
    guard let current, current != lastAddress else { return }
    lastAddress = current
    await announceOnce()
}
```

Android 在 `net/Announcer.kt`，触发点是 `service/ReceiveService.kt` 第 35 到 48 行，注册系统的默认网络回调。

经验：

- Tailscale 下本机地址变了才发。飞连下每一轮都发，间隔 30 秒，因为飞连没有可查的状态，这一次通没通就是对端在不在。
- 一轮 5 秒超时，发不出去什么都不做。
- 两台同时换了地址，打招呼到不了对方，只能重新扫码。
- 这套机制对 herdr 只解决一半（推断）。herdr 是单向的，手机连 Mac。手机换了地址不要紧，Mac 换了地址手机无从得知。

### 3.5 配对码

`mac/Sources/RemoteSync/AppModel.swift:265`：

```swift
/// 配对二维码的内容（SPEC §3.6）：主机是这台设备在当前这种网上的地址
var pairCode: PairCode? {
    guard let host = link.pairHost else { return nil }
    return PairCode(host: host, port: config.config.port, deviceName: config.config.deviceName)
}
```

经验：

- 码只负责把地址递过去，不是鉴权通道。里面不放令牌。
- 放 IPv4，不放 MagicDNS 名，Android 不一定解析得了。
- 当前这种网上没有可用地址时，不显示码，写一句该怎么办。
- IPv6 字面量进地址要加方括号（`HTTPClient.bracketed`）。

### 3.6 明文连接

RemoteSync 的 Android 端在清单里全局放开明文，靠服务端的准入挡来源：`android/app/src/main/AndroidManifest.xml:38` 的 `android:usesCleartextTraffic="true"`。

## 4. 可以直接拷的文件

| RemoteSync | 外部依赖 | 搬过来要改什么 |
| --- | --- | --- |
| `mac/Sources/RemoteSyncCore/NetPolicy.swift` | 无 | 基本原样 |
| `mac/Sources/RemoteSyncCore/Admission.swift` | `ProtocolError` 3 处、`ConnectionMode` 1 处 | `rejection` 的类型换成 herdr 的 `RPCError(code: .permissionDenied, …)`；`ConnectionMode.network` 换成 herdr 判出来的是哪种网 |
| `mac/Sources/RemoteSyncCore/LocalAddresses.swift` | `NetPolicy.isPrivateIPv4` | 原样可用，和 herdr 的 `tailscaleIPv4()` 拼成「本机在这种网上的地址」 |
| `mac/Tests/RemoteSyncCoreTests/AdmissionTests.swift`、`LocalAddressesTests.swift`、`ProtocolTests.swift` 里的 `NetPolicyTest` | | 用例表照搬 |

用不上的：`HTTPServer`、`RouteTable`、`HTTPClient`、`Endpoint`（herdr 走 gRPC），`NetworkLink.swift` 里跟 RemoteSync 界面绑定的那部分（文案、在线状态、诊断）。

RemoteSync 这三个文件是连接层，受它自己的守卫测试约束（`mac/Tests/RemoteSyncCoreTests/ArchitectureTests.swift`）：不许提业务的名字。2026-12-17 实测这三个文件里只有 `Admission.swift` 认识两个外部名字。

## 5. 对不上的地方

- herdr 走 gRPC。准入挂进已有的 `AuthServerInterceptor` 和 `PeerGate`，挂载点在 `HerdrBridgeKit/Sources/HerdrBridgeKit/BridgeServer.swift:117`。
- RemoteSync 的连接方式是用户在设置里选的（每台设备各选各的），不自动判。herdr 这边建议自动判：`tailscale ip -4` 读得到地址就是 Tailscale，否则看本机有没有私网地址，有就是飞连。要不要也给个手选的入口，开工前定。
- 绑地址的方向相反。herdr 绑不上 Tailscale 地址就拒绝启动，RemoteSync 绑任意地址靠准入挡。见第 6 节。
- 飞连下 herdr 只有一个令牌可用。RemoteSync 的「发送方令牌头」是为双向认对端设计的，herdr 是单向的，用不上。

## 6. 要用户定的四个取舍

1. **飞连下绑哪个地址。** 建议：绑本机在当前这种网上的地址。Tailscale 下照旧，飞连下绑飞连分给 Mac 的私网地址，没有就退回局域网的。地址变了重新绑。这样保住「绝不监听所有网卡」。代价是 Mac 重连飞连后监听要重来一次。另一个做法是绑所有网卡、全靠准入挡，RemoteSync 就是这样，省事，但和 herdr 现在的纪律相反。
2. **飞连下的鉴权强度。** whois 认得出是不是你自己的账号，飞连下没有东西可查，只能认「令牌对，并且来源在私网网段里」。这比 whois 弱。RemoteSync 接受了这个取舍。建议接受，并在连接失败的说法里写明当前是哪种网。
3. **Android 的明文放行范围。** 建议照 RemoteSync，在清单里全局放开，靠准入挡。保守的做法是只放行几个具体的私网地址，但 Android 的配置写不了网段，地址一变就得跟着改。
4. **Mac 的地址变了，手机怎么知道。** 建议：重新扫码。这是 RemoteSync 两台同时换地址时的做法。要让手机自动跟上，得让手机也监听、Mac 反过来打招呼，改动大得多。

## 7. 怎么验

单测：

- 准入和地址规范化的用例表照搬 RemoteSync 的，两端同一组。
- `AuthInterceptorTests.swift` 加飞连的几条：来源在私网网段、令牌对，放行；来源在私网网段、令牌错，拒；来源在 Tailscale 网段而当前是飞连，拒；Tailscale 下原有的 whois 用例一条不能变。
- 启动校验：tailscale 不可用、本机有私网地址时能启动；两样都没有时仍按现在的方式处理。

真机，按 RemoteSync 的 `README.zh-CN.md`「联调验收」的思路走：

1. Mac 连上飞连，启动 bridge，确认绑的是飞连的地址，二维码里也是它。
2. 手机连着飞连扫码，发一条消息。
3. Mac 重连飞连，地址变了：按第 6 节第 4 条的处理验一遍。
4. 回归：在有 Tailscale 的机器上确认 whois 那条路没变。这台 Mac 验不了这一条。
5. 两台在同一个办公室 Wi-Fi、都不开飞连，也连一次。

iOS 先单独验一件事：`NSAllowsLocalNetworking` 开着时，到私网 IP 的明文 gRPC 通不通。不通要加 `NSAllowsArbitraryLoads` 或改用别的放行方式。

## 8. RemoteSync 在真机上量到的事实

2026-12-12 到 12-14，来自 RemoteSync 那边的记录：

- Mac 的飞连地址是 `192.168.58.204`，手机在 `192.168.56.0/22` 里。
- 手机重连飞连后，地址从 `192.168.56.187` 变成 `192.168.57.128`。Mac 没做任何事，靠打招呼自己跟上了。
- 手机开着飞连时，到 Mac 的 Wi-Fi 地址超时。所以配对码优先放隧道网卡上的地址。
- 同一个办公室 Wi-Fi（`172.28.96.0/23`）下，不靠飞连也直通。
- 验过的：配对、文字双向、文件从 Mac 到手机、手机换地址后 Mac 跟住。手机到 Mac 的文件没验。

## 9. RemoteSync 自己还没做干净的

- Android 只注册了默认网络的 `onAvailable`。只换地址的重连可能不触发回调，所以飞连下才改成每 30 秒发一轮。这是读代码的推断，真机上没碰到过。
- `AnnouncerTests` 里有一条时序用例，高负载下整组并跑会红，单独跑绿。原因写在 `mac/AGENTS.md` 里，还没修。
- 「删没人用的代码、拆重复块」那一块没做。清单放在 `/private/tmp` 里，重启已经丢了。

## 10. 建议的阅读顺序

1. 本仓库 `AGENTS.md`、`HANDOFF.md`，再是第 2 节列的 herdr 五处。
2. RemoteSync `design/SPEC.md` 的 §3.1 和 §3.6。
3. RemoteSync `mac/Sources/RemoteSyncCore/Admission.swift`、`NetPolicy.swift`、`LocalAddresses.swift`，连 `mac/Tests/RemoteSyncCoreTests/AdmissionTests.swift` 一起看。
4. 想理解「地址会变」怎么处理的，再读 `Stores.swift` 第 161 到 190 行和 `Announcer.swift`。

## 11. 实施记录（2026-12-17）

落地在分支 `feature/tailscale-feilian`，合并 main 时快进到 `e528183`（7 个提交）。bridge 19:12 从 main 部署；APK 19:10 从 main 出，当时设备没连，19:20 装上了手机。

**做了什么**

- 新概念「bridge 所在的网」（`BridgeNetwork`：Tailscale / 飞连），自动判、不让用户选。每种网一份准入（`Admission` / `TailscaleNetwork` / `FeilianNetwork`），地址解析与网段判定在 `NetPolicy`，本机地址在 `LocalAddresses`——这三样连同用例表照搬 RemoteSync。
- 鉴权拦截器先按来源网段准入，再走这种网自己的对端校验：Tailscale 照旧 whois，飞连没有。原有 8 条 whois 用例一字未改。
- 监听方案（`ListenPlan`）取代 `checkListenHost`：`listenHost` 的默认值从写死的 `100.119.43.15` 改成自动判定；配置里写死的地址得是回环，或本机在当前这种网上的地址。只写端口（`":7790"`）等于不写主机。
- 地址变了跟着换：`NetworkAddressWatcher` 盯系统里网卡 IPv4 的变化（没有定时器），`Coalescer` 让重判一次只判一件，`relisten` 先起新的再停旧的。菜单与配对二维码的说明跟着网走。
- Android 清单全局放开明文、删掉按地址放行的 xml；双端文案改成网络中性。协议与 `PairPayload` 没改。
- 文档：技术方案 §1 / §5.1 / §7.2 / §7.5 / §8 / §9 第 16 条，ADR 0003，术语表「网」「准入」。

**有意的决定与偏离**

1. 第 6 节的四个取舍按每条里的建议做法落地；第 5 节「要不要也给个手选的入口」按「不做入口、配置里写死监听地址即可」处理。这些都**没有经用户逐条拍板**（用户只说了「开始实现」）。ADR 0003 因此不写「用户拍板」，只写「按 handoff 建议做法落地」。
2. 第 6 节第 2 条「在连接失败的说法里写明当前是哪种网」只落在 Mac 上：菜单的监听行带「· 飞连 / · Tailscale」、日志、`PERMISSION_DENIED` 的说法。Android 的失败提示是网络中性的文案，不呈现 bridge 的原话。
3. 「地址变了会叫」只有生命周期用例：`SCDynamicStoreNotifyValue` 送不到别的会话的监听者（精确键、正则键、私有键都试过），真让网卡地址变要 root 或会打断网络。真机上留给用户核验。
4. 照搬时去掉了 herdr 用不上的部分：`NetPolicy.lies`、`TailscaleNetwork.contains`、`LocalAddresses.hasPrivate`（评审指出）。`canonicalAddress` / `sameAddress` 留着——写死的监听地址与网卡地址比较时要用。
5. iOS 只改文案，`NSAllowsLocalNetworking` 没动；到私网地址的明文 gRPC 没在真机上验。
6. Tailscale 那条路在这台 Mac 上没法回归（应用已删），只有原有单测兜着。

**验证**

- Swift 全量 `--no-parallel`：799 条绿（75 + 724），在返修代码 `9137f59` 上；之后的 `e528183` 只改了一条测试的写法，那组单独连跑 8 遍绿。
- Android 全量 601 条绿（含截图比对）。spotless 红的是 main 上原有的 3 个历史未格式化文件（`AgentKind.kt`、`ChatStoreTest.kt`、`ProtoMappingTest.kt`），不在这次改动里。
- 两轴评审合并前一次。规范轴 REQUEST-CHANGES：P1 ×2（地址变化的重判没有单飞，两件同时判会各起一个服务端；技术方案 §7.5 与 `android/README.md` 漏改）、P3 ×5。规格轴 APPROVE-WITH-NITS：P2 ×1（同一条并发问题）、P3 ×4。返修 `9137f59` 后两位评审员窄范围复审均通过。没有做变异验证。
- 部署后对真实 bridge：`lsof` 见 `192.168.56.114:7790`；日志 `bridge 启动：192.168.56.114:7790（飞连；…）`；从这个地址带令牌 Watch 拿到快照（10 agents / 11 spaces；来源是本机的私网地址、不是回环），错令牌 `UNAUTHENTICATED`。APK 包内清单核实 `usesCleartextTraffic=true`、没有 `networkSecurityConfig`。

**第 7 节的真机清单，现在的状态**

1. Mac 连上飞连启动、二维码里是飞连地址：前一半核过（监听地址、日志）；二维码窗口没有人看过，里面放的是同一个地址。
2. 手机连着飞连扫码发消息：待用户（APK 已装）。
3. Mac 重连飞连、地址变了：待用户；自动化只钉了生命周期。
4. 在有 Tailscale 的机器上回归 whois：这台 Mac 验不了。
5. 同一个办公室 Wi-Fi、都不开飞连：第一轮部署后拿真机试，连不上（下面第二轮的起因）；第二轮部署后 Mac 这头核过局域网地址已监听、带令牌能 Watch，手机那头待用户。

iOS 的单独验证：没做。

## 12. 第二轮实施记录（2026-12-17 晚）：飞连下一并监听局域网地址

落地在分支 `feature/tailscale-feilian-lan`（worktree `../herdr-tailscale-feilian`，已删），合并 main 时快进到 `1889488`（`4738e24` + 评审返修 `0420519` + 文档 `0efee21` + 小项收紧 `8bffac9` + 测试注释 `1889488`）。bridge 20:21 从 main 部署。Android 没改，手机上 19:20 装的那个包不用换。

**起因**

第 11 节的真机清单第 5 条：手机连着办公室 Wi-Fi、没开飞连，ping 不通 Mac 的隧道地址，局域网地址上 7790 被拒。一个地址伺候不了手机的两种状态——开着飞连时到不了 Mac 的局域网地址，没开时到不了隧道地址（2026-12-17 手机实测）。第 6 节第 1 条的建议（绑飞连分给 Mac 的那个地址）只顾到了开着飞连的一半。

**做了什么**

- 飞连下隧道地址与局域网地址都绑：每个地址各一个服务端（同一套源与鉴权）。Tailscale 下不绑局域网地址，行为与原来一样。
- `relisten` 改成按一组地址对齐：先起缺的、再停多余的；缺的有一个起不来，这一轮新起的都停掉、原来的不动。
- 配对二维码窗口按手机开没开飞连分两张（码里放隧道地址 / 局域网地址）；说明与码里的地址一致（隧道 → 手机开飞连；局域网 → 同一个局域网、都不用开飞连），码里的地址变了二维码跟着重建。菜单多一行「局域网也听着」。
- 协议与 `PairPayload` 没改，Android 没改。

**有意的决定与偏离**

1. 局域网地址取当前默认网络那张网卡上的私网 IPv4，没有就取普通网卡上第一个（照搬 RemoteSync）。多网卡的 Mac（有线 + Wi-Fi、虚拟网卡）上可能不是手机到得了的那个——没验过；`listen` 里写死地址可以绕开。
2. 手机存的还是一个地址，开关飞连仍要重新扫码（第 6 节第 4 条不变）。「Tailscale / 飞连 / 局域网同时都在线、手机存一个地址随便切」没做：现在 Tailscale 与飞连仍是二选一，要改配对码或手机端，等用户说做不做（用户问过「两套同时能用难写吗」，答不难）。**2026-12-18 已做成**（用户说「做成同时在线，可以设置优先级吗」），记录在 `.scratch/multi-network/spec.md`。
3. 写死回环地址时二维码的说明改成「手机连不上」（顺手，规格没要求）。
4. 配对二维码窗口没有人眼看过：mac app 没有界面测试，这轮两条评审发现（码不随局域网地址重建、说明让手机开飞连）都是读代码修的。

**验证**

- Swift 全量 `--no-parallel`：807 条绿（75 + 732），在 `1889488` 上；比第一轮多的 8 条是这轮的新用例。iOS `xcodebuild` 通过。
- 并行跑全量时掉过几条时序用例（三次分别掉 `ProjectedBranchesTests` 1 条、22 条（当时 iOS 编译与评审员同时在跑）、`OmpQuestionLoopbackTests` 4 条）。`ProjectedBranchesTests` 与 `OmpQuestionLoopbackTests` 在 main 与本分支上各单独连跑 3 遍都绿，文件是 12-03 / 12-07 的、不在这次改动里——「既有的负载敏感」是推断。这轮自己的 `RelistenTests` 在那次高负载下掉过 2 条：探活超时写成了 3 秒（其它回环用例都是 15 秒），已对齐。
- 两轴评审一次：规格轴 REQUEST-CHANGES——P1 局域网地址变了二维码不重建、P2 只有局域网时说明却让手机开飞连、P3 ×2；规范轴 APPROVE-WITH-NITS。返修 `0420519` 后两位评审员窄范围复审均通过，另给的 2 条 P3 在 `8bffac9` 里收紧。
- 变异验证 3 处（`hostIsTunnel` 在自动判定与写死地址两条路径上的三处赋值各自改坏）全杀。
- 部署后对真实 bridge：`lsof` 见 `192.168.56.114:7790` 与 `172.28.96.235:7790` 是同一个进程；日志 `bridge 启动：192.168.56.114:7790 · 172.28.96.235:7790（飞连；…）`；两个地址各带令牌 Watch 拿到快照（11 agents / 11 spaces）、错令牌 `UNAUTHENTICATED`；起来 3.5 小时后 CPU 0%、80MB，日志里没有报错与重听。

**真机清单第 5 条，现在的状态**：Mac 这头核过局域网地址已监听、带令牌能 Watch；手机那头待用户——部署时手机没插（adb 列表为空）。
