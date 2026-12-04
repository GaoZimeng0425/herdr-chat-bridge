import Foundation

/// 目录发现式探头的安装器（agent-adapters 05）：把打进 app 的探头目录落进 agent 的扩展发现目录，幂等、可更新、
/// 可对称卸载。第一个是 omp 的探头。Mods 不走这里（它要向 Claude Code 登记，见 ``ModsInstaller``），但菜单与
/// 「卸载过就不再自动装」的规矩两家共用（``ProbeAutoInstall``）。
///
/// ```
/// ~/.omp/agent/extensions/herdr-chat-bridge/      ← destination：agent 的扩展发现目录 + 探头名
///   index.js                                       ← 打进 app 的那份（Contents/Resources/probes/omp/）
///   probe.json                                     ← 同上：探头的名字与版本（omp 不读它）
///   endpoint.json                                  ← bridge 写的上报配置（口令在里面），不是安装器的文件
/// ```
/// - omp 无条件扫描 `~/.omp/agent/extensions/` 下的 `*.js|ts` 与 `*/index.js|ts`，不依赖 omp 的配置文件；同目录里别的
///   文件（`endpoint.json`）它不看。所以落点是自己一个子目录：入口配置放得下，卸载就是收走自己的文件。
/// - **落盘**只写自己那几份文件，内容没变不写。要写之前先把打进 app 的入口脚本用 agent 自己的运行时过一遍语法检查
///   （omp 跑在 bun 上：`bun build --no-bundle`）——坏了的脚本装进去，omp 每次启动都要报一条扩展加载失败。
/// - **升级**：已开着的 omp 会话不重载扩展，重启后才用上新的一份（omp 没有重载命令）。
/// - **卸载对称**：自己的文件、入口配置、空出来的目录都收走；同目录里不是自己的东西不碰。
/// - 出错一律抛 ``Failure``，不静默：找不到运行时、语法检查不过、源读不到、目标不可写。
/// - 日志里不写任何文件内容（`endpoint.json` 里是口令）。
public struct ProbeInstaller: Sendable {

  /// 探头的目录名（也是它的名字，与 `probe.json` 里的 `name` 一致）。
  public static let probeName = "herdr-chat-bridge"
  public static let manifestName = "probe.json"
  public static let entryName = "index.js"
  public static let endpointConfigName = "endpoint.json"

  /// 这一次 `ensureInstalled` 做了什么。
  public enum Outcome: Sendable, Equatable {
    /// 之前没装，这次装上了。
    case installed
    /// 已经装着，这次把文件更新到了打进 app 的版本。
    case updated
    /// 什么都不用做。
    case unchanged
  }

  public struct Status: Sendable, Equatable {
    /// 落点上有这份探头的清单。
    public var installed: Bool
    /// 落盘的那份探头的版本（`probe.json`）；没落盘为 nil。
    public var version: String?
    /// 落盘的文件与打进 app 的那份不一致（上一次启动没更新完）；没装着时恒为 false。
    public var filesStale: Bool
    public var bundledVersion: String?

    public init(installed: Bool, version: String?, filesStale: Bool, bundledVersion: String?) {
      self.installed = installed
      self.version = version
      self.filesStale = filesStale
      self.bundledVersion = bundledVersion
    }
  }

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
  public var log: @Sendable (String) -> Void

  public init(
    kind: String, source: URL, destination: URL, runtime: String,
    log: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.kind = kind
    self.source = source
    self.destination = destination
    self.runtime = runtime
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
      // 要写东西了才做语法检查（每次启动都跑一遍运行时太浪费）
      if !changed { try await syntaxCheck() }
      try write(data, to: url)
      changed = true
    }
    let version = Self.version(ofManifestAt: source.appendingPathComponent(Self.manifestName))
    if !wasInstalled {
      log("\(kind) 安装器：已装进 \(kind)（探头 \(version ?? "?")）")
      return .installed
    }
    if changed {
      log("\(kind) 安装器：探头已更新到 \(version ?? "?")（已开着的会话重启后生效）")
      return .updated
    }
    return .unchanged
  }

  /// 自己该写出去的每一份：(应有的内容, 落点) = 打进 app 的那份里的每个文件（入口脚本与带版本的清单都得在）。
  /// 源读不到或不全为 nil。
  private func ownedFiles(_ bundled: [String]) -> [(data: Data, url: URL)]? {
    guard bundled.contains(Self.entryName), bundled.contains(Self.manifestName),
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

  /// 用 agent 自己的运行时把打进 app 的入口脚本过一遍语法检查：只解析转译、不解析依赖、不打包
  /// （omp 跑在 bun 上，`bun build --no-bundle <入口> --outfile <临时文件>`），退出码不是 0 就是脚本坏了。
  private func syntaxCheck() async throws {
    let out = FileManager.default.temporaryDirectory
      .appendingPathComponent("herdr-probe-check-\(UUID().uuidString).js")
    defer { try? FileManager.default.removeItem(at: out) }
    let entry = source.appendingPathComponent(Self.entryName)
    let result: ModsInstaller.CommandResult
    do {
      result = try await ModsInstaller.run(
        [runtime, "build", "--no-bundle", entry.path, "--outfile", out.path],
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

  /// 卸载对称：自己的文件、bridge 写的上报配置（里面是口令）、因此空出来的目录都收走。probe 目录里要是有不是自己的
  /// 东西，目录留着不动。
  public func uninstall() async throws {
    var names = Set(Self.files(in: source) ?? [])
    names.formUnion([Self.entryName, Self.manifestName])
    for name in names.sorted() {
      let url = destination.appendingPathComponent(name)
      try remove(url, what: "收走探头文件")
      try remove(url.deletingLastPathComponent(), what: "收走空目录", ifEmpty: true)
    }
    try remove(endpointConfigURL, what: "收走上报配置")
    try remove(destination, what: "收走探头目录", ifEmpty: true)
    // 发现目录是这个安装器建出来的话，现在空了，一并收走
    try remove(destination.deletingLastPathComponent(), what: "收走空的扩展目录", ifEmpty: true)
    log("\(kind) 安装器：已从 \(kind) 卸载")
  }

  /// 目录下全部普通文件的相对路径（按路径排序）。
  private static func files(in dir: URL) -> [String]? {
    ModsInstaller.files(in: dir)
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
