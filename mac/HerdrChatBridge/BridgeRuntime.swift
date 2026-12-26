#if os(macOS)
import Foundation
import HerdrBridgeKit
import SwiftUI

/// 单进程 bridge 运行时（05 票收编）：HcClient + Agent/Chat source + gRPC 服务端 +
/// 两个本机端点（权限确认 hook、Mods 上报）全在 app 进程内，随菜单启停。替代 BridgeProcess 的「壳 + 子进程
/// 自愈」体系——崩溃面缩到本进程；hc 连接层的死亡重连由 HcClient 自己监督。
@MainActor
final class BridgeRuntime: ObservableObject {

  /// hc 连接状态：nil = 未启动；true/false = up/down（菜单栏图标与文案驱动）。
  @Published private(set) var hcUp: Bool?
  @Published private(set) var agentsCount = 0
  @Published private(set) var terminalsCount = 0
  @Published private(set) var listen: String?
  @Published private(set) var listenPort: Int?
  /// 当前按哪个监听方案在听（tailscale-feilian）：bridge 所在的网、对外报的地址、一并监听的局域网地址都在它身上——
  /// 菜单与配对二维码照着它画。nil = 没在运行。本机的地址去了还没回来时它还在（服务端仍绑在旧地址上），
  /// 那会儿上面两个是 nil，能不能连看它们。
  @Published private(set) var listenPlan: ListenPlan?
  @Published private(set) var startupError: String?
  @Published private(set) var hcVersionText = ""
  /// PermissionRequest hook 是否装在用户 Claude 配置里（09 票，菜单安装/卸载入口驱动）。
  @Published private(set) var hookInstalled = false
  @Published private(set) var hookError: String?
  /// 探头在菜单上的状态（Mods 是 Claude Code 的那一个，mods-live-channel 04；omp 探头是 agent-adapters 05，opencode 插件是 10）：
  /// 装没装、落盘的版本、正在装 / 卸、失败原因。
  @Published private(set) var probes: [ProbeSlot] = []

  let bridgeVersion: String = {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
  }()
  /// 鉴权拦截器同步读的版本对（响应 metadata x-bridge-version / x-hc-version）。
  private lazy var versionBox = VersionBox(bridge: bridgeVersion)

  private var hcClient: HcClient?
  private var agentsSource: HcAgentSource?
  /// 每个监听地址各一个服务端（tailscale-feilian：飞连下隧道与局域网各一个）。
  private var listeners: [Listener] = []
  /// 换地址重听要的东西（tailscale-feilian，当前方案在 ``listenPlan``）。
  /// 启动 / 停止各加一：换地址重听等它回来的这一会儿 bridge 若被停了，凭它认出来。
  private var startGeneration = 0
  /// 同一套源与鉴权换个地址再起一次的起法
  private var serve: (@Sendable (ListenPlan, String) async throws -> BridgeServer)?
  /// 判方案用的配置与 tailscale 的路径
  private var listenConfig = BridgeConfig()
  private var tailscaleBinary = "tailscale"
  /// 网卡的 IPv4 地址变了 → 重判监听方案
  private var addressWatcher: NetworkAddressWatcher?
  /// 地址变化的通知一次只判一件：判的时候（跑 tailscale 子进程、起服务端）又来了通知，合并成「判完再判一遍」。
  /// 不这样的话两件同时判会各起一个服务端。
  private let addressChanges = Coalescer()
  private var approvals: PendingApprovals?
  private var hookEndpoint: HookEndpoint?
  private var modsEndpoint: ModsIngestEndpoint?
  /// 上报入口的口令与 omp、opencode 的适配器（agent-adapters 05、10）：探头的报到从同一个入口按 agent 种类分过来。
  private var modsToken: String?
  private var ompAdapter: OmpAdapter?
  private var opencodeAdapter: OpencodeAdapter?
  private var dropOmpFollow: (@Sendable () async -> Void)?
  private var dropOpencodeFollow: (@Sendable () async -> Void)?
  private var dropApprovalsFollow: (@Sendable () async -> Void)?
  private var dropLiveFollow: (@Sendable () async -> Void)?
  let hookInstaller = PermissionHookInstaller.standard()
  /// Mods 安装器：源 = 打进 app 的那份（`Contents/Resources/mods/`，`mac/build.sh` 放进去的）；GUI 进程的 PATH 很短，
  /// `claude` 先在常规位置找。
  let modsInstaller = ModsInstaller.standard(
    source: Bundle.main.resourceURL?
      .appendingPathComponent("mods/\(ModsLocation.pluginName)")
      ?? URL(fileURLWithPath: Bundle.main.bundlePath + "/Contents/Resources/mods/\(ModsLocation.pluginName)"),
    claudeCommand: [
      BridgeRuntime.resolveBinary("claude", extra: [
        FileManager.default.homeDirectoryForCurrentUser.path + "/.bun/bin/claude",
        "/usr/local/bin/claude", "/opt/homebrew/bin/claude",
      ])
    ],
    log: { LogSink.shared.write($0) })
  /// omp 探头与 opencode 插件的安装器（agent-adapters 05、10）：源同样是打进 app 的那份（`Contents/Resources/probes/<agent>/`）；
  /// 语法检查要 bun（两个 agent 都跑在它上面），先在常规位置找。
  private static let bun = BridgeRuntime.resolveBinary("bun", extra: [
    FileManager.default.homeDirectoryForCurrentUser.path + "/.bun/bin/bun",
    "/opt/homebrew/bin/bun", "/usr/local/bin/bun",
  ])
  private static func bundledProbe(_ agent: String) -> URL {
    Bundle.main.resourceURL?
      .appendingPathComponent("probes/\(agent)")
      ?? URL(fileURLWithPath: Bundle.main.bundlePath + "/Contents/Resources/probes/\(agent)")
  }
  let ompInstaller = ProbeInstaller.omp(source: BridgeRuntime.bundledProbe("omp"), runtime: BridgeRuntime.bun, log: { LogSink.shared.write($0) })
  let opencodeInstaller = ProbeInstaller.opencode(
    source: BridgeRuntime.bundledProbe("opencode"), runtime: BridgeRuntime.bun, log: { LogSink.shared.write($0) })
  /// 菜单里的几种探头，照这个顺序画：Mods、omp 探头、opencode 插件。各家的事实与装卸都记在它自己身上。
  private lazy var probeKinds: [ProbeKind] = [
    ProbeKind(
      id: "mods", agentKind: "claude-code", title: "Mods", agent: "Claude Code",
      notInstalledHint: "Mods 未安装 · 新开的 Claude Code 会话没有实时内容",
      manifestMissingHint: "Mods 已登记，但文件缺失 · 重启 app 会补上",
      status: { [modsInstaller] in modsInstaller.status() },
      install: { [modsInstaller] in try await modsInstaller.ensureInstalled() },
      uninstall: { [modsInstaller] in try await modsInstaller.uninstall() },
      installer: nil),
    ProbeKind(
      id: "omp", agentKind: "omp", title: "omp 探头", agent: "omp",
      notInstalledHint: "omp 探头未安装 · 手机上看不到 omp 会话",
      manifestMissingHint: "omp 探头已落盘，但清单缺失 · 重启 app 会补上",
      status: { [ompInstaller] in ompInstaller.status() },
      install: { [ompInstaller] in try await ompInstaller.ensureInstalled() },
      uninstall: { [ompInstaller] in try await ompInstaller.uninstall() },
      installer: ompInstaller),
    ProbeKind(
      id: "opencode", agentKind: "opencode", title: "opencode 插件", agent: "opencode",
      notInstalledHint: "opencode 插件未安装 · 手机上看不到 opencode 会话",
      manifestMissingHint: "opencode 插件已落盘，但清单缺失 · 重启 app 会补上",
      status: { [opencodeInstaller] in opencodeInstaller.status() },
      install: { [opencodeInstaller] in try await opencodeInstaller.ensureInstalled() },
      uninstall: { [opencodeInstaller] in try await opencodeInstaller.uninstall() },
      installer: opencodeInstaller),
  ]
  private var dropHcState: (@Sendable () async -> Void)?
  private var dropHcChange: (@Sendable () async -> Void)?
  private let log = LogSink.shared

  init() {
    probes = probeKinds.map { ProbeSlot(kind: $0) }
  }

  var running: Bool { !listeners.isEmpty }

  var hcLabel: String {
    if let startupError { return startupError }
    guard running else { return "未运行" }
    guard let hcUp else { return "连接中…" }
    if hcUp {
      return hcVersionText.isEmpty ? "已连接 hc" : "已连接 hc \(hcVersionText)"
    }
    return "hc 重连中…"
  }

  // MARK: - 启停

  func start() async {
    guard listeners.isEmpty else { return }
    startGeneration += 1
    startupError = nil
    refreshHookInstalled()
    // 升级后旧脚本或 settings.json 里的 timeout 可能落后于当前版本，装着就刷新
    do {
      try hookInstaller.refreshIfInstalled()
    } catch {
      log.write("hook: 刷新安装失败：\(error)")
    }
    // 探头（Mods 自 mods-live-channel 04，omp 探头自 agent-adapters 05）：启动时确保装着且是打进 app 的版本——要跑
    // 外部命令，不挡 bridge 起来
    refreshProbeStatuses()
    Task { await ensureProbesInstalled() }
    let config = BridgeConfig.load()
    listenConfig = config

    // 监听方案（技术方案 §7.2，multi-network）：自动判本机在哪些网上，有哪种网绑哪个；
    // GUI 进程的 PATH 很短，tailscale 先解析成绝对路径
    tailscaleBinary = Self.resolveBinary("tailscale", extra: [
      "/usr/local/bin/tailscale", "/opt/homebrew/bin/tailscale",
    ])
    let plan: ListenPlan
    switch await resolveListenPlan(config) {
    case .success(let it):
      plan = it
    case .failure(let refusal):
      startupError = refusal.message
      log.write(refusal.message)
      return
    }

    do {
      let token = try TokenStore.ensureToken()
      let hc = HcClient(options: .init(
        command: config.hcCommand,
        log: { LogSink.shared.write($0) }
      ))
      // 挂起审批表（stateless-bridge 10）：hook 端点写入、Open 流订阅、设备作答取出
      let approvals = PendingApprovals(options: .init(log: { LogSink.shared.write($0) }))
      self.approvals = approvals
      // 实时会话台（mods-live-channel 02）：Mods 的上报按会话号存在这里，Open 流从它取重放与增量。
      // 配套版本 = 打进 app 的那份 plugin.json（mods-outdated）：会话里的 Mods 版本与它不符时报「版本旧」
      let live = LiveSessions(hc: hc, options: .init(
        log: { LogSink.shared.write($0) }, expectedModsVersion: modsInstaller.status().bundledVersion))
      // 适配器登记处（agent-adapters 01）：按终端的 agent 种类分派会话内容；omp、opencode 的适配器靠探头对号（05、10）
      let omp = OmpAdapter(hc: hc, log: { LogSink.shared.write($0) })
      ompAdapter = omp
      let opencode = OpencodeAdapter(hc: hc, log: { LogSink.shared.write($0) })
      opencodeAdapter = opencode
      let adapters = AdapterRegistry([
        ClaudeAdapter(
          hc: hc, live: live,
          hasTranscript: { pid in resolveSession(pid: pid)?.transcriptPath != nil }),
        omp,
        opencode,
      ])
      let agents = HcAgentSource(
        hc: hc,
        bridgeVersion: bridgeVersion,
        pendingSince: { await approvals.pendingSince(terminal: $0) },
        adapters: adapters
      )
      let chat = HcChatSource(hc: hc, approvals: approvals, live: live, adapters: adapters)
      // 账户用量板（session-info 03）：Mods 报的 usage 分流到这里，Watch 流推给手机
      let usage = AccountUsageBoard()
      // 新建会话的下游（new-space-and-session 01）：调 Herdr 窗口程序的一次性子进程；
      // 可执行文件定位在配置加载时已解析（GUI 进程的 PATH 很短）
      let sessionCreator = HerdrAppSessionCreator(executable: config.herdrAppCommand.first ?? "herdr-app")

      let tabCloser = HerdrAppTabCloser(executable: config.herdrAppCommand.first ?? "herdr-app")

      // 状态回流：hc up/down + 终端计数（回调在 HcClient 的执行上下文，跳回主演员）
      dropHcState = await hc.onHcState { [weak self] state in
        await self?.hcStateChanged(state == .up)
      }
      dropHcChange = await hc.onChange { [weak self, weak hc] _, _ in
        guard let hc else { return }
        let (agents, terminals) = await Self.counts(of: hc)
        await self?.countsChanged(agents: agents, terminals: terminals)
      }

      let versions = versionBox
      let port = config.listenPort
      let tailnetUser = config.tailnetUser
      let tailscale = tailscaleBinary
      // 同一套源与鉴权，在每个要监听的地址上各起一个服务端；换地址重听时再用（地址变了，见 addressesChanged）
      let serve: @Sendable (ListenPlan, String) async throws -> BridgeServer = { plan, host in
        // 鉴权跟着这个地址所在的网走（multi-network）：Tailscale 另有 whois；飞连与局域网没有可查的，只认「令牌对 + 来源在私网网段」
        let network = plan.network(of: host)
        var peerVerify: (@Sendable (String) async throws -> Bool)?
        if network == .tailscale {
          peerVerify = WhoisVerifier(command: [tailscale, "whois"], expectedUser: tailnetUser).verify
        }
        let auth = AuthServerInterceptor.Config(
          token: token,
          admission: network?.admission,
          peerVerify: peerVerify,
          versions: { versions.read() }
        )
        return try await BridgeServer.start(
          agents: agents,
          chat: chat,
          commands: live,
          usage: usage,
          sessionCreator: sessionCreator,
          sessionLog: { LogSink.shared.write($0) },
          tabCloser: tabCloser,
          config: .init(host: host, port: port, auth: auth))
      }
      self.serve = serve
      // 先登记再起服务端：teardown 要能抓到这套东西（05 票评审 P1）
      hcClient = hc
      agentsSource = agents
      listeners = try await relisten(from: [], on: plan.hosts) { try await serve(plan, $0) }
      showListen(plan)
      // 先监听再连 hc（stateless-bridge 07）：hc 起不来也不挡手机连 bridge，
      // 后台连接/重连；hc 未连期间 Watch 回 hc_connected=false
      await agents.launch()
      let (a, t) = await Self.counts(of: hc)
      countsChanged(agents: a, terminals: t)
      log.write("bridge 启动：\(addresses(plan))（\(networks(plan))；hc \(config.hcCommand.first ?? "")，herdr \(config.herdrAppCommand.first ?? "")）")
      dropApprovalsFollow = await approvals.follow(hc)
      await approvals.setOnPendingChange { [agents] in await agents.refresh(terminal: $0) }
      // omp 的角标（正在跑的命令与子代理）由探头的上报算，变了要重推卡片——hc 的终端表不会因此变（agent-adapters 07）
      await omp.setOnToolsChange { [agents] in await agents.refresh(terminal: $0) }
      // omp 的审批（探头的请求挂在上报入口上送来）挂到同一张挂起审批表上：手机出确认卡、作答经它交回（agent-adapters 08）
      await omp.setApprovals(approvals)
      await startHookEndpoint(hc: hc, approvals: approvals)
      // 暂存的上报重试、终端没了的条目清理都靠跟着 hc 的变化
      dropLiveFollow = await live.follow()
      await startModsEndpoint(live: live, usage: usage)
      // 终端结束时清掉 omp、opencode 对上的会话；opencode 那头 hc 状态里的会话号也在这时候核对
      dropOmpFollow = await omp.follow()
      dropOpencodeFollow = await opencode.follow()
      // 网卡的 IPv4 地址变了（飞连重连、换 Wi-Fi、Tailscale 起停）→ 重判监听方案，地址换了换个地址重听
      startAddressWatcher()
    } catch {
      startupError = "启动失败：\(error)"
      log.write(startupError!)
      await teardown()
    }
  }

  func stop() async {
    log.write("bridge 停止")
    await teardown()
    hcUp = nil
    hideListen()
  }

  private func teardown() async {
    startGeneration += 1
    addressWatcher?.stop()
    addressWatcher = nil
    listenPlan = nil
    serve = nil
    // 先把挂着的确认卡放走：hook 的 Continuation 不再悬到 24h 超时，探头那边也拿到空话
    if let approvals { await approvals.cancelAll() }
    self.approvals = nil
    listeners.forEach { $0.stop() }
    listeners = []
    if let hookEndpoint { await hookEndpoint.stop() }
    hookEndpoint = nil
    if let modsEndpoint { await modsEndpoint.stop() }
    modsEndpoint = nil
    if let drop = dropLiveFollow { await drop(); dropLiveFollow = nil }
    if let drop = dropOmpFollow { await drop(); dropOmpFollow = nil }
    if let drop = dropOpencodeFollow { await drop(); dropOpencodeFollow = nil }
    if let drop = dropApprovalsFollow { await drop(); dropApprovalsFollow = nil }
    if let drop = dropHcState { await drop(); dropHcState = nil }
    if let drop = dropHcChange { await drop(); dropHcChange = nil }
    if let agents = agentsSource { await agents.stop() }  // 内含 hc.stop()（杀两条连接）
    agentsSource = nil
    hcClient = nil
    ompAdapter = nil
    opencodeAdapter = nil
    modsToken = nil
  }

  // MARK: - 监听跟着网走（tailscale-feilian）

  /// 判监听方案：现读一遍本机的网络事实（`tailscale ip -4`、网卡、默认网卡）。
  private func resolveListenPlan(_ config: BridgeConfig) async -> Result<ListenPlan, ListenRefusal> {
    let tailscale = tailscaleBinary
    let facts = await ListenFacts.probe { try await tailscaleIPv4(binary: tailscale) }
    return ListenPlan.resolve(configured: config.listenHost, facts)
  }

  private func startAddressWatcher() {
    addressWatcher?.stop()
    let changes = addressChanges
    let watcher = NetworkAddressWatcher { [weak self] in
      Task { @MainActor in
        await changes.run { [weak self] in await self?.addressesChanged() }
      }
    }
    watcher.start()
    addressWatcher = watcher
  }

  /// 网卡的 IPv4 地址变了：重判监听方案（经 ``addressChanges``，同一时刻只有一件在判）。要监听的地址换了就让监听
  /// 跟上（先起缺的再停多的）；地址没了、还没有新的时旧的服务端还开着但没人连得上，菜单与配对二维码如实收起，
  /// 等它回来。
  private func addressesChanged() async {
    guard !listeners.isEmpty, let serve else { return }
    let current = listeners
    let generation = startGeneration
    switch await resolveListenPlan(listenConfig) {
    case .success(let plan) where plan == listenPlan:
      if listen == nil { showListen(plan) }  // 地址去了又回来：一直听着，补回显示
    case .success(let plan):
      do {
        let next = try await relisten(from: current, on: plan.hosts) { try await serve(plan, $0) }
        // 等它起来的这一会儿 bridge 被停了（或重新启动了）：这一轮新起的不要了
        guard startGeneration == generation else {
          next.filter { listener in !current.contains { $0 === listener } }.forEach { $0.stop() }
          return
        }
        listeners = next
        showListen(plan)
        log.write("本机的地址变了：bridge 改在 \(addresses(plan)) 上监听（\(networks(plan))）")
      } catch {
        // 新的没起来，旧的没动、还在听：菜单照旧显示它，等下一次地址变化再试
        let still = listenPlan.map(addresses) ?? "原来的地址"
        log.write("换到 \(addresses(plan)) 上监听失败：\(error)；仍在 \(still) 上监听，等下一次地址变化再试")
      }
    case .failure(let refusal):
      hideListen()
      log.write("\(refusal.message)（仍在 \(current.map { "\($0.host):\(listenConfig.listenPort)" }.joined(separator: " · ")) 上监听，等地址回来）")
    }
  }

  private func showListen(_ plan: ListenPlan) {
    listenPort = listeners.first?.server.port ?? listenConfig.listenPort
    listen = "\(plan.host):\(listenPort ?? listenConfig.listenPort)"
    listenPlan = plan
  }

  /// 菜单与日志里写的监听地址
  private func addresses(_ plan: ListenPlan) -> String {
    let port = listenPort ?? listenConfig.listenPort
    return plan.hosts.map { "\($0):\(port)" }.joined(separator: " · ")
  }

  /// 这个方案监听着哪几种网（日志用），如「飞连 · 局域网」
  private func networks(_ plan: ListenPlan) -> String {
    plan.bindings.map { $0.kind.title }.joined(separator: " · ")
  }

  private func hideListen() {
    listen = nil
    listenPort = nil
  }

  // MARK: - PermissionRequest hook（09 票）

  func refreshHookInstalled() {
    hookInstalled = hookInstaller.isInstalled()
  }

  func installHook() {
    applyHookChange("安装") { try $0.install() }
  }

  func uninstallHook() {
    applyHookChange("卸载") { try $0.uninstall() }
  }

  private func applyHookChange(_ verb: String, _ change: (PermissionHookInstaller) throws -> Void) {
    do {
      try change(hookInstaller)
      hookError = nil
      log.write("hook: 已\(verb) PermissionRequest hook（\(hookInstaller.settingsURL.path)，备份 \(hookInstaller.backupURL.lastPathComponent)）")
    } catch {
      hookError = "\(verb) hook 失败：\(error)"
      log.write(hookError!)
    }
    refreshHookInstalled()
  }

  /// 端点起不来只影响 hook：脚本连不上就快速放行，bridge 其余照常。
  private func startHookEndpoint(hc: HcClient, approvals: PendingApprovals) async {
    let secretURL = hookInstaller.secretURL
    let socketURL = hookInstaller.socketURL
    let router = PermissionHookRouter(
      terminals: { await hc.terminals() },
      log: { LogSink.shared.write($0) },
      onRequest: { await approvals.wait(for: $0) }  // 阻塞到设备作答或其他结束信号
    )
    do {
      hookEndpoint = try await HookEndpoint.start(
        socketURL: socketURL,
        secret: { HookSecret.load(from: secretURL) },
        handler: router.handle
      )
      log.write("hook 端点：\(socketURL.path)")
    } catch {
      log.write("hook 端点启动失败（\(socketURL.path)）：\(error)；hook 将直接放行")
    }
  }

  // MARK: - 上报入口（mods-live-channel 02；omp 探头自 agent-adapters 05、opencode 插件自 10 起共用）

  /// 回环端口上收探头的上报（Claude Code 的 Mods、omp 的探头、opencode 的插件），并把端口与口令写进各自的配置文件
  /// （它们启动后读它）。起不来只影响实时内容与 omp、opencode 的对号：Claude 的会话照旧有历史，发消息、确认卡都不受影响。
  private func startModsEndpoint(live: LiveSessions, usage: AccountUsageBoard) async {
    let location = ModsLocation.standard()
    do {
      let token = try ModsToken.ensure(at: location.tokenURL)
      modsToken = token
      let omp = ompAdapter
      let opencode = opencodeAdapter
      let endpoint = try await ModsIngestEndpoint.start(
        token: { token }, log: { LogSink.shared.write($0) },
        sink: ModsRouting.sink(usage: usage) { await live.ingest($0) },
        probes: [
          "omp": { json in await omp?.ingest(json) ?? .unrecognized },
          "opencode": { json in await opencode?.ingest(json) ?? .unrecognized },
        ])
      modsEndpoint = endpoint
      try ModsEndpointConfig(port: endpoint.port, token: token).write(to: location.endpointConfigURL)
      log.write("mods 上报入口：\(endpoint.host):\(endpoint.port)（配置 \(location.endpointConfigURL.path)）")
    } catch {
      log.write("mods 上报入口启动失败：\(error)；实时内容不可用，其余照常")
      return
    }
    for installer in probeKinds.compactMap(\.installer) { writeProbeEndpointConfig(installer) }
  }

  /// 目录发现式的探头（omp、opencode）装着才写它的上报配置：没装就别在 agent 的发现目录里凭空造出一个子目录来。
  /// bridge 起入口时装着就写，运行中从菜单装上 / 升级后再补写（否则要等下一次启动 bridge 才对得上号）。
  private func writeProbeEndpointConfig(_ installer: ProbeInstaller) {
    guard installer.status().installed, let modsEndpoint, let modsToken else { return }
    do {
      try ModsEndpointConfig(port: modsEndpoint.port, token: modsToken).write(to: installer.endpointConfigURL)
    } catch {
      log.write(
        "\(installer.kind) \(installer.probeNoun)的上报配置写不进去（\(installer.endpointConfigURL.path)）：\(error)")
    }
  }

  // MARK: - 探头（Mods 自 mods-live-channel 04，omp 探头自 agent-adapters 05，opencode 插件自 10）

  private func slot(_ kind: ProbeKind) -> ProbeSlot? {
    probes.first { $0.kind.id == kind.id }
  }

  private func updateProbe(_ kind: ProbeKind, _ change: (inout ProbeSlot) -> Void) {
    var next = probes
    guard let index = next.firstIndex(where: { $0.kind.id == kind.id }) else { return }
    change(&next[index])
    probes = next
  }

  /// 把盘上的现状落到菜单上（只报真落在盘上的版本，不拿打进 app 的版本顶替）。
  private func showStatus(_ kind: ProbeKind) {
    let status = kind.status()
    updateProbe(kind) { $0.installed = status.installed; $0.label = kind.label(status) }
  }

  /// 菜单里每个探头那一行：装没装、落盘的是哪个版本。
  func refreshProbeStatuses() {
    for kind in probeKinds { showStatus(kind) }
  }

  /// 启动时调：用户在菜单里卸载过哪个就不再自动装哪个（装回去也走菜单）。
  func ensureProbesInstalled() async {
    for kind in probeKinds where ProbeAutoInstall.isEnabled(kind.agentKind) {
      await runProbe(kind, "安装/更新", installing: true)
    }
  }

  func installProbe(_ kind: ProbeKind) async {
    ProbeAutoInstall.setEnabled(true, for: kind.agentKind)
    await runProbe(kind, "安装", installing: true)
  }

  func uninstallProbe(_ kind: ProbeKind) async {
    ProbeAutoInstall.setEnabled(false, for: kind.agentKind)
    await runProbe(kind, "卸载", installing: false)
  }

  /// 要跑外部命令（`claude plugin …`、bun），放到主线程之外；成败都回到菜单上，不静默。
  private func runProbe(_ kind: ProbeKind, _ verb: String, installing: Bool) async {
    guard slot(kind)?.busy == false else { return }
    updateProbe(kind) { $0.busy = true }
    let install = kind.install
    let uninstall = kind.uninstall
    let result: Result<Void, Error> = await Task.detached(priority: .utility) {
      do {
        if installing { _ = try await install() } else { try await uninstall() }
        return .success(())
      } catch {
        return .failure(error)
      }
    }.value
    // 目录发现式的探头刚装上 / 升级了：它的上报配置跟着补上（opencode 监听着插件目录，这一写也让已开着的 opencode 立刻重新加载）
    if case .success = result, installing, let installer = kind.installer { writeProbeEndpointConfig(installer) }
    var failure: String?
    updateProbe(kind) { probe in
      probe.busy = false
      switch result {
      case .success: probe.error = nil
      case .failure(let error):
        failure = "\(error)"
        probe.error = "\(kind.title) \(verb)失败：\(error)"
      }
    }
    if let failure { log.write("\(kind.id): \(verb)失败：\(failure)") }
    showStatus(kind)
  }

  // MARK: - 内部

  private func hcStateChanged(_ up: Bool) {
    hcUp = up
    if up, let hcClient {
      Task {
        let version = await hcClient.hcVersion()
        hcVersionText = version
        versionBox.setHc(version)
      }
    }
  }

  private func countsChanged(agents: Int, terminals: Int) {
    agentsCount = agents
    terminalsCount = terminals
  }

  private static func counts(of hc: HcClient) async -> (agents: Int, terminals: Int) {
    let terminals = await hc.terminals()
    let agents = terminals.filter(\.isAgent).count
    return (agents, terminals.count)
  }

  private static func logLine(_ line: String) {
    LogSink.shared.write(line)
  }

  /// GUI app 的 PATH 很短（launchd）：先按字面名在常规位置找绝对路径，
  /// 找不到就退回字面名（runProcess 直连时会失败并如实上报）。
  static func resolveBinary(_ name: String, extra: [String]) -> String {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    var candidates = extra + ["\(home)/.local/bin/\(name)"]
    if let path = ProcessInfo.processInfo.environment["PATH"] {
      candidates += path.split(separator: ":").map { "\($0)/\(name)" }
    }
    for candidate in candidates
    where FileManager.default.isExecutableFile(atPath: candidate) {
      return candidate
    }
    return name
  }
}

/// 版本对的线程安全盒子：拦截器的 versions 闭包是同步的，读不了 actor 里的 hc 版本。
final class VersionBox: @unchecked Sendable {
  private let lock = NSLock()
  private let bridge: String
  private var hc = ""

  init(bridge: String) {
    self.bridge = bridge
  }

  func setHc(_ version: String) {
    lock.lock()
    defer { lock.unlock() }
    hc = version
  }

  func read() -> (bridge: String, hc: String) {
    lock.lock()
    defer { lock.unlock() }
    return (bridge, hc)
  }
}

/// 服务端/连接层日志落到 ~/Library/Logs/herdr-chat-bridge.log（沿袭 BridgeProcess
/// 的 stderr 落盘路径，菜单「打开日志」同款入口）。串行队列追加写。
final class LogSink: @unchecked Sendable {
  static let shared = LogSink()

  private let queue = DispatchQueue(label: "herdr-chat-bridge.log")
  private let formatter: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f
  }()

  private var handle: FileHandle?

  private init() {
    let url = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Logs/herdr-chat-bridge.log")
    try? FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    if !FileManager.default.fileExists(atPath: url.path) {
      FileManager.default.createFile(atPath: url.path, contents: nil)
    }
    handle = FileHandle(forWritingAtPath: url.path)
  }

  func write(_ line: String) {
    let stamped = "[\(formatter.string(from: Date()))] \(line)\n"
    queue.async { [handle] in
      handle?.seekToEndOfFile()
      handle?.write(Data(stamped.utf8))
    }
  }
}

/// 装进 agent 里往 bridge 上报的那一样（GLOSSARY「探头」）：菜单里占一组「装没装 · 卸载 / 装回 · 失败原因」。
/// 叫什么、装在哪个 agent 里、怎么查怎么装卸，都记在它自己身上——菜单那一层照着画，加一种探头只是多一项。
/// Mods 是 Claude Code 的那一个（mods-live-channel 04），omp 的探头是 agent-adapters 05 加的，opencode 的插件是 10 加的。
struct ProbeKind {
  /// 标识（日志里记「哪一种装 / 卸失败」）。
  let id: String
  /// 「启动时自动装」的开关按 agent 种类记（``ProbeAutoInstall``）：Mods 沿用它一直在用的键。
  let agentKind: String
  /// 菜单里的叫法。
  let title: String
  /// 它装在哪个 agent 里。
  private let agent: String
  /// 菜单里那一行说明：没装、落盘了但清单缺失。只报真落在盘上的版本，不拿打进 app 的版本顶替。
  private let notInstalledHint: String
  private let manifestMissingHint: String
  /// 怎么查落盘的现状、怎么装、怎么卸（要跑外部命令）。
  let status: @Sendable () -> ProbeInstallStatus
  let install: @Sendable () async throws -> ProbeInstallOutcome
  let uninstall: @Sendable () async throws -> Void
  /// 目录发现式的探头（omp、opencode）的安装器：bridge 给它写上报配置要用。Mods 要向 Claude Code 登记，是 nil。
  let installer: ProbeInstaller?

  init(
    id: String, agentKind: String, title: String, agent: String,
    notInstalledHint: String, manifestMissingHint: String,
    status: @escaping @Sendable () -> ProbeInstallStatus,
    install: @escaping @Sendable () async throws -> ProbeInstallOutcome,
    uninstall: @escaping @Sendable () async throws -> Void,
    installer: ProbeInstaller?
  ) {
    self.id = id
    self.agentKind = agentKind
    self.title = title
    self.agent = agent
    self.notInstalledHint = notInstalledHint
    self.manifestMissingHint = manifestMissingHint
    self.status = status
    self.install = install
    self.uninstall = uninstall
    self.installer = installer
  }

  /// 菜单里那一行说明（只报真落在盘上的版本，不拿打进 app 的版本顶替）。Mods 的四句与 mods-live-channel 04 起逐字相同。
  func label(_ status: ProbeInstallStatus) -> String {
    guard status.installed else { return notInstalledHint }
    guard let version = status.version else { return manifestMissingHint }
    if status.filesStale {
      return "\(title) \(version) · 已装进 \(agent)（待更新到 \(status.bundledVersion ?? "?")）"
    }
    return "\(title) \(version) · 已装进 \(agent)"
  }
}

/// 一种探头在菜单上的状态。
struct ProbeSlot: Identifiable {
  let kind: ProbeKind
  var installed = false
  /// 正在装 / 卸（要跑外部命令，几秒）：期间它的键不可点。
  var busy = false
  var label = ""
  var error: String?

  var id: String { kind.id }
}
#endif
