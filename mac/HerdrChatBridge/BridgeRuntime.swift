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
  /// 监听地址的结构化形态（配对码等要拆开用的场景，别手解析 listen 串）。
  @Published private(set) var listenHost: String?
  @Published private(set) var listenPort: Int?
  @Published private(set) var startupError: String?
  @Published private(set) var hcVersionText = ""
  /// PermissionRequest hook 是否装在用户 Claude 配置里（09 票，菜单安装/卸载入口驱动）。
  @Published private(set) var hookInstalled = false
  @Published private(set) var hookError: String?
  /// 探头在菜单上的状态（Mods 是 Claude Code 的那一个，mods-live-channel 04；omp 探头是 agent-adapters 05）：装没装、
  /// 落盘的版本、正在装 / 卸、失败原因。
  @Published private(set) var probes: [ProbeSlot] = ProbeKind.allCases.map { ProbeSlot(kind: $0) }

  let bridgeVersion: String = {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
  }()
  /// 鉴权拦截器同步读的版本对（响应 metadata x-bridge-version / x-hc-version）。
  private lazy var versionBox = VersionBox(bridge: bridgeVersion)

  private var hcClient: HcClient?
  private var agentsSource: HcAgentSource?
  private var server: BridgeServer?
  private var hookEndpoint: HookEndpoint?
  private var modsEndpoint: ModsIngestEndpoint?
  /// 上报入口的口令与 omp 的适配器（agent-adapters 05）：探头的报到从同一个入口按 agent 种类分过来。
  private var modsToken: String?
  private var ompAdapter: OmpAdapter?
  private var dropOmpFollow: (@Sendable () async -> Void)?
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
  /// omp 探头的安装器（agent-adapters 05）：源同样是打进 app 的那份（`Contents/Resources/probes/omp/`）；语法检查要 bun
  /// （omp 自己的运行时），先在常规位置找。
  let ompInstaller = ProbeInstaller.omp(
    source: Bundle.main.resourceURL?
      .appendingPathComponent("probes/omp")
      ?? URL(fileURLWithPath: Bundle.main.bundlePath + "/Contents/Resources/probes/omp"),
    runtime: BridgeRuntime.resolveBinary("bun", extra: [
      FileManager.default.homeDirectoryForCurrentUser.path + "/.bun/bin/bun",
      "/opt/homebrew/bin/bun", "/usr/local/bin/bun",
    ]),
    log: { LogSink.shared.write($0) })
  private var dropHcState: (@Sendable () async -> Void)?
  private var dropHcChange: (@Sendable () async -> Void)?
  private let log = LogSink.shared

  var running: Bool { server != nil }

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
    guard server == nil else { return }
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
    let host = config.listenHost

    // 非 loopback 监听地址必须等于本机 Tailscale IP（02 票 checkListenHost 语义；
    // GUI 进程的 PATH 很短，tailscale 先解析成绝对路径）
    let tailscale = Self.resolveBinary("tailscale", extra: [
      "/usr/local/bin/tailscale", "/opt/homebrew/bin/tailscale",
    ])
    let ips: @Sendable () async throws -> [String] = {
      try await tailscaleIPv4(binary: tailscale)
    }
    if !(await checkListenHost(host, ips: ips)) {
      startupError = "监听 \(host) 不是本机 Tailscale IPv4（tailscale ip -4），拒绝启动"
      log.write(startupError!)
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
      // 实时会话台（mods-live-channel 02）：Mods 的上报按会话号存在这里，Open 流从它取重放与增量。
      // 配套版本 = 打进 app 的那份 plugin.json（mods-outdated）：会话里的 Mods 版本与它不符时报「版本旧」
      let live = LiveSessions(hc: hc, options: .init(
        log: { LogSink.shared.write($0) }, expectedModsVersion: modsInstaller.status().bundledVersion))
      // 适配器登记处（agent-adapters 01）：按终端的 agent 种类分派会话内容；omp 的适配器靠探头对号（05）
      let omp = OmpAdapter(hc: hc, log: { LogSink.shared.write($0) })
      ompAdapter = omp
      let adapters = AdapterRegistry([
        ClaudeAdapter(
          hc: hc, live: live,
          hasTranscript: { pid in resolveSession(pid: pid)?.transcriptPath != nil }),
        omp,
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
      let auth = AuthServerInterceptor.Config(
        token: token,
        peerVerify: WhoisVerifier(
          command: [tailscale, "whois"], expectedUser: config.tailnetUser
        ).verify,
        versions: { versions.read() }
      )
      // 先登记再起服务端：teardown 要能抓到这套东西（05 票评审 P1）
      hcClient = hc
      agentsSource = agents
      let started = try await BridgeServer.start(
        agents: agents,
        chat: chat,
        commands: live,
        usage: usage,
        sessionCreator: sessionCreator,
        sessionLog: { LogSink.shared.write($0) },
        config: .init(host: host, port: config.listenPort, auth: auth)
      )
      server = started
      // 先监听再连 hc（stateless-bridge 07）：hc 起不来也不挡手机连 bridge，
      // 后台连接/重连；hc 未连期间 Watch 回 hc_connected=false
      await agents.launch()
      listen = "\(started.host):\(started.port)"
      listenHost = started.host
      listenPort = started.port
      let (a, t) = await Self.counts(of: hc)
      countsChanged(agents: a, terminals: t)
      log.write("bridge 启动：\(started.host):\(started.port)（hc \(config.hcCommand.first ?? "")，herdr \(config.herdrAppCommand.first ?? "")）")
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
      // 终端结束时清掉 omp 对上的会话
      dropOmpFollow = await omp.follow()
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
    listen = nil
    listenHost = nil
    listenPort = nil
  }

  private func teardown() async {
    server?.stop()
    server = nil
    if let hookEndpoint { await hookEndpoint.stop() }
    hookEndpoint = nil
    if let modsEndpoint { await modsEndpoint.stop() }
    modsEndpoint = nil
    if let drop = dropLiveFollow { await drop(); dropLiveFollow = nil }
    if let drop = dropOmpFollow { await drop(); dropOmpFollow = nil }
    if let drop = dropApprovalsFollow { await drop(); dropApprovalsFollow = nil }
    if let drop = dropHcState { await drop(); dropHcState = nil }
    if let drop = dropHcChange { await drop(); dropHcChange = nil }
    if let agents = agentsSource { await agents.stop() }  // 内含 hc.stop()（杀两条连接）
    agentsSource = nil
    hcClient = nil
    ompAdapter = nil
    modsToken = nil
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

  // MARK: - 上报入口（mods-live-channel 02；omp 探头自 agent-adapters 05 起共用）

  /// 回环端口上收探头的上报（Claude Code 的 Mods、omp 的探头），并把端口与口令写进各自的配置文件（它们启动后读它）。
  /// 起不来只影响实时内容与 omp 的对号：Claude 的会话照旧有历史，发消息、确认卡都不受影响。
  private func startModsEndpoint(live: LiveSessions, usage: AccountUsageBoard) async {
    let location = ModsLocation.standard()
    do {
      let token = try ModsToken.ensure(at: location.tokenURL)
      modsToken = token
      let omp = ompAdapter
      let endpoint = try await ModsIngestEndpoint.start(
        token: { token }, log: { LogSink.shared.write($0) },
        sink: ModsRouting.sink(usage: usage) { await live.ingest($0) },
        probes: ["omp": { json in await omp?.ingest(json) ?? .unrecognized }])
      modsEndpoint = endpoint
      try ModsEndpointConfig(port: endpoint.port, token: token).write(to: location.endpointConfigURL)
      log.write("mods 上报入口：\(endpoint.host):\(endpoint.port)（配置 \(location.endpointConfigURL.path)）")
    } catch {
      log.write("mods 上报入口启动失败：\(error)；实时内容不可用，其余照常")
      return
    }
    writeOmpEndpointConfig()
  }

  /// omp 的探头装着才写它的配置：没装就别在 omp 的扩展目录里凭空造出一个子目录来。bridge 起入口时装着就写，
  /// 运行中从菜单装上 / 升级后再补写（否则要等下一次启动 bridge 才对得上号）。
  private func writeOmpEndpointConfig() {
    guard ompInstaller.status().installed, let modsEndpoint, let modsToken else { return }
    do {
      try ModsEndpointConfig(port: modsEndpoint.port, token: modsToken).write(to: ompInstaller.endpointConfigURL)
    } catch {
      log.write("omp 探头的上报配置写不进去（\(ompInstaller.endpointConfigURL.path)）：\(error)")
    }
  }

  // MARK: - 探头（Mods 自 mods-live-channel 04，omp 探头自 agent-adapters 05）

  private func slot(_ kind: ProbeKind) -> ProbeSlot? {
    probes.first { $0.kind == kind }
  }

  private func updateProbe(_ kind: ProbeKind, _ change: (inout ProbeSlot) -> Void) {
    var next = probes
    guard let index = next.firstIndex(where: { $0.kind == kind }) else { return }
    change(&next[index])
    probes = next
  }

  private func probeStatus(_ kind: ProbeKind) -> ProbeInstallStatus {
    switch kind {
    case .mods: modsInstaller.status()
    case .omp: ompInstaller.status()
    }
  }

  /// 把盘上的现状落到菜单上（只报真落在盘上的版本，不拿打进 app 的版本顶替）。
  private func showStatus(_ kind: ProbeKind) {
    let status = probeStatus(kind)
    updateProbe(kind) { $0.installed = status.installed; $0.label = kind.label(status) }
  }

  /// 菜单里每个探头那一行：装没装、落盘的是哪个版本。
  func refreshProbeStatuses() {
    for kind in ProbeKind.allCases { showStatus(kind) }
  }

  /// 启动时调：用户在菜单里卸载过哪个就不再自动装哪个（装回去也走菜单）。
  func ensureProbesInstalled() async {
    for kind in ProbeKind.allCases where ProbeAutoInstall.isEnabled(kind.agentKind) {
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
    let mods = modsInstaller
    let omp = ompInstaller
    let result: Result<Void, Error> = await Task.detached(priority: .utility) {
      do {
        switch (kind, installing) {
        case (.mods, true): _ = try await mods.ensureInstalled()
        case (.mods, false): try await mods.uninstall()
        case (.omp, true): _ = try await omp.ensureInstalled()
        case (.omp, false): try await omp.uninstall()
        }
        return .success(())
      } catch {
        return .failure(error)
      }
    }.value
    if case .success = result, kind == .omp, installing { writeOmpEndpointConfig() }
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
    if let failure { log.write("\(kind.rawValue): \(verb)失败：\(failure)") }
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

/// 装进 agent 里往 bridge 上报的那几样（GLOSSARY「探头」）：菜单里各占一组「装没装 · 卸载 / 装回 · 失败原因」。
/// Mods 是 Claude Code 的那一个（mods-live-channel 04），omp 的探头是 agent-adapters 05 加的。
enum ProbeKind: String, CaseIterable, Identifiable {
  case mods
  case omp

  var id: String { rawValue }

  /// 「启动时自动装」的开关按 agent 种类记（``ProbeAutoInstall``）：Mods 沿用它一直在用的键。
  var agentKind: String {
    switch self {
    case .mods: "claude-code"
    case .omp: "omp"
    }
  }

  /// 菜单里的叫法。
  var title: String {
    switch self {
    case .mods: "Mods"
    case .omp: "omp 探头"
    }
  }

  /// 它装在哪个 agent 里。
  private var agent: String {
    switch self {
    case .mods: "Claude Code"
    case .omp: "omp"
    }
  }

  /// 菜单里那一行说明（只报真落在盘上的版本，不拿打进 app 的版本顶替）。Mods 的四句与 mods-live-channel 04 起逐字相同。
  func label(_ status: ProbeInstallStatus) -> String {
    guard status.installed else {
      return switch self {
      case .mods: "Mods 未安装 · 新开的 Claude Code 会话没有实时内容"
      case .omp: "omp 探头未安装 · 手机上看不到 omp 会话"
      }
    }
    guard let version = status.version else {
      return switch self {
      case .mods: "Mods 已登记，但文件缺失 · 重启 app 会补上"
      case .omp: "omp 探头已落盘，但清单缺失 · 重启 app 会补上"
      }
    }
    if status.filesStale {
      return "\(title) \(version) · 已装进 \(agent)（待更新到 \(status.bundledVersion ?? "?")）"
    }
    return "\(title) \(version) · 已装进 \(agent)"
  }
}

/// 一个探头在菜单上的状态。
struct ProbeSlot: Identifiable {
  let kind: ProbeKind
  var installed = false
  /// 正在装 / 卸（要跑外部命令，几秒）：期间它的键不可点。
  var busy = false
  var label = ""
  var error: String?

  var id: ProbeKind { kind }
}
#endif
