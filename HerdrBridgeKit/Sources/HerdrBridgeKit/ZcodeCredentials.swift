import Foundation
import CryptoKit


// zcode-agent 票 04：写路径的四 env 凭据配方（spike 01 结论 + make-creds.mjs 移植）。
// 密文形状 enc:v2:<os|env>:<keyId>:<nonce_b64u>.<tag_b64u>.<ct_b64u>（AES-256-GCM，
// nonce 12B、tag 16B、无 AAD）；keyId = sha256(key).hex[0:24]。

public struct ZcodeCredentialError: Error, CustomStringConvertible, Sendable {
  public let message: String
  public var description: String { message }
  public init(_ message: String) { self.message = message }
}

// MARK: - 密文原语

/// 凭据密文的编解码与指纹（os/env 双方案共用）。
public enum ZcCrypto {

  public static func sha256(_ data: Data) -> Data {
    Data(SHA256.hash(data: data))
  }

  public static func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  /// 密钥指纹（密文前缀里的 keyId）。
  public static func keyId(ofKey key: Data) -> String {
    String(sha256Hex(key).prefix(24))
  }

  /// env 方案密钥 = sha256(secret 字节)（secret 是 ZCODE_CREDENTIAL_SECRET 字符串）。
  public static func envKey(forSecret secret: String) -> Data {
    sha256(Data(secret.utf8))
  }

  /// 新 secret（32B 随机 → 64 hex 字符；明文只存在于内存）。
  public static func randomSecretHex() -> String {
    var rng = SystemRandomNumberGenerator()
    let bytes = (0..<32).map { _ in UInt8(rng.next() % 256) }
    return bytes.map { String(format: "%02x", $0) }.joined()
  }

  /// 明文 → "nonce.tag.ct"（三段 base64url，无填充）。
  public static func seal(_ plaintext: Data, key: Data) throws -> String {
    let sealed = try AES.GCM.seal(
      plaintext, using: SymmetricKey(data: key), nonce: AES.GCM.Nonce()
    )
    // 段序 nonce.tag.ct（对齐 make-creds 的 [n, getAuthTag(), ct]，即真凭据件格式）
    return [sealed.nonce.withUnsafeBytes { Data($0) }, sealed.tag, sealed.ciphertext]
      .map(base64Url).joined(separator: ".")
  }

  /// 解密：收完整 enc:v2 串或裸 "nonce.tag.ct" payload。
  public static func open(_ value: String, key: Data) throws -> Data {
    let payload = ZcEncPrefix.parse(value)?.payload ?? value
    let parts = payload.split(separator: ".")
    guard parts.count == 3,
      let nonce = fromBase64Url(String(parts[0])),
      let tag = fromBase64Url(String(parts[1])),
      let ciphertext = fromBase64Url(String(parts[2]))
    else { throw ZcodeCredentialError("密文格式不认识") }
    let box = try AES.GCM.SealedBox(
      nonce: AES.GCM.Nonce(data: nonce), ciphertext: ciphertext, tag: tag
    )
    do {
      return try AES.GCM.open(box, using: SymmetricKey(data: key))
    } catch {
      throw ZcodeCredentialError("密文解不开（keyId 对不上或数据损坏）")
    }
  }

  static func base64Url(_ data: Data) -> String {
    data.base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }

  static func fromBase64Url(_ s: String) -> Data? {
    var b64 = s
      .replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")
    while b64.count % 4 != 0 { b64 += "=" }
    return Data(base64Encoded: b64)
  }

  /// encodeURIComponent 等价（identity 形如 key-<hex> 实际不转义，语义对齐 node）。
  static func uriComponent(_ s: String) -> String {
    s.addingPercentEncoding(
      withAllowedCharacters: CharacterSet(charactersIn: "-_.!~*'()").union(.alphanumerics)
    ) ?? s
  }
}

// MARK: - os → env 转译（补 standalone 三键）

/// 凭据店副本的转译纯逻辑（make-creds.mjs 的 Swift 化，形状见 samples/01）。
public enum ZcodeCredentialCopy {

  /// 各家族的全部内置 plan provider id（ZCode 源码 BUILTIN_MODEL_PROVIDER_IDS，
  /// packages/shared/src/model-provider-types.ts：zai/bigmodel × individual/team/start）。
  public static let planIdsByFamily: [String: [String]] = [
    "zai": [
      "account:zai-individual-coding-plan",
      "account:zai-team-coding-plan",
      "account:zai-start-plan",
    ],
    "bigmodel": [
      "account:bigmodel-individual-coding-plan",
      "account:bigmodel-team-coding-plan",
      "account:bigmodel-start-plan",
    ],
  ]

  /// 从 coding-plan api-key 条目路径解析 key 所属家族：
  /// `account-provider:coding-plan:account:bigmodel-team-coding-plan:account:<uid>:api-key`
  /// → "bigmodel"。键是账号级的，家族 = 它自己条目里写的那一族——补键只补本家族，
  /// 跨家族键会劫持 CLI 的当前账号选择（2026-11-22 探针实锤：6 键全补后指定
  /// bigmodel-individual 的请求被路由到 zai-individual=第一个授权 provider）。
  public static func family(ofApiKeyEntry entry: String) -> String? {
    let segments = entry.split(separator: ":")
    // account-provider : coding-plan : account : <family>-<plan> : account : <uid> : api-key
    guard segments.count >= 5, segments[0] == "account-provider", segments[1] == "coding-plan",
      segments[2] == "account"
    else { return nil }
    let name = String(segments[3])
    for family in planIdsByFamily.keys where name.hasPrefix("\(family)-") {
      return family
    }
    return nil
  }

  /// os 方案密文店 → env 方案副本 JSON：
  /// 每条 `enc:v2:os:` 解出重加密为 `enc:v2:env:`（keyId 不匹配即抛错——嗅探守卫
  /// 的禁用条件之一）；非 os 密文原样透传；最后按 key 的家族补 standalone 三键
  /// （identity / auth-source=manual / api-key，Desktop 登录不写、standalone 授权判定靠它们）。
  public static func translate(
    store: [String: String], osKey: Data, secret: String
  ) throws -> String {
    let envKey = ZcCrypto.envKey(forSecret: secret)
    let envKeyId = ZcCrypto.keyId(ofKey: envKey)
    let osKeyId = ZcCrypto.keyId(ofKey: osKey)

    var out: [String: String] = [:]
    out.reserveCapacity(store.count + 9)
    for (key, value) in store {
      let prefix = ZcEncPrefix.parse(value)
      guard prefix?.scheme == "os" else {
        out[key] = value  // 非 os 密文（明文/env/未知）原样透传
        continue
      }
      if prefix!.keyId != osKeyId {
        throw ZcodeCredentialError("keyId 对不上（钥匙串密钥已轮换）: \(key)")
      }
      let plain = try ZcCrypto.open(prefix!.payload, key: osKey)
      out[key] = ZcEncPrefix.build(
        scheme: "env", keyId: envKeyId, payload: try ZcCrypto.seal(plain, key: envKey)
      )
    }

    // coding-plan api-key：standalone 三键的根（identity 从它派生）。单账号现实下
    // 该条目唯一；若未来多家族条目并存，first 的取数未定义序（届时需按当前登录
    // 账号定位并分别按家族补键——见 family(ofApiKeyEntry:) 注释里的劫持坑）
    guard let apiKeyEntry = store.keys.first(where: {
      $0.hasPrefix("account-provider:coding-plan:") && $0.hasSuffix(":api-key")
    }), let encValue = store[apiKeyEntry], let prefix = ZcEncPrefix.parse(encValue),
      prefix.scheme == "os", prefix.keyId == osKeyId
    else {
      throw ZcodeCredentialError("凭据店缺 coding-plan api-key 条目")
    }
    let apiKeyPlain = try ZcCrypto.open(prefix.payload, key: osKey)
    let identity = "key-" + String(ZcCrypto.sha256Hex(apiKeyPlain).prefix(24))
    // 家族内全部 plan id 都补键：Desktop 切任何 plan（如 start-plan）后，resume
    // 沿用会话存的模型选择都能解析（2026-11-22 真机实锤：只补两个 id 时
    // start-plan 会话炸 "Select a model"）。跨家族不补——见 family(ofApiKeyEntry:)。
    let family = family(ofApiKeyEntry: apiKeyEntry) ?? "bigmodel"
    for provider in planIdsByFamily[family] ?? [] {
      out["account-provider:\(provider):identity"] = ZcEncPrefix.build(
        scheme: "env", keyId: envKeyId, payload: try ZcCrypto.seal(Data(identity.utf8), key: envKey)
      )
      out["account-provider:\(provider):auth-source"] = ZcEncPrefix.build(
        scheme: "env", keyId: envKeyId, payload: try ZcCrypto.seal(Data("manual".utf8), key: envKey)
      )
      out[
        "account-provider:coding-plan:\(provider):account:\(ZcCrypto.uriComponent(identity)):api-key"
      ] = ZcEncPrefix.build(
        scheme: "env", keyId: envKeyId, payload: try ZcCrypto.seal(apiKeyPlain, key: envKey)
      )
    }
    guard let data = try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])
  else { throw ZcodeCredentialError("副本序列化失败") }
    return String(data: data, encoding: .utf8)!
  }
}

/// `enc:v2:<scheme>:<keyId>:<payload>` 前缀的拆装。
struct ZcEncPrefix {
  let scheme: String
  let keyId: String
  let payload: String

  static func parse(_ raw: String) -> ZcEncPrefix? {
    guard raw.hasPrefix("enc:v2:") else { return nil }
    // enc:v2:<scheme>:<keyId>:<payload>（payload 自身不含冒号，4 刀劈 5 段）
    let parts = raw.split(separator: ":", maxSplits: 4, omittingEmptySubsequences: false)
    guard parts.count == 5, parts[3].count == 24, parts[3].allSatisfy(\.isHexDigit) else {
      return nil
    }
    return ZcEncPrefix(scheme: String(parts[2]), keyId: String(parts[3]), payload: String(parts[4]))
  }

  static func build(scheme: String, keyId: String, payload: String) -> String {
    "enc:v2:\(scheme):\(keyId):\(payload)"
  }
}

// MARK: - 钥匙串（os 方案密钥）

public enum ZcodeKeychain {

  /// 登录钥匙串条目 `ZCode Credential Encryption` 的密钥（base64url 的 32B）。
  /// 走 `/usr/bin/security` CLI 读取：spike 01 实测免弹窗；进程内
  /// SecItemCopyMatching 对无稳定签名身份的宿主（测试 runner 等）会挂死在
  /// 授权弹窗上（04 票 live 测试踩坑实测），CLI 是唯一各宿主通吃的路径。
  public static func readCredentialEncryptionKey(
    service: String = "ZCode Credential Encryption"
  ) throws -> Data {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    process.arguments = ["find-generic-password", "-s", service, "-w"]
    let stdout = Pipe()
    process.standardOutput = stdout
    process.standardError = Pipe()
    try process.run()
    let data = stdout.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0,
      let text = String(data: data, encoding: .utf8)?
        .trimmingCharacters(in: .whitespacesAndNewlines),
      let key = ZcCrypto.fromBase64Url(text), key.count == 32
    else {
      throw ZcodeCredentialError("钥匙串读不到 zcode 凭据密钥 (exit=\(process.terminationStatus))")
    }
    return key
  }
}

// MARK: - builtin 发现 + personal 配置

public enum ZcodeWriteAssets {

  /// builtin release 真件：`<root>/<版本>/endpoint-*/zcode-builtin.json`，
  /// 取版本号最大者（版本目录随 Desktop 升级累积；文件在 endpoint-* 子层）。
  public static func locateBuiltin(root: URL, fileManager: FileManager = .default) -> URL? {
    guard let versions = try? fileManager.contentsOfDirectory(
      at: root, includingPropertiesForKeys: nil
    ) else { return nil }
    return versions
      .filter { $0.hasDirectoryPath }
      .compactMap { dir -> (version: [Int], url: URL)? in
        // 文件可在 endpoint-* 子目录或版本目录直下（防御两种摆法）
        let candidates = (try? fileManager.contentsOfDirectory(
          at: dir, includingPropertiesForKeys: nil
        )) ?? []
        let url = ([dir] + candidates.filter { $0.hasDirectoryPath })
          .map { $0.appendingPathComponent("zcode-builtin.json") }
          .first { fileManager.fileExists(atPath: $0.path) }
        guard let url else { return nil }
        let segments = dir.lastPathComponent.split(separator: ".")
        let parts = segments.compactMap { Int($0) }
        guard parts.count == segments.count else { return nil }  // 非纯数字版本段
        return (parts, url)
      }
      .max { lhs, rhs in
        for (a, b) in zip(lhs.version, rhs.version) where a != b { return a < b }
        return lhs.version.count < rhs.version.count
      }?
      .url
  }

  /// personal 配置常量（spike 同款：真 provider_config.json 的 defaultModelSelection
  /// 实测为 null，`-p` 不消费该路径，只能经 env 件供给）。
  public static let personalConfigJSON = """
    {"schemaVersion":1,"config":{"defaultModelSelection":{"providerId":"account:bigmodel-individual-coding-plan","modelId":"GLM-5.3"}}}
    """
}

// MARK: - 四 env 装配工厂（副本缓存 + 失效）

/// 每回合 spawn 的环境装配：转译凭据副本（缓存按 osKeyId + 凭据店 mtime/size
/// 失效，keyId 轮换自动重生成）、builtin/personal 落 support 目录复用、
/// 凭据副本写 0600 临时文件（回合结束 cleanup 删，不留盘不打日志）。
public actor ZcodeTurnEnvFactory {

  public struct Deps: Sendable {
    public var readOsKey: @Sendable () throws -> Data
    public var credentialsURL: URL
    public var secretGen: @Sendable () -> String
    public var supportDirectory: URL
    public var builtinRoot: URL

    public init(
      readOsKey: @escaping @Sendable () throws -> Data,
      credentialsURL: URL,
      secretGen: @escaping @Sendable () -> String,
      supportDirectory: URL,
      builtinRoot: URL
    ) {
      self.readOsKey = readOsKey
      self.credentialsURL = credentialsURL
      self.secretGen = secretGen
      self.supportDirectory = supportDirectory
      self.builtinRoot = builtinRoot
    }
  }

  /// 一次回合的环境产物：四个 env 变量；cleanup 删凭据副本临时文件。
  public struct Prepared: Sendable {
    public let env: [String: String]
    public let credentialFile: URL

    public func cleanup() {
      try? FileManager.default.removeItem(at: credentialFile)
    }
  }

  private let deps: Deps
  /// 副本缓存：osKeyId + 凭据店 stamp 任一变化即失效重生成
  private var cache: (stamp: String, secret: String, payload: String)?

  public init(deps: Deps) {
    self.deps = deps
  }

  /// 真实环境的 deps（钥匙串 + ~/.zcode/v2 布局）；supportDirectory 由宿主 app 给。
  public static func liveDeps(
    supportDirectory: URL,
    home: URL = FileManager.default.homeDirectoryForCurrentUser
  ) -> Deps {
    let v2 = home.appendingPathComponent(".zcode/v2", isDirectory: true)
    return Deps(
      readOsKey: { try ZcodeKeychain.readCredentialEncryptionKey() },
      credentialsURL: v2.appendingPathComponent("credentials.json"),
      secretGen: { ZcCrypto.randomSecretHex() },
      supportDirectory: supportDirectory,
      builtinRoot: v2.appendingPathComponent("runtime/provider/darwin-aarch64", isDirectory: true)
    )
  }

  public func prepare() throws -> Prepared {
    let osKey: Data
    do { osKey = try deps.readOsKey() }
    catch { throw ZcodeCredentialError("钥匙串读取失败: \(error)") }

    let credsAttrs = try? FileManager.default.attributesOfItem(atPath: deps.credentialsURL.path)
    let stamp = [
      ZcCrypto.keyId(ofKey: osKey),
      "\((credsAttrs?[.size] as? NSNumber)?.int64Value ?? -1)",
      "\((credsAttrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? -1)",
    ].joined(separator: "|")

    if cache?.stamp != stamp {
      guard let raw = try? Data(contentsOf: deps.credentialsURL),
        let json = try? JSONSerialization.jsonObject(with: raw),
        let dict = json as? [String: Any]
      else { throw ZcodeCredentialError("凭据店不可读: \(deps.credentialsURL.path)") }
      let store = dict.compactMapValues { $0 as? String }  // 非 string 值跳过（对齐 make-creds）
      let secret = deps.secretGen()
      do {
        cache = (
          stamp, secret,
          try ZcodeCredentialCopy.translate(store: store, osKey: osKey, secret: secret)
        )
      } catch {
        throw ZcodeCredentialError("凭据副本转译失败: \(error)")
      }
    }

    guard let builtin = ZcodeWriteAssets.locateBuiltin(root: deps.builtinRoot) else {
      throw ZcodeCredentialError("builtin release 缺失（~/.zcode/v2/runtime/provider）")
    }
    try FileManager.default.createDirectory(
      at: deps.supportDirectory, withIntermediateDirectories: true
    )
    let builtinCopy = deps.supportDirectory.appendingPathComponent("zcode-builtin.json")
    let personal = deps.supportDirectory.appendingPathComponent("zcode-personal.json")
    // builtin 副本按源件 stamp 失效重拷；personal 是常量，缺了才写
    let copyAttrs = try? FileManager.default.attributesOfItem(atPath: builtinCopy.path)
    let sameSource = (try? builtin.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]))
      .map { "\($0.fileSize ?? -1)|\($0.contentModificationDate?.timeIntervalSince1970 ?? -1)" }
      == (copyAttrs).map { "\(($0[.size] as? NSNumber)?.int64Value ?? -1)|\(($0[.modificationDate] as? Date)?.timeIntervalSince1970 ?? -1)" }
    if !sameSource {
      try? FileManager.default.removeItem(at: builtinCopy)
      try FileManager.default.copyItem(at: builtin, to: builtinCopy)
    }
    if !FileManager.default.fileExists(atPath: personal.path) {
      try ZcodeWriteAssets.personalConfigJSON.write(
        to: personal, atomically: true, encoding: .utf8
      )
    }

    // 凭据副本：一次性临时文件，0600（防 umask 抬高，对齐 TokenStore 两步）
    let temp = FileManager.default.temporaryDirectory
      .appendingPathComponent("zcode-bridge-creds-\(UUID().uuidString).json")
    guard FileManager.default.createFile(
      atPath: temp.path,
      contents: Data(cache!.payload.utf8),
      attributes: [.posixPermissions: 0o600]
    ) else { throw ZcodeCredentialError("凭据副本临时文件写入失败") }
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)

    return Prepared(env: [
      "ZCODE_CREDENTIALS_FILE": temp.path,
      "ZCODE_CREDENTIAL_SECRET": cache!.secret,
      "ZCODE_BUILTIN_PROVIDER_CONFIG_FILE": builtinCopy.path,
      "ZCODE_PERSONAL_PROVIDER_CONFIG_FILE": personal.path,
    ], credentialFile: temp)
  }
}
