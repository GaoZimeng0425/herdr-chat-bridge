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
  /// Mods 在 Claude Code 里的安装状态（mods-live-channel 04，菜单显示与卸载入口驱动）。
  @Published private(set) var modsStatus = ModsInstaller.Status(installed: false, version: nil, filesStale: false, bundledVersion: nil)
  @Published private(set) var modsError: String?
  /// 正在装 / 卸（要跑 `claude plugin …`，几秒）：期间菜单里的键不可点。
  @Published private(set) var modsBusy = false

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
    // Mods（mods-live-channel 04）：启动时确保装着且是打进 app 的版本——要跑 `claude plugin …`，不挡 bridge 起来
    refreshModsStatus()
    Task { await ensureModsInstalled() }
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
      // 实时会话台（mods-live-channel 02）：Mods 的上报按会话号存在这里，Open 流从它取重放与增量
      let live = LiveSessions(hc: hc, options: .init(log: { LogSink.shared.write($0) }))
      // 适配器登记处（agent-adapters 01）：按终端的 agent 种类分派会话内容；现在只有 Claude，别的 agent 接入时登记在这里
      let adapters = AdapterRegistry([
        ClaudeAdapter(
          hc: hc, live: live,
          hasTranscript: { pid in resolveSession(pid: pid)?.transcriptPath != nil })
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
      log.write("bridge 启动：\(started.host):\(started.port)（hc \(config.hcCommand.first ?? "")）")
      dropApprovalsFollow = await approvals.follow(hc)
      await approvals.setOnPendingChange { [agents] in await agents.refresh(terminal: $0) }
      await startHookEndpoint(hc: hc, approvals: approvals)
      // 暂存的上报重试、终端没了的条目清理都靠跟着 hc 的变化
      dropLiveFollow = await live.follow()
      await startModsEndpoint(live: live, usage: usage)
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
    if let drop = dropApprovalsFollow { await drop(); dropApprovalsFollow = nil }
    if let drop = dropHcState { await drop(); dropHcState = nil }
    if let drop = dropHcChange { await drop(); dropHcChange = nil }
    if let agents = agentsSource { await agents.stop() }  // 内含 hc.stop()（杀两条连接）
    agentsSource = nil
    hcClient = nil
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

  // MARK: - Mods 上报入口（mods-live-channel 02）

  /// 回环端口上收 Mods 的上报，并把端口与口令写进 Mods 目录里的生成文件（Mods 启动时读它）。
  /// 起不来只影响实时内容：会话照旧有历史，发消息、确认卡都不受影响。
  private func startModsEndpoint(live: LiveSessions, usage: AccountUsageBoard) async {
    let location = ModsLocation.standard()
    do {
      let token = try ModsToken.ensure(at: location.tokenURL)
      let endpoint = try await ModsIngestEndpoint.start(
        token: { token }, log: { LogSink.shared.write($0) },
        sink: ModsRouting.sink(usage: usage) { await live.ingest($0) })
      modsEndpoint = endpoint
      try ModsEndpointConfig(port: endpoint.port, token: token).write(to: location.endpointConfigURL)
      log.write("mods 上报入口：\(endpoint.host):\(endpoint.port)（配置 \(location.endpointConfigURL.path)）")
    } catch {
      log.write("mods 上报入口启动失败：\(error)；实时内容不可用，其余照常")
    }
  }

  // MARK: - Mods（mods-live-channel 04）

  /// 菜单里那一行：装没装、落盘的是哪个版本（只报真落在盘上的版本，不拿打进 app 的版本顶替）。
  var modsLabel: String {
    if modsBusy { return "Mods 处理中…" }
    guard modsStatus.installed else { return "Mods 未安装 · 新开的 Claude Code 会话没有实时内容" }
    guard let version = modsStatus.version else { return "Mods 已登记，但文件缺失 · 重启 app 会补上" }
    if modsStatus.filesStale {
      return "Mods \(version) · 已装进 Claude Code（待更新到 \(modsStatus.bundledVersion ?? "?")）"
    }
    return "Mods \(version) · 已装进 Claude Code"
  }

  func refreshModsStatus() {
    modsStatus = modsInstaller.status()
  }

  /// 启动时调：用户在菜单里卸载过就不再自动装（装回去也走菜单）。
  func ensureModsInstalled() async {
    guard ModsAutoInstall.isEnabled else { return }
    await runMods("安装/更新") { _ = try await $0.ensureInstalled() }
  }

  func installMods() async {
    ModsAutoInstall.isEnabled = true
    await runMods("安装") { _ = try await $0.ensureInstalled() }
  }

  func uninstallMods() async {
    ModsAutoInstall.isEnabled = false
    await runMods("卸载") { try await $0.uninstall() }
  }

  /// 要跑 `claude plugin …`，放到主线程之外；成败都回到菜单上，不静默。
  private func runMods(
    _ verb: String, _ change: @escaping @Sendable (ModsInstaller) async throws -> Void
  ) async {
    guard !modsBusy else { return }
    modsBusy = true
    let installer = modsInstaller
    let result: Result<Void, Error> = await Task.detached(priority: .utility) {
      do {
        try await change(installer)
        return .success(())
      } catch {
        return .failure(error)
      }
    }.value
    modsBusy = false
    switch result {
    case .success:
      modsError = nil
    case .failure(let error):
      modsError = "Mods \(verb)失败：\(error)"
      log.write("mods: \(verb)失败：\(error)")
    }
    refreshModsStatus()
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

/// 「启动时自动把 Mods 装进 Claude Code」的开关（mods-live-channel 04）：默认开；用户在菜单里卸载 Mods 时关掉，
/// 否则下一次启动又给装回去——「卸掉」就成了空话。装回去走菜单，同时重新打开。
enum ModsAutoInstall {
  private static let key = "modsAutoInstall"

  /// 没设过 = 开。
  static var isEnabled: Bool {
    get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    set { UserDefaults.standard.set(newValue, forKey: key) }
  }
}
#endif
