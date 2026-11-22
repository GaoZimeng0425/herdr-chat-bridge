import Foundation
import HerdrBridgeKit
import Testing

/// 四 env 凭据配方（spike 01 / make-creds.mjs 的 Swift 化）：
/// 密文编解码、os→env 转译 + standalone 三键、副本缓存失效（keyId 变化重生成）、
/// builtin 发现与 personal 配置落盘、凭据副本临时文件 0600 且可清理。
@Suite
struct ZcodeCredentialsTests {

  // 固定测试密钥（32B）：osKey 钥匙串位、apiKey coding-plan 明文位
  private let osKey = Data((0..<32).map { UInt8($0 & 0xFF) })
  private let apiKeyPlain = "test-api-key-0123456789abcdef"

  private func seal(_ plain: String, key: Data) throws -> String {
    try ZcCrypto.seal(Data(plain.utf8), key: key)
  }

  private func open(_ value: String, key: Data) throws -> String {
    String(data: try ZcCrypto.open(value, key: key), encoding: .utf8) ?? ""
  }

  /// 造一份 os 方案加密的 fixture 凭据店（含 coding-plan api-key 条目）。
  private func osStore() throws -> [String: String] {
    let osKeyId = ZcCrypto.keyId(ofKey: osKey)
    return [
      "account-provider:coding-plan:bigmodel-team-coding-plan:account:676017xx:api-key":
        "enc:v2:os:\(osKeyId):\(try seal(apiKeyPlain, key: osKey))",
      "misc:key": "enc:v2:os:\(osKeyId):\(try seal("misc-value", key: osKey))",
      "plain:key": "not-encrypted",
    ]
  }

  /// 可变 osKey 盒子：模拟钥匙串 keyId 轮换（重登/换条目）。
  final class KeyBox: @unchecked Sendable {
    var key: Data
    init(_ key: Data) { self.key = key }
  }

  /// 组一套文件系统 fixture（credentials.json + builtin 树），返回工厂与根目录。
  private func makeFactory(osKey key: Data? = nil) throws -> (ZcodeTurnEnvFactory, URL, KeyBox) {
    let box = KeyBox(key ?? osKey)
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("zc-creds-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let credsURL = root.appendingPathComponent("credentials.json")
    try JSONSerialization.data(withJSONObject: try osStore()).write(to: credsURL)

    let builtinRoot = root.appendingPathComponent("provider-root", isDirectory: true)
    for (version, content) in [("3.18.0", "old-builtin"), ("3.19.1", "real-builtin")] {
      let dir = builtinRoot
        .appendingPathComponent(version, isDirectory: true)
        .appendingPathComponent("endpoint-abc", isDirectory: true)
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      try content.write(
        to: dir.appendingPathComponent("zcode-builtin.json"), atomically: true, encoding: .utf8
      )
    }

    let factory = ZcodeTurnEnvFactory(deps: ZcodeTurnEnvFactory.Deps(
      readOsKey: { box.key },
      credentialsURL: credsURL,
      secretGen: { String(ZcCrypto.sha256Hex(Data(UUID().uuidString.utf8)).prefix(64)) },
      supportDirectory: root.appendingPathComponent("support", isDirectory: true),
      builtinRoot: builtinRoot
    ))
    return (factory, root, box)
  }

  // MARK: - 密文编解码

  @Test func sealOpenRoundtrip() throws {
    let sealed = try seal("你好 zcode", key: osKey)
    #expect(sealed.contains("."))
    #expect(try open(sealed, key: osKey) == "你好 zcode")
    // 错钥解不开（GCM tag 校验）
    #expect(throws: (any Error).self) {
      _ = try ZcCrypto.open(sealed, key: Data(repeating: 9, count: 32))
    }
  }

  @Test func keyIdIsSha256Prefix() {
    // keyId = sha256(key).hex 前 24 位（samples/01）
    let digest = ZcCrypto.sha256Hex(osKey)
    #expect(ZcCrypto.keyId(ofKey: osKey) == String(digest.prefix(24)))
  }

  // MARK: - os → env 转译（补 standalone 三键）

  @Test func translateReEncryptsAndAddsStandaloneKeys() throws {
    let secret = "bridge-secret-α"
    let envKey = ZcCrypto.envKey(forSecret: secret)
    let copy = try JSONDecoder()
      .decode([String: String].self, from: Data(try ZcodeCredentialCopy.translate(
        store: try osStore(), osKey: osKey, secret: secret
      ).utf8))

    // 原有条目全部换 env 方案（keyId = sha256(sha256(secret)).hex[0:24]），且可解回明文
    let envKeyId = ZcCrypto.keyId(ofKey: envKey)
    #expect(try open(copy["misc:key"]!, key: envKey) == "misc-value")
    #expect(copy["misc:key"]!.hasPrefix("enc:v2:env:\(envKeyId):"))
    #expect(copy["plain:key"] == "not-encrypted")  // 非 enc 值原样透传
    #expect(
      copy["account-provider:coding-plan:bigmodel-team-coding-plan:account:676017xx:api-key"] != nil
    )

    // standalone 三键（本家族全部 plan id 各一套；identity 从 api-key 派生，hex+dash 无需转义）。
    // 字面量锚定（评审 P2：迭代被测常量=自证，ZCode 侧演进时漂移即红）。
    // 2026-11-22 真机实锤：用户切到 start-plan 后手机续推炸 "Select a model"——只补两个
    // 写死 id 的配方解析不了新 provider；必须覆盖家族内全部 plan id
    let identity = "key-" + String(ZcCrypto.sha256Hex(Data(apiKeyPlain.utf8)).prefix(24))
    let expectedBigmodel = [
      "account:bigmodel-individual-coding-plan",
      "account:bigmodel-team-coding-plan",
      "account:bigmodel-start-plan",
    ]
    for provider in expectedBigmodel {
      #expect(try open(copy["account-provider:\(provider):identity"]!, key: envKey) == identity)
      #expect(try open(copy["account-provider:\(provider):auth-source"]!, key: envKey) == "manual")
      let apiKeyEntry = copy[
        "account-provider:coding-plan:\(provider):account:\(identity):api-key"
      ]
      #expect(try open(apiKeyEntry!, key: envKey) == apiKeyPlain)
    }
    #expect(expectedBigmodel.elementsEqual(
      ZcodeCredentialCopy.planIdsByFamily["bigmodel"]!, by: { $0 == $1 }
    ))

    // 劫持回归钉（2026-11-22 探针实锤）：跨家族键会劫持 CLI 当前账号选择——
    // bigmodel 家族的 key 绝不产出 zai 键，否则指定 bigmodel-* 的请求被路由到 zai
    #expect(!copy.keys.contains { $0.contains("zai") })
  }

  @Test func familyParsesFromApiKeyEntryPath() {
    #expect(
      ZcodeCredentialCopy.family(
        ofApiKeyEntry: "account-provider:coding-plan:account:bigmodel-team-coding-plan:account:676017xx:api-key"
      ) == "bigmodel"
    )
    #expect(
      ZcodeCredentialCopy.family(
        ofApiKeyEntry: "account-provider:coding-plan:account:zai-start-plan:account:42:api-key"
      ) == "zai"
    )
    #expect(ZcodeCredentialCopy.family(ofApiKeyEntry: "account-provider:misc:key") == nil)
    #expect(ZcodeCredentialCopy.family(ofApiKeyEntry: "") == nil)
  }

  @Test func zaiFamilyEntryYieldsZaiKeysOnly() throws {
    let secret = "s"
    let envKey = ZcCrypto.envKey(forSecret: secret)
    let osKeyId = ZcCrypto.keyId(ofKey: osKey)
    let store = [
      "account-provider:coding-plan:account:zai-team-coding-plan:account:42:api-key":
        "enc:v2:os:\(osKeyId):\(try seal(apiKeyPlain, key: osKey))",
    ]
    let copy = try JSONDecoder().decode(
      [String: String].self, from: Data(try ZcodeCredentialCopy.translate(
        store: store, osKey: osKey, secret: secret
      ).utf8)
    )
    #expect(try open(copy["account-provider:account:zai-start-plan:identity"]!, key: envKey) != nil)
    #expect(try open(copy["account-provider:account:zai-individual-coding-plan:identity"]!, key: envKey) != nil)
    #expect(!copy.keys.contains { $0.contains("bigmodel") })
  }

  @Test func translateThrowsOnKeyIdMismatch() throws {
    let otherKey = Data(repeating: 7, count: 32)
    var store = try osStore()
    store["misc:key"] = "enc:v2:os:deadbeefdeadbeefdeadbeef:\(try seal("x", key: otherKey))"
    #expect(throws: (any Error).self) {
      _ = try ZcodeCredentialCopy.translate(store: store, osKey: osKey, secret: "s")
    }
  }

  @Test func translateThrowsWithoutCodingPlanApiKey() throws {
    var store = try osStore()
    store.removeValue(
      forKey: "account-provider:coding-plan:bigmodel-team-coding-plan:account:676017xx:api-key"
    )
    #expect(throws: (any Error).self) {
      _ = try ZcodeCredentialCopy.translate(store: store, osKey: osKey, secret: "s")
    }
  }

  // MARK: - 四 env 装配 + 副本缓存失效

  @Test func prepareEmitsFourEnvAndCopiesNewestBuiltin() async throws {
    let (factory, _, _) = try makeFactory()
    let prepared = try await factory.prepare()
    for name in [
      "ZCODE_CREDENTIALS_FILE", "ZCODE_CREDENTIAL_SECRET",
      "ZCODE_BUILTIN_PROVIDER_CONFIG_FILE", "ZCODE_PERSONAL_PROVIDER_CONFIG_FILE",
    ] {
      #expect(prepared.env[name] != nil, "缺 \(name)")
    }
    // personal 配置带 defaultModelSelection；builtin 副本内容 = 最新版本的真件
    let personal = try String(
      contentsOf: URL(fileURLWithPath: prepared.env["ZCODE_PERSONAL_PROVIDER_CONFIG_FILE"]!),
      encoding: .utf8
    )
    #expect(personal.contains("defaultModelSelection"))
    let builtin = try String(
      contentsOf: URL(fileURLWithPath: prepared.env["ZCODE_BUILTIN_PROVIDER_CONFIG_FILE"]!),
      encoding: .utf8
    )
    #expect(builtin == "real-builtin")
  }

  @Test func cacheHitKeepsSecretAndKeyIdChangeRegenerates() async throws {
    let (factory, root, box) = try makeFactory()
    let first = try await factory.prepare()
    // 同 keyId：命中缓存——secret 与副本路径内容稳定
    let second = try await factory.prepare()
    #expect(first.env["ZCODE_CREDENTIAL_SECRET"] == second.env["ZCODE_CREDENTIAL_SECRET"])
    // keyId 变化（模拟重登：钥匙串换钥 + 凭据店随之重写）→ 缓存失效重新生成
    box.key = Data(repeating: 3, count: 32)
    let rotatedKeyId = ZcCrypto.keyId(ofKey: box.key)
    let rotatedStore: [String: String] = [
      "account-provider:coding-plan:bigmodel-team-coding-plan:account:676017xx:api-key":
        "enc:v2:os:\(rotatedKeyId):\(try seal(apiKeyPlain, key: box.key))",
      "misc:key": "enc:v2:os:\(rotatedKeyId):\(try seal("misc-value", key: box.key))",
      "plain:key": "not-encrypted",
    ]
    try JSONSerialization.data(withJSONObject: rotatedStore).write(
      to: root.appendingPathComponent("credentials.json")
    )
    let rotated = try await factory.prepare()
    #expect(
      first.env["ZCODE_CREDENTIAL_SECRET"]! != rotated.env["ZCODE_CREDENTIAL_SECRET"]!
    )
    // 只换钥匙串、店没跟上 = keyId 失配 → 抛错（嗅探守卫的禁用条件，不静默出旧副本）
    box.key = Data(repeating: 4, count: 32)
    do {
      _ = try await factory.prepare()
      Issue.record("钥匙串与凭据店 keyId 失配应抛错")
    } catch {}
  }

  @Test func credentialCopyFileIsTempAndCleanable() async throws {
    let (factory, _, _) = try makeFactory()
    let prepared = try await factory.prepare()
    let credsURL = URL(fileURLWithPath: prepared.env["ZCODE_CREDENTIALS_FILE"]!)
    // 0600：凭据副本敏感，不许组可读
    let attrs = try FileManager.default.attributesOfItem(atPath: credsURL.path)
    #expect((attrs[.posixPermissions] as? NSNumber)?.int16Value == 0o600)
    // 清理：凭据副本删除（不留盘）；非敏感两件留在 support 目录复用
    prepared.cleanup()
    #expect(!FileManager.default.fileExists(atPath: credsURL.path))
    #expect(
      FileManager.default.fileExists(
        atPath: prepared.env["ZCODE_BUILTIN_PROVIDER_CONFIG_FILE"]!
      )
    )
  }

  @Test func prepareThrowsWhenBuiltinMissing() async throws {
    let (factory, root, _) = try makeFactory()
    try FileManager.default.removeItem(at: root.appendingPathComponent("provider-root"))
    do {
      _ = try await factory.prepare()
      Issue.record("builtin 缺失应抛错（嗅探守卫的禁用条件之一）")
    } catch {
      // 预期路径
    }
  }
}
