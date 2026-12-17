import Foundation
import HerdrBridgeKit
import Testing

/// whois 对端校验 / token——逐条移植 bridge/test/ws/guard.test.ts（bun 版为规格）。
/// 监听地址的校验搬到了 ListenPlanTests。
@Suite
struct GuardTests {

  static let fakeTailscale = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/fake_tailscale.sh")
    .path

  @Test func loopbackPassesWithoutWhois() async throws {
    let verify = WhoisVerifier(command: ["/bin/zsh", Self.fakeTailscale])
    #expect(try await verify.verify(ip: "127.0.0.1"))
    #expect(try await verify.verify(ip: "::1"))
    #expect(try await verify.verify(ip: "::ffff:127.0.0.1"))
  }

  @Test func whoisParsesUserAndExpectedUserMustMatch() async throws {
    let verify = WhoisVerifier(command: ["/bin/zsh", Self.fakeTailscale])
    #expect(try await verify.verify(ip: "100.119.43.15"))  // fake 输出 gaozimeng0425@gmail.com
    let strict = WhoisVerifier(command: ["/bin/zsh", Self.fakeTailscale], expectedUser: "gaozimeng0425@gmail.com")
    #expect(try await strict.verify(ip: "100.119.43.15"))
    let wrong = WhoisVerifier(command: ["/bin/zsh", Self.fakeTailscale], expectedUser: "other@x.com")
    #expect(!(try await wrong.verify(ip: "100.119.43.15")))
  }

  @Test func whoisDenyThrows() async {
    let verify = WhoisVerifier(command: ["/bin/zsh", Self.fakeTailscale, "--deny"])
    await #expect(throws: (any Error).self) {
      _ = try await verify.verify(ip: "100.1.2.3")
    }
  }

  @Test func ensureTokenGeneratesOnceWith600Perms() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("tok-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let path = dir.appendingPathComponent("token")

    let first = try TokenStore.ensureToken(at: path)
    #expect(first.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil)
    let attrs = try FileManager.default.attributesOfItem(atPath: path.path)
    #expect((attrs[.posixPermissions] as? NSNumber)?.uint16Value == 0o600)
    #expect(try TokenStore.ensureToken(at: path) == first)
  }
}
