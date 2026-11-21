import Foundation
import HerdrBridgeKit

/// ZcodeWriter/ZcodeChatSource 写路径测试共用的脚手架：一套 fixture 凭据店 +
/// builtin 树 + 真 ZcodeTurnEnvFactory + 假 CLI 的 argv/env 账本（照
/// ZcodeCredentialsTests 的 fixture 造法，供两个测试文件复用）。
struct ZcodeWriteScaffold {
  let writer: ZcodeWriter
  let root: URL
  let argvLog: URL
  let envLog: URL

  static let fakeCliPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/fake_zcode_cli.py")
    .path

  static let framesPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/zcode_stream.jsonl")
    .path

  static func build(
    extraCliEnv: [String: String] = [:],
    acceptTimeout: Duration = .seconds(10),
    /// 编排嗅探禁用：builtin 树摆空目录（prepare 抛「builtin release 缺失」）
    brokenBuiltin: Bool = false,
    log: @escaping @Sendable (String) -> Void = { _ in }
  ) throws -> ZcodeWriteScaffold {
    let osKey = Data((0..<32).map { UInt8($0 & 0xFF) })
    let osKeyId = ZcCrypto.keyId(ofKey: osKey)
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("zc-write-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

    func seal(_ plain: String) throws -> String {
      try ZcCrypto.seal(Data(plain.utf8), key: osKey)
    }
    let store: [String: String] = [
      "account-provider:coding-plan:bigmodel-team-coding-plan:account:676017xx:api-key":
        "enc:v2:os:\(osKeyId):\(try seal("fake-api-key-0000000000000000"))",
    ]
    let credsURL = root.appendingPathComponent("credentials.json")
    try JSONSerialization.data(withJSONObject: store).write(to: credsURL)

    let builtinRoot = root.appendingPathComponent("provider-root", isDirectory: true)
    if !brokenBuiltin {
      let builtinDir = builtinRoot
        .appendingPathComponent("3.19.1", isDirectory: true)
        .appendingPathComponent("endpoint-abc", isDirectory: true)
      try FileManager.default.createDirectory(at: builtinDir, withIntermediateDirectories: true)
      try "{\"models\":[]}".write(
        to: builtinDir.appendingPathComponent("zcode-builtin.json"),
        atomically: true, encoding: .utf8
      )
    } else {
      try FileManager.default.createDirectory(at: builtinRoot, withIntermediateDirectories: true)
    }

    let argvLog = root.appendingPathComponent("argv.log")
    let envLog = root.appendingPathComponent("env.log")

    let factory = ZcodeTurnEnvFactory(deps: ZcodeTurnEnvFactory.Deps(
      readOsKey: { osKey },
      credentialsURL: credsURL,
      secretGen: { ZcCrypto.randomSecretHex() },
      supportDirectory: root.appendingPathComponent("support", isDirectory: true),
      builtinRoot: builtinRoot
    ))
    let writer = ZcodeWriter(config: ZcodeWriter.Config(
      command: ["/usr/bin/python3", fakeCliPath],
      envFactory: factory,
      acceptTimeout: acceptTimeout,
      extraEnv: extraCliEnv.merging([
        "FAKE_ZCODE_ARGV_LOG": argvLog.path,
        "FAKE_ZCODE_ENV_LOG": envLog.path,
      ]) { _, new in new },
      log: log
    ))
    return ZcodeWriteScaffold(writer: writer, root: root, argvLog: argvLog, envLog: envLog)
  }

  func argvLines() -> [String] {
    (try? String(contentsOf: argvLog, encoding: .utf8))?
      .split(separator: "\n").map(String.init) ?? []
  }

  func envLines() -> [String] {
    (try? String(contentsOf: envLog, encoding: .utf8))?
      .split(separator: "\n").map(String.init) ?? []
  }
}
