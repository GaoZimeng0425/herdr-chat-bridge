import Foundation
import HerdrBridgeKit
import SwiftUI

/// 单进程 bridge 运行时（05 票收编）：HcClient + ChatHub + Agent/Chat source +
/// gRPC 服务端全在 app 进程内，随菜单启停。替代 BridgeProcess 的「壳 + 子进程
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
  /// zcode 源禁用原因（US12 通知）：nil = 正常。Claude 侧不受它影响。
  @Published private(set) var zcodeDisabled: String?
  /// zcode 写路径禁用原因（04 票嗅探守卫）：nil = 可写。读路径不受它影响。
  @Published private(set) var zcodeWriteDisabled: String?

  private(set) var bridgeVersion: String = {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
  }()

  private var hcClient: HcClient?
  private var hub: ChatHub?
  private var agentsSource: HcAgentSource?
  private var server: BridgeServer?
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
      let hub = ChatHub(options: .init(log: { LogSink.shared.write($0) }))
      let agents = HcAgentSource(
        hc: hc,
        hasTranscript: { pid in
          resolveSession(pid: pid)?.transcriptPath != nil
        },
        // 冷启首见 working 的兜底锚：jsonl 末行 timestamp（chatv2 01 票「已工作」计时）
        workingSinceFallback: { pid in lastRecordTs(pid: pid) }
      )
      let chat = HcChatSource(hc: hc, hub: hub)
      // zcode 第二来源（zcode-agent 票 02 快照 + 03 增量轮询 + 04 写路径）：rowid 游标 +
      // UPDATE 盯梢（空转 ~10ms/2s）；首个订阅者起拍、全退订停拍；
      // 禁用只影响 zcode 侧（日志一行 + 菜单栏提示），hc 侧零变化。
      // 写路径 = per-turn spawn（node + zcode.cjs + 四 env 凭据配方），
      // 嗅探禁用回调跳回主演员进菜单（zcodeWriteDisabled）
      let zcodePoller = ZcodePoller(
        dbPath: ZcodeDb.defaultPath(), log: { LogSink.shared.write($0) }
      )
      let zcodeAgents = ZcodeAgentSource(
        dbPath: ZcodeDb.defaultPath(), log: { LogSink.shared.write($0) },
        poller: zcodePoller
      )
      let zcodeAssets = await Self.makeZcodeAssets(onDisabled: { [weak self] reason in
        Task { @MainActor in self?.zcodeWriteDisabled = reason }
      })
      let zcodeChat = ZcodeChatSource(
        dbPath: ZcodeDb.defaultPath(), log: { LogSink.shared.write($0) },
        poller: zcodePoller,
        writer: zcodeAssets.writer
      )

      // 状态回流：hc up/down + 终端计数（回调在 HcClient 的执行上下文，跳回主演员）
      dropHcState = await hc.onHcState { [weak self] state in
        await self?.hcStateChanged(state == .up)
      }
      dropHcChange = await hc.onChange { [weak self, weak hc] _, _ in
        guard let hc else { return }
        let (agents, terminals) = await Self.counts(of: hc)
        await self?.countsChanged(agents: agents, terminals: terminals)
      }

      await agents.start()
      let auth = AuthServerInterceptor.Config(
        token: token,
        peerVerify: WhoisVerifier(
          command: [tailscale, "whois"], expectedUser: config.tailnetUser
        ).verify
      )
      // 先登记再起服务端：agents.start() 已 spawn hc 子进程并起了监督任务，
      // 若 BridgeServer.start 抛错（端口被占等），catch 里的 teardown 必须
      // 能抓到这套东西，否则每失败重试一次就叠一组 hc 连接（05 票评审 P1）
      hcClient = hc
      self.hub = hub
      agentsSource = agents
      let started = try await BridgeServer.start(
        agents: MultiAgentSource(primary: agents, secondary: zcodeAgents),
        chat: MultiChatSource(primary: chat, secondary: zcodeChat),
        commands: zcodeAssets.commands,
        config: .init(host: host, port: config.listenPort, auth: auth)
      )
      server = started
      listen = "\(started.host):\(started.port)"
      listenHost = started.host
      listenPort = started.port
      let (a, t) = await Self.counts(of: hc)
      countsChanged(agents: a, terminals: t)
      // 启动即探一次 zcode 库（无客户端 Watch 也让守卫红起来进菜单）
      _ = await zcodeAgents.snapshot()
      zcodeDisabled = await zcodeAgents.disabledReason
      log.write(
        "bridge 启动：\(started.host):\(started.port)（hc \(config.hcCommand.first ?? "")；zcode 写路径 "
          + (zcodeAssets.writer != nil ? "就绪" : "不可用") + "）")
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
    zcodeDisabled = nil
    zcodeWriteDisabled = nil
  }

  private func teardown() async {
    server?.stop()
    server = nil
    if let drop = dropHcState { await drop(); dropHcState = nil }
    if let drop = dropHcChange { await drop(); dropHcChange = nil }
    if let agents = agentsSource { await agents.stop() }  // 内含 hc.stop()（杀两条连接）
    if let hub { await hub.stop() }
    agentsSource = nil
    hcClient = nil
    self.hub = nil
  }

  // MARK: - 内部

  /// zcode 写路径 + 命令面板清单源的装配（共享同一 ZcodeTurnEnvFactory：凭据副本
  /// 转译缓存共享，writer/lister 各自 prepare 出独立临时文件）：node 解释器找不到
  /// = 写路径与 zcode 清单都不可用（菜单可见 / List 按次报错，Claude 清单不受影响）；
  /// CLI 路径/凭据问题不在这里预判——首次调用时的嗅探守卫识别后经 onDisabled 回流。
  private static func makeZcodeAssets(
    onDisabled: @escaping @Sendable (String) -> Void
  ) async -> (writer: ZcodeWriter?, commands: SystemCommandLister) {
    guard let node = ZcodeCliLocator.nodePath() else {
      LogSink.shared.write("zcode 写路径不可用：找不到 node 解释器（fnm/homebrew/PATH 均无）")
      return (nil, SystemCommandLister(zcode: nil))
    }
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("HerdrChatBridge/zcode-write", isDirectory: true)
    let envFactory = ZcodeTurnEnvFactory(
      deps: ZcodeTurnEnvFactory.liveDeps(supportDirectory: support)
    )
    let writer = ZcodeWriter(config: .init(
      command: [node, ZcodeCliLocator.cliPath],
      envFactory: envFactory,
      log: { LogSink.shared.write($0) }
    ))
    await writer.setOnDisabled(onDisabled)
    let lister = ZcodeSkillLister(config: .init(
      command: [node, ZcodeCliLocator.cliPath],
      envFactory: envFactory,
      log: { LogSink.shared.write($0) }
    ))
    return (writer, SystemCommandLister(zcode: lister))
  }

  private func hcStateChanged(_ up: Bool) {
    hcUp = up
    if up, let hcClient {
      Task { hcVersionText = await hcClient.hcVersion() }
    }
  }

  private func countsChanged(agents: Int, terminals: Int) {
    agentsCount = agents
    terminalsCount = terminals
  }

  private static func counts(of hc: HcClient) async -> (agents: Int, terminals: Int) {
    let terminals = await hc.terminals()
    let agents = terminals.filter { $0.status != nil }.count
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
