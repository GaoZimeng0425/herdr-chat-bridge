import Foundation

/// Mods 安装器（mods-live-channel 04）：把打进 app 的 Mods 装进 Claude Code——幂等、可更新、可对称卸载。
///
/// 安装方式是票 00 实测定下的「本地 marketplace + 插件安装」：
/// ```
/// ~/.config/herdr-chat-bridge/mods/               ← location.root，同时是 marketplace
///   .claude-plugin/marketplace.json                 ← 这里生成
///   plugins/herdr-chat-bridge/                       ← Mods 本体（打进 app 的那份），Claude Code 原地加载它
///     endpoint.json                                  ← bridge 写的（02 票），不是这里的东西
/// ```
/// - **落盘**只写自己那几份文件（打进 app 的那份 + marketplace 清单），内容没变不写；插件目录里别的文件（bridge 的
///   `endpoint.json`、Claude Code 加载时写的类型声明）不碰。
/// - **登记**靠 `claude plugin marketplace add` + `claude plugin install`，登记里已经有了就不再跑。Mods 是原地加载的，
///   「保持最新」就是把文件写对，不用重新安装。
/// - **纪律**沿用权限确认 hook 那一路：第一次动 Claude Code 的登记之前，三份登记文件各留一份安装前的样子（原本没有的
///   记成空文件，权限 600）；卸载后核对没残留，CLI 留下的自己清，能逐字节复原的就复原；自己写登记文件一律原子写。
/// - 出错一律抛 ``Failure``，不静默：找不到 claude、版本过低、校验不过、CLI 失败、目标不可写。
/// - 日志里不写任何文件内容（`endpoint.json` 里是口令）。
public struct ModsInstaller: Sendable {

  /// marketplace 的名字；插件 id = `<名字>@<marketplace>`。
  public static let marketplaceName = "herdr-chat-bridge"
  public static var pluginId: String { "\(ModsLocation.pluginName)@\(marketplaceName)" }
  /// Mods 要的最低 Claude Code 版本（官方：终端版 2.1.287 起才有 Mods）。
  public static let minimumClaudeVersion = "2.1.287"
  /// marketplace 清单的说明（官方校验对没有 description 的 marketplace 给警告）。
  static let marketplaceDescription = "HerdrChatBridge：让手机端实时看到 Claude Code 会话里正在出现的回复"

  public var location: ModsLocation
  /// 打进 app 的那份 Mods（`.claude-plugin/plugin.json`、`hooks/…`）。
  public var source: URL
  /// `claude` 命令（GUI 进程的 PATH 很短，由调用方解析成绝对路径）。
  public var claudeCommand: [String]
  /// Claude Code 的配置目录（默认 `~/.claude`）：三份登记文件与插件缓存都在它下面。
  public var claudeDir: URL
  /// Claude Code 的全局状态文件（默认 `~/.claude.json`；设了 `CLAUDE_CONFIG_DIR` 时在那个目录下）：卸载时它在这里
  /// 记一条 `declinedPlugins`，卸载器去掉（见 `ModsInstaller+Decline.swift`）。
  public var globalStateURL: URL
  /// 跑 `claude` 时额外给的环境变量。
  public var environment: [String: String]
  public var log: @Sendable (String) -> Void

  public init(
    location: ModsLocation, source: URL, claudeCommand: [String], claudeDir: URL, globalState: URL? = nil,
    environment: [String: String] = [:], log: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.location = location
    self.source = source
    self.claudeCommand = claudeCommand
    self.claudeDir = claudeDir
    self.globalStateURL = globalState ?? claudeDir.appendingPathComponent(".claude.json")
    self.environment = environment
    self.log = log
  }

  public static func standard(
    source: URL, claudeCommand: [String], log: @escaping @Sendable (String) -> Void
  ) -> ModsInstaller {
    let home = FileManager.default.homeDirectoryForCurrentUser
    return ModsInstaller(
      location: .standard(), source: source, claudeCommand: claudeCommand,
      claudeDir: home.appendingPathComponent(".claude"), globalState: home.appendingPathComponent(".claude.json"), log: log)
  }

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
    /// Claude Code 的登记里有它。
    public var installed: Bool
    /// 落盘的那份 Mods 的版本（`plugin.json`）；没落盘为 nil。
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
    case claudeNotFound(String)
    case claudeTooOld(found: String)
    case validateFailed(detail: String)
    case commandFailed(_ what: String, exit: Int32, detail: String)
    case notRegistered
    case invalidRegistry(String)
    case unreadableSource(String)
    case io(_ what: String, _ error: String)

    public var description: String {
      switch self {
      case .claudeNotFound(let path):
        return "找不到 Claude Code 命令（\(path)）"
      case .claudeTooOld(let found):
        return "Claude Code 版本过低（\(found)），Mods 要 \(ModsInstaller.minimumClaudeVersion) 以上"
      case .validateFailed(let detail):
        return "生成的 Mods 目录没过官方校验（claude plugin validate）：\(detail)"
      case .commandFailed(let what, let exit, let detail):
        let reason = detail.isEmpty ? "" : "：\(detail.trimmingCharacters(in: .whitespacesAndNewlines))"
        return "\(what) 失败（退出码 \(exit)）\(reason)"
      case .notRegistered:
        return "claude plugin install 跑完了，但登记里没有 \(ModsInstaller.pluginId)"
      case .invalidRegistry(let path):
        return "\(path) 不是合法 JSON，拒绝改写"
      case .unreadableSource(let path):
        return "打进 app 的 Mods 读不到（\(path)）"
      case .io(let what, let error):
        return "\(what) 失败：\(error)"
      }
    }
  }

  struct CommandResult: Sendable {
    var code: Int32
    var out: String
    var err: String
  }

  // MARK: - 位置

  /// Claude Code 里登记 Mods 的三份文件。rawValue 是文件名（也是备份的文件名）。
  enum Registry: String, CaseIterable {
    case settings = "settings.json"
    case knownMarketplaces = "known_marketplaces.json"
    case installedPlugins = "installed_plugins.json"

    func url(in claudeDir: URL) -> URL {
      switch self {
      case .settings: return claudeDir.appendingPathComponent(rawValue)
      case .knownMarketplaces, .installedPlugins: return claudeDir.appendingPathComponent("plugins/\(rawValue)")
      }
    }
  }

  /// `claude plugin …` 每一步的超时。
  private static let cliTimeout: Duration = .seconds(180)
  private var manifestURL: URL { location.root.appendingPathComponent(".claude-plugin/marketplace.json") }
  private var cacheURL: URL { claudeDir.appendingPathComponent("plugins/cache/\(Self.marketplaceName)") }

  /// 安装前的三份登记文件放在这里；卸载干净之后删掉。
  public var backupDir: URL {
    location.root.deletingLastPathComponent().appendingPathComponent("mods-install-backup")
  }

  private func url(_ registry: Registry) -> URL { registry.url(in: claudeDir) }

  // MARK: - 状态

  public func status() -> Status {
    let files = Self.files(in: source).flatMap(ownedFiles)
    // 菜单只读状态：登记文件坏了就显示成没装（真去装时 ensureInstalled 会把原因报出来）
    let installed = (try? isPluginInstalled()) ?? false
    return Status(
      installed: installed,
      version: materializedVersion,
      filesStale: installed && (files.map { stale($0) } ?? true),
      bundledVersion: Self.version(ofManifestAt: source.appendingPathComponent(".claude-plugin/plugin.json")))
  }

  private func isPluginInstalled() throws -> Bool {
    Self.has(try registry(.installedPlugins), keys: ["plugins", Self.pluginId])
  }

  private func isMarketplaceKnown() throws -> Bool {
    Self.has(try registry(.knownMarketplaces), keys: [Self.marketplaceName])
  }

  private static func version(ofManifestAt url: URL) -> String? {
    guard let data = try? Data(contentsOf: url), let json = HcJSON.parse(data) else { return nil }
    return json["version"]?.string
  }

  /// `json` 沿 `keys` 一路下去有个值（不是 null）。
  private static func has(_ json: HcJSON?, keys: [String]) -> Bool {
    var node = json
    for key in keys {
      guard let next = node?[key] else { return false }
      if case .null = next { return false }
      node = next
    }
    return true
  }

  /// 读一份登记文件：不存在当空的；在却读不了、或不是合法 JSON，都拒绝（不能当成「原本没有」去备份、去改写）。
  private func registry(_ registry: Registry) throws -> HcJSON {
    guard let data = try registryBytes(registry) else { return [:] }
    guard let json = HcJSON.parse(data) else { throw Failure.invalidRegistry(url(registry).path) }
    return json
  }

  /// 登记文件的原始字节；不存在为 nil，在却读不了就抛。
  private func registryBytes(_ registry: Registry) throws -> Data? {
    let path = url(registry).path
    guard FileManager.default.fileExists(atPath: path) else { return nil }
    do {
      return try Data(contentsOf: url(registry))
    } catch {
      throw Failure.io("读 \(path)", error.localizedDescription)
    }
  }

  // MARK: - 安装 / 更新

  /// 让 Claude Code 里装着打进 app 的这份 Mods。每次启动都可以调：装着、文件也已经是最新就什么都不做。
  public func ensureInstalled() async throws -> Outcome {
    _ = try await claudeVersion()
    let wasInstalled = try isPluginInstalled()
    let changed = try materialize()
    if changed {
      let result = try await Self.run(
        claudeCommand + ["plugin", "validate", location.root.path], environment: environment, timeout: Self.cliTimeout)
      guard result.code == 0 else {
        throw Failure.validateFailed(detail: result.err.isEmpty ? result.out : result.err)
      }
    }
    let outcome: Outcome
    if try !isPluginInstalled() || !isMarketplaceKnown() {
      try await register()
      outcome = wasInstalled ? .updated : .installed
    } else {
      outcome = changed ? .updated : .unchanged
    }
    switch outcome {
    case .installed: log("mods 安装器：已装进 Claude Code（Mods \(materializedVersion ?? "?")）")
    case .updated: log("mods 安装器：Mods 已更新到 \(materializedVersion ?? "?")（原地生效，不用重新安装）")
    case .unchanged: break
    }
    return outcome
  }

  private var materializedVersion: String? {
    Self.version(ofManifestAt: location.pluginDir.appendingPathComponent(".claude-plugin/plugin.json"))
  }

  private func register() async throws {
    // 三份都读得了、都是合法 JSON，才交给 CLI 去改
    for registry in Registry.allCases { _ = try self.registry(registry) }
    // 第一次往登记里写之前留下原样；登记里已经有我们、却没有备份（更早的版本装的），就不假装知道安装前的样子
    if try !isPluginInstalled() && !isMarketplaceKnown() { try backupRegistries() }
    if try !isMarketplaceKnown() { try await plugin("marketplace add", location.root.path) }
    if try !isPluginInstalled() { try await plugin("install", Self.pluginId) }
    guard try isPluginInstalled() && isMarketplaceKnown() else { throw Failure.notRegistered }
  }

  /// 跑 `claude plugin <子命令> <对象>`（子命令如 "marketplace add"）；退出码不是 0 就抛（带上 stderr）。
  private func plugin(_ subcommand: String, _ target: String) async throws {
    let words = subcommand.split(separator: " ").map(String.init)
    let result = try await Self.run(
      claudeCommand + ["plugin"] + words + [target], environment: environment, timeout: Self.cliTimeout)
    guard result.code == 0 else {
      throw Failure.commandFailed("claude plugin \(subcommand)", exit: result.code, detail: result.err)
    }
  }

  /// `claude --version` 的版本号；找不到命令、版本过低、认不出都抛。
  private func claudeVersion() async throws -> String {
    let what = claudeCommand.joined(separator: " ")
    let result: CommandResult
    do {
      result = try await Self.run(claudeCommand + ["--version"], environment: environment, timeout: .seconds(30))
    } catch let failure as Failure {
      if case .commandFailed(_, 127, _) = failure { throw Failure.claudeNotFound(claudeCommand[0]) }
      throw failure
    }
    guard result.code == 0 else {
      throw Failure.commandFailed("\(what) --version", exit: result.code, detail: result.err)
    }
    let found = result.out.split(whereSeparator: { $0 == " " || $0 == "\n" }).first.map(String.init) ?? ""
    guard let number = Self.versionNumber(found) else {
      throw Failure.commandFailed("\(what) --version", exit: result.code, detail: "认不出版本：\(result.out.prefix(80))")
    }
    guard let minimum = Self.versionNumber(Self.minimumClaudeVersion), number >= minimum else {
      throw Failure.claudeTooOld(found: found)
    }
    return found
  }

  /// 「2.1.332」→ 2 × 10^18 + 1 × 10^12 + 332 × 10^6，好比较大小：不足四段的先补 0 到四段，三段与四段的版本号
  /// 才在同一个量级上（「2.1.100.0」< 「2.1.287」）；认不出为 nil。
  static func versionNumber(_ version: String) -> Int64? {
    let parts = version.split(separator: ".").map { Int64($0.filter(\.isNumber)) ?? -1 }
    guard !parts.isEmpty, parts.count <= 4, parts.allSatisfy({ (0..<1_000_000).contains($0) }) else { return nil }
    let padded = parts + Array(repeating: 0, count: 4 - parts.count)
    return padded.reduce(0) { $0 * 1_000_000 + $1 }
  }

  // MARK: - 落盘

  /// 自己该写出去的每一份：(应有的内容, 落点)——marketplace 清单，加上打进 app 的那份里的每个文件。源读不到为 nil。
  private func ownedFiles(_ bundled: [String]) -> [(data: Data, url: URL)]? {
    let pluginManifest = source.appendingPathComponent(".claude-plugin/plugin.json")
    guard let manifest = try? Data(contentsOf: pluginManifest), let json = HcJSON.parse(manifest),
      let description = json["description"]?.string
    else { return nil }
    let marketplace: HcJSON = [
      "name": .string(Self.marketplaceName),
      "owner": .object(["name": .string("herdr-chat-bridge")]),
      "description": .string(Self.marketplaceDescription),
      "plugins": .array([[
        "name": .string(ModsLocation.pluginName),
        "source": .string("./plugins/\(ModsLocation.pluginName)"),
        "description": .string(description),
      ]]),
    ]
    var result: [(Data, URL)] = [(PermissionHookSettings.render(marketplace), manifestURL)]
    for file in bundled {
      guard let data = try? Data(contentsOf: source.appendingPathComponent(file)) else { return nil }
      result.append((data, location.pluginDir.appendingPathComponent(file)))
    }
    return result
  }

  /// 落盘：内容没变不写。返回有没有写东西。
  func materialize() throws -> Bool {
    guard let bundled = Self.files(in: source), let owned = ownedFiles(bundled) else {
      throw Failure.unreadableSource(source.path)
    }
    var changed = false
    for (data, url) in owned {
      if try write(data, to: url) { changed = true }
    }
    return changed
  }

  private func stale(_ owned: [(data: Data, url: URL)]) -> Bool {
    owned.contains { (try? Data(contentsOf: $0.url)) != $0.data }
  }

  /// 目录下全部普通文件的相对路径（按路径排序）。
  ///
  /// 让 FileManager 直接给相对路径：用 URL 枚举器再自己截前缀的话，目录经符号链接到达时（`/var` → `/private/var`、
  /// `/tmp`）枚举器交回的是解析后的路径，截出来就不是相对路径了。
  static func files(in dir: URL) -> [String]? {
    guard let walker = FileManager.default.enumerator(atPath: dir.path) else { return nil }
    var files: [String] = []
    for case let relative as String in walker {
      var isDirectory: ObjCBool = false
      guard FileManager.default.fileExists(atPath: dir.appendingPathComponent(relative).path, isDirectory: &isDirectory),
        !isDirectory.boolValue
      else { continue }
      files.append(relative)
    }
    return files.sorted()
  }

  /// 内容一样不写；不一样原子写。返回有没有写。
  private func write(_ data: Data, to url: URL) throws -> Bool {
    let fm = FileManager.default
    if let existing = try? Data(contentsOf: url), existing == data { return false }
    do {
      try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try data.write(to: url, options: .atomic)
    } catch {
      throw Failure.io("写 \(url.path)", error.localizedDescription)
    }
    return true
  }

  // MARK: - 备份

  /// 三份登记文件的安装前原样：原本没有的记成空文件（合法 JSON 不会为空）。
  private func backupRegistries() throws {
    for registry in Registry.allCases {
      let backup = backupDir.appendingPathComponent(registry.rawValue)
      guard !FileManager.default.fileExists(atPath: backup.path) else { continue }
      let original = try registryBytes(registry) ?? Data()
      do {
        try FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)
        try original.write(to: backup, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
      } catch {
        throw Failure.io("备份 \(url(registry).path)", error.localizedDescription)
      }
    }
  }

  /// 登记文件的安装前原样（`pristine(_:)` 交出 nil = 没留过备份）。
  enum Pristine: Equatable {
    /// 安装前没有这个文件。
    case absent
    case bytes(Data)

    var json: HcJSON? {
      switch self {
      case .absent: return nil
      case .bytes(let data): return HcJSON.parse(data)
      }
    }
  }

  private func pristine(_ registry: Registry) -> Pristine? {
    guard let data = try? Data(contentsOf: backupDir.appendingPathComponent(registry.rawValue)) else { return nil }
    return data.isEmpty ? .absent : .bytes(data)
  }

  // MARK: - 卸载

  /// 把 Mods 从 Claude Code 里干净地卸掉：先让 CLI 卸（它管登记与启用），再核对三份登记文件里没留下我们的条目、
  /// 能复原的逐字节复原，最后收走 CLI 不当场删的缓存副本与我们自己的文件。bridge 写的 `endpoint.json` 留着。
  public func uninstall() async throws {
    if try isPluginInstalled() { try await plugin("uninstall", Self.pluginId) }
    if try isMarketplaceKnown() { try await plugin("marketplace remove", Self.marketplaceName) }
    try sweepRegistries()
    try forgetDecline()
    try remove(cacheURL, what: "收走插件缓存")
    for file in Self.files(in: source) ?? [] {
      let url = location.pluginDir.appendingPathComponent(file)
      try remove(url, what: "收走 Mods 文件")
      // 收走文件之后空出来的目录（hooks/ 这类）一并收走；endpoint.json 所在的插件目录本身留着
      try remove(url.deletingLastPathComponent(), what: "收走空目录", ifEmpty: true)
    }
    // 插件目录里的 .claude-plugin 只剩 Claude Code 加载时写的类型声明：它不再加载这个插件，一并收走
    try remove(location.pluginDir.appendingPathComponent(".claude-plugin"), what: "收走 Mods 目录")
    try remove(manifestURL, what: "收走 marketplace 清单")
    try remove(location.root.appendingPathComponent(".claude-plugin"), what: "收走 marketplace 目录", ifEmpty: true)
    try remove(backupDir, what: "收走安装前的备份")
    log("mods 安装器：已从 Claude Code 卸载")
  }

  private func sweepRegistries() throws {
    let settings = pristine(.settings)?.json
    try sweep(.settings) { fields in
      var cleaned = Self.removing(key: Self.pluginId, from: "enabledPlugins", in: fields, pristine: settings) ?? fields
      cleaned = Self.removing(key: Self.marketplaceName, from: "extraKnownMarketplaces", in: cleaned, pristine: settings) ?? cleaned
      return cleaned == fields ? nil : cleaned
    }
    try sweep(.knownMarketplaces) { fields in
      guard fields[Self.marketplaceName] != nil else { return nil }
      var cleaned = fields
      cleaned.removeValue(forKey: Self.marketplaceName)
      return cleaned
    }
    let installed = pristine(.installedPlugins)?.json
    try sweep(.installedPlugins) { fields in
      Self.removing(key: Self.pluginId, from: "plugins", in: fields, pristine: installed)
    }
  }

  /// 一份登记文件里不许留下我们的条目。`clean` 交出去掉我们的条目之后的样子（nil = 本来就没有）。之后：
  /// 文件里没有我们的任何痕迹就不动它；与安装前原样一致就写回原样的字节；安装前没有这个文件、现在只剩空壳
  /// （`{}`、`{"plugins": {}}` 这类），就删掉；否则原子写去掉之后的样子。
  private func sweep(_ registry: Registry, _ clean: ([String: HcJSON]) -> [String: HcJSON]?) throws {
    let url = self.url(registry)
    let name = registry.rawValue
    guard let current = try registryBytes(registry) else { return }
    guard let json = HcJSON.parse(current), case .object(let fields) = json else {
      throw Failure.invalidRegistry(url.path)
    }
    let pristine = self.pristine(registry)
    guard let cleanedFields = clean(fields) else {
      if pristine == .absent, Self.isHollow(json) { try remove(url, what: "删掉 \(name)") }
      return
    }
    let cleaned: HcJSON = .object(cleanedFields)
    switch pristine {
    case .absent:
      if Self.isHollow(cleaned) {
        try remove(url, what: "删掉 \(name)")
      } else {
        try replace(url, with: PermissionHookSettings.render(cleaned), current: current)
      }
    case .bytes(let original):
      if current == original { return }
      let data = HcJSON.parse(original) == cleaned ? original : PermissionHookSettings.render(cleaned)
      try replace(url, with: data, current: current)
    case nil:
      try replace(url, with: PermissionHookSettings.render(cleaned), current: current)
    }
  }

  /// 只剩空容器（空对象、空数组），没有任何实际内容的 JSON。
  private static func isHollow(_ json: HcJSON) -> Bool {
    switch json {
    case .object(let fields): return fields.values.allSatisfy(isHollow)
    case .array(let items): return items.allSatisfy(isHollow)
    default: return false
    }
  }

  /// 去掉 `outer` 对象里的 `key`。`outer` 因此空了、而安装前没有 `outer` 这个键的话，连 `outer` 一起去掉。
  /// 文件里本来就没有这个条目返回 nil。
  private static func removing(
    key: String, from outer: String, in fields: [String: HcJSON], pristine: HcJSON?
  ) -> [String: HcJSON]? {
    guard let inner = fields[outer]?.object, inner[key] != nil else { return nil }
    var result = fields
    var entries = inner
    entries.removeValue(forKey: key)
    result[outer] = entries.isEmpty && pristine?[outer] == nil ? nil : .object(entries)
    return result
  }

  /// 与现在的内容不一样才写（原子）。
  private func replace(_ url: URL, with data: Data, current: Data) throws {
    guard data != current else { return }
    log("mods 安装器：\(url.lastPathComponent) 里留下了我们的条目，已清掉")
    do {
      try data.write(to: url, options: .atomic)
    } catch {
      throw Failure.io("改写 \(url.path)", error.localizedDescription)
    }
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

  // MARK: - 跑命令

  /// 跑一个命令、等它退出、交出退出码与两路输出。超过 `timeout` 就终止它（按失败上报）。
  /// stderr 落临时文件：两路都用管道的话，一路没读、另一路写满会互相卡住。
  static func run(_ command: [String], environment extra: [String: String], timeout: Duration) async throws -> CommandResult {
    try await withCheckedThrowingContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        continuation.resume(with: Result { try runSync(command, environment: extra, timeout: timeout) })
      }
    }
  }

  private static func runSync(
    _ command: [String], environment extra: [String: String], timeout: Duration
  ) throws -> CommandResult {
    guard let executable = command.first else { throw Failure.claudeNotFound("") }
    let fm = FileManager.default
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = Array(command.dropFirst())
    var environment = ProcessInfo.processInfo.environment
    for (key, value) in extra { environment[key] = value }
    process.environment = environment
    let out = Pipe()
    process.standardOutput = out
    let errURL = fm.temporaryDirectory.appendingPathComponent("herdr-mods-installer-stderr-\(UUID().uuidString).txt")
    guard fm.createFile(atPath: errURL.path, contents: nil),
      let errHandle = FileHandle(forWritingAtPath: errURL.path)
    else {
      throw Failure.io("建临时文件 \(errURL.path)", "")
    }
    process.standardError = errHandle
    defer {
      try? errHandle.close()
      try? fm.removeItem(at: errURL)
    }
    do {
      try process.run()
    } catch {
      throw Failure.commandFailed(command.joined(separator: " "), exit: 127, detail: error.localizedDescription)
    }
    let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
    let milliseconds = Int(
      (Double(timeout.components.seconds) * 1_000_000_000 + Double(timeout.components.attoseconds) / 1_000_000_000) / 1_000_000)
    DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(milliseconds), execute: watchdog)
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    watchdog.cancel()
    try? errHandle.synchronize()
    let errors = (try? String(contentsOf: errURL, encoding: .utf8)) ?? ""
    let result = CommandResult(
      code: process.terminationStatus,
      out: String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
      err: errors.trimmingCharacters(in: .whitespacesAndNewlines))
    guard process.terminationReason == .exit else {
      // 被信号带走（多半是超时）：退出码按负数报，别让它看着像成功
      return CommandResult(
        code: -process.terminationStatus, out: result.out,
        err: result.err.isEmpty ? "进程被终止（超时或收到信号）" : result.err)
    }
    return result
  }
}

