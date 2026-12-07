import Foundation

/// 目录发现式探头的安装器（agent-adapters 05）：把打进 app 的探头目录落进 agent 的扩展发现目录，幂等、可更新、
/// 可对称卸载。第一个是 omp 的探头（`index.js`），第二个是 opencode 的插件（界面入口 `tui.js`，另有一个给 opencode 服务端看的
/// 空壳 `index.js`，agent-adapters 10）。Mods 不走这里（它要向 Claude Code 登记，见 ``ModsInstaller``），但菜单与
/// 「卸载过就不再自动装」的规矩共用（``ProbeAutoInstall``）。
///
/// ```
/// ~/.omp/agent/extensions/herdr-chat-bridge/         ← omp 的落点：扩展发现目录 + 探头名
/// ~/.config/opencode/plugins/herdr-chat-bridge/      ← opencode 的落点：配置目录下 plugins/ + 插件名
///   index.js        omp：探头本体；opencode：给服务端看的空壳
///   tui.js          opencode：插件本体（界面那一半）
///   probe.json                                     ← 探头的名字与版本（agent 不读它）
///   endpoint.json                                  ← bridge 写的上报配置（口令在里面），不是安装器的文件
/// ```
/// - 两家都不看自己的配置文件、无条件扫这个目录：omp 扫 `~/.omp/agent/extensions/`，opencode 的界面只扫全局配置目录下
///   `plugins/` 的子目录（入口 `tui.*`）、服务端扫同一个目录（入口 `index.*` / `server.*`）。所以落点是自己一个子目录：
///   入口配置放得下，卸载就是收走自己的文件。同目录里别的文件（`endpoint.json`）它们不加载。
/// - **落盘**只写自己那几份文件，内容没变不写。要写之前先把打进 app 的每个入口脚本用 agent 自己的运行时过一遍语法检查
///   （两家都跑在 bun 上：`bun build --no-bundle`）——坏了的脚本装进去，agent 每次加载都要报一条失败。按文件名先后写，
///   opencode 的界面入口排在最后：目录里先有服务端空壳、后有界面入口，两头都不会看到半截的插件。
/// - **升级**：omp 不重载扩展，已开着的会话重启后才用上新的一份；opencode 监听着插件目录，装上或升级约一秒内重新加载，
///   已开着的 opencode 不用重启。
/// - **卸载对称**：自己的文件、入口配置、空出来的目录都收走；同目录里不是自己的东西不碰（那样目录留着）。
/// - 出错一律抛 ``Failure``，不静默：找不到运行时、语法检查不过、源读不到、目标不可写。
/// - 日志里不写任何文件内容（`endpoint.json` 里是口令）。
public struct ProbeInstaller: Sendable {

  /// 探头的目录名（也是它的名字，与 `probe.json` 里的 `name` 一致）。
  public static let probeName = "herdr-chat-bridge"
  public static let manifestName = "probe.json"
  public static let endpointConfigName = "endpoint.json"

  /// 这一次 `ensureInstalled` 做了什么。
  public typealias Outcome = ProbeInstallOutcome

  /// `installed` = 落点上有这份探头的清单；`version` 读的是 `probe.json`。
  public typealias Status = ProbeInstallStatus

  public enum Failure: Error, CustomStringConvertible, Sendable {
    case runtimeNotFound(String)
    case syntaxCheckFailed(detail: String)
    case unreadableSource(String)
    case io(_ what: String, _ error: String)

    public var description: String {
      switch self {
      case .runtimeNotFound(let path):
        return "找不到 agent 的运行时（\(path)），没法给探头做语法检查"
      case .syntaxCheckFailed(let detail):
        return "探头的入口脚本没过语法检查：\(detail)"
      case .unreadableSource(let path):
        return "打进 app 的探头读不到或不全（\(path)）"
      case .io(let what, let error):
        return "\(what) 失败：\(error)"
      }
    }
  }

  /// agent 种类（hc `status.app` 的原值，如 "omp"）：日志与「自动装」的开关按它记。
  public var kind: String
  /// 打进 app 的那份探头目录（`Contents/Resources/probes/<agent>`）。
  public var source: URL
  /// 落点：agent 的扩展发现目录 + `/herdr-chat-bridge`。
  public var destination: URL
  /// agent 的运行时（bun）的绝对路径：语法检查用。GUI 进程的 PATH 很短，由调用方解析好。
  public var runtime: String
  /// 入口脚本的文件名：agent 加载的那几个，安装前都要过语法检查。omp 是 `index.js`；opencode 是 `index.js` 与 `tui.js`。
  public var entryNames: [String]
  /// 这种 agent 的探头在日志里叫什么（omp「探头」、opencode「插件」）。
  public var probeNoun: String
  /// 升级之后已开着的会话怎么才用得上新的一份（只进日志）。
  public var reloadNote: String
  public var log: @Sendable (String) -> Void

  public init(
    kind: String, source: URL, destination: URL, runtime: String,
    entryNames: [String] = ["index.js"], probeNoun: String = "探头",
    reloadNote: String = "已开着的会话重启后生效",
    log: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.kind = kind
    self.source = source
    self.destination = destination
    self.runtime = runtime
    self.entryNames = entryNames
    self.probeNoun = probeNoun
    self.reloadNote = reloadNote
    self.log = log
  }

  /// omp 的探头：落进 `~/.omp/agent/extensions/herdr-chat-bridge`。
  public static func omp(
    source: URL, runtime: String, log: @escaping @Sendable (String) -> Void = { _ in }
  ) -> ProbeInstaller {
    ProbeInstaller(
      kind: "omp", source: source,
      destination: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".omp/agent/extensions/\(probeName)"),
      runtime: runtime, log: log)
  }

  /// opencode 的插件：落进 `~/.config/opencode/plugins/herdr-chat-bridge`（opencode 的界面只扫全局配置目录下 `plugins/` 的
  /// 子目录；默认配置目录，不看 `XDG_CONFIG_HOME`）。入口两个：`index.js` 是给 opencode 服务端看的空壳，`tui.js` 是界面那一半。
  public static func opencode(
    source: URL, runtime: String, log: @escaping @Sendable (String) -> Void = { _ in }
  ) -> ProbeInstaller {
    ProbeInstaller(
      kind: "opencode", source: source,
      destination: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/opencode/plugins/\(probeName)"),
      runtime: runtime, entryNames: ["index.js", "tui.js"], probeNoun: "插件",
      reloadNote: "已开着的 opencode 不用重启，约一秒内重新加载", log: log)
  }

  /// 同一种探头换个落点（用例把它装进假的 home）。
  public func relocated(to destination: URL) -> ProbeInstaller {
    var copy = self
    copy.destination = destination
    return copy
  }

  /// 写给探头的上报配置（bridge 起上报入口时写，里面是口令；格式与 Mods 的那份相同）。
  public var endpointConfigURL: URL {
    destination.appendingPathComponent(Self.endpointConfigName)
  }

  private var manifestURL: URL { destination.appendingPathComponent(Self.manifestName) }

  // MARK: - 状态

  public func status() -> Status {
    let installed = materializedVersion != nil
    let stale = ModsInstaller.files(in: source).flatMap(ownedFiles).map { owned in
      owned.contains { (try? Data(contentsOf: $0.url)) != $0.data }
    } ?? true
    return Status(
      installed: installed, version: materializedVersion, filesStale: installed && stale,
      bundledVersion: Self.version(ofManifestAt: source.appendingPathComponent(Self.manifestName)))
  }

  private var materializedVersion: String? {
    Self.version(ofManifestAt: manifestURL)
  }

  private static func version(ofManifestAt url: URL) -> String? {
    guard let data = try? Data(contentsOf: url), let json = HcJSON.parse(data) else { return nil }
    return json["version"]?.string
  }

  // MARK: - 安装 / 更新

  /// 让 agent 的发现目录里装着打进 app 的这份探头。每次启动都可以调：装着、文件也已经是最新就什么都不做。
  public func ensureInstalled() async throws -> Outcome {
    guard let bundled = ModsInstaller.files(in: source), let owned = ownedFiles(bundled) else {
      throw Failure.unreadableSource(source.path)
    }
    let wasInstalled = materializedVersion != nil
    var changed = false
    for (data, url) in owned {
      if (try? Data(contentsOf: url)) == data { continue }
      // 要写东西了才做语法检查（每次启动都跑一遍运行时太浪费）；每个入口脚本都过了才开始写
      if !changed { try await syntaxCheck() }
      try write(data, to: url)
      changed = true
    }
    let version = Self.version(ofManifestAt: source.appendingPathComponent(Self.manifestName))
    if !wasInstalled {
      log("\(kind) 安装器：已装进 \(kind)（\(probeNoun) \(version ?? "?")）")
      return .installed
    }
    if changed {
      log("\(kind) 安装器：\(probeNoun)已更新到 \(version ?? "?")（\(reloadNote)）")
      return .updated
    }
    return .unchanged
  }

  /// 自己该写出去的每一份：(应有的内容, 落点) = 打进 app 的那份里的每个文件（入口脚本与带版本的清单都得在），按文件名先后。
  /// 源读不到或不全为 nil。
  private func ownedFiles(_ bundled: [String]) -> [(data: Data, url: URL)]? {
    guard entryNames.allSatisfy(bundled.contains), bundled.contains(Self.manifestName),
      let manifest = try? Data(contentsOf: source.appendingPathComponent(Self.manifestName)),
      let json = HcJSON.parse(manifest), json["version"]?.string != nil
    else { return nil }
    var result: [(Data, URL)] = []
    for file in bundled {
      guard let data = try? Data(contentsOf: source.appendingPathComponent(file)) else { return nil }
      result.append((data, destination.appendingPathComponent(file)))
    }
    return result
  }

  /// 用 agent 自己的运行时把打进 app 的每个入口脚本过一遍语法检查：只解析转译、不解析依赖、不打包
  /// （`bun build --no-bundle <入口> --outfile <临时文件>`），退出码不是 0 就是脚本坏了。
  private func syntaxCheck() async throws {
    for entry in entryNames { try await syntaxCheck(entry) }
  }

  private func syntaxCheck(_ entry: String) async throws {
    let out = FileManager.default.temporaryDirectory
      .appendingPathComponent("herdr-probe-check-\(UUID().uuidString).js")
    defer { try? FileManager.default.removeItem(at: out) }
    let result: ModsInstaller.CommandResult
    do {
      result = try await ModsInstaller.run(
        [runtime, "build", "--no-bundle", source.appendingPathComponent(entry).path, "--outfile", out.path],
        environment: [:], timeout: .seconds(60))
    } catch let failure as ModsInstaller.Failure {
      if case .commandFailed = failure { throw Failure.runtimeNotFound(runtime) }
      throw Failure.syntaxCheckFailed(detail: "\(failure)")
    }
    guard result.code == 0 else {
      throw Failure.syntaxCheckFailed(detail: result.err.isEmpty ? result.out : result.err)
    }
  }

  private func write(_ data: Data, to url: URL) throws {
    let fm = FileManager.default
    do {
      try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try data.write(to: url, options: .atomic)
    } catch {
      throw Failure.io("写 \(url.path)", error.localizedDescription)
    }
  }

  // MARK: - 卸载

  /// 卸载对称：自己的文件、bridge 写的上报配置（里面是口令）、因此空出来的目录都收走。发现目录里要是有不是自己的
  /// 东西，目录留着不动。入口脚本先收（按文件名倒着来：opencode 的界面入口先没，服务端空壳后没——监听着目录的 agent
  /// 两头都不会撞见「有目录却没有入口」）。
  public func uninstall() async throws {
    var names = Set(ModsInstaller.files(in: source) ?? [])
    names.formUnion(entryNames)
    names.formUnion([Self.manifestName])
    let ordered = entryNames.sorted(by: >) + names.subtracting(entryNames).sorted()
    for name in ordered {
      try remove(destination.appendingPathComponent(name), what: "收走\(probeNoun)文件")
    }
    try remove(endpointConfigURL, what: "收走上报配置")
    try remove(destination, what: "收走\(probeNoun)目录", ifEmpty: true)
    // 发现目录是这个安装器建出来的话，现在空了，一并收走
    try remove(destination.deletingLastPathComponent(), what: "收走空的发现目录", ifEmpty: true)
    log("\(kind) 安装器：已从 \(kind) 卸载")
  }

  private func remove(_ url: URL, what: String, ifEmpty: Bool = false) throws {
    let fm = FileManager.default
    guard fm.fileExists(atPath: url.path) else { return }
    if ifEmpty, let items = try? fm.contentsOfDirectory(atPath: url.path), !items.isEmpty { return }
    do {
      try fm.removeItem(at: url)
    } catch {
      throw Failure.io(what, error.localizedDescription)
    }
  }
}
