import Foundation
@testable import HerdrBridgeKit
import Testing

/// opencode 本机服务的客户端（agent-adapters 11）。系统边界上替身：本机起一个 HTTP 桩（`OpencodeStub`，照真服务的样子回放），
/// 登记文件写在临时目录。看的是：读不读得到登记、带不带认证、分页拉不拉得全、连不上各算哪种「不可用」、口令不进任何错误。
@Suite
final class OpencodeServiceTests {

  let password = "stub-password-7f3a9c"

  /// 起桩 + 写登记文件 + 建客户端。`registration` 缺省照真服务的样子写（id / version / url / pid / password）。
  func withService(
    pageSize: Int = 100,
    timeout: TimeInterval = 10,
    registration: ((String) -> [String: HcJSON])? = nil,
    _ body: (OpencodeService, OpencodeStub) async throws -> Void
  ) async throws {
    let stub = try await OpencodeStub.start(password: password)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("opencode-service-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let file = dir.appendingPathComponent("service.json")
    let written = registration?(stub.url) ?? [
      "id": "ac757413-79b9-429d-be27-2d4aadb5b198", "version": "2.4.5", "url": .string(stub.url),
      "pid": 66_870, "password": .string(password),
    ]
    try HcJSON.object(written).encoded().write(to: file)
    let service = OpencodeService(registrationFile: file.path, pageSize: pageSize, timeout: timeout)
    do {
      try await body(service, stub)
    } catch {
      await stub.stop()
      try? FileManager.default.removeItem(at: dir)
      throw error
    }
    await stub.stop()
    try? FileManager.default.removeItem(at: dir)
  }

  /// 取一个会话：照真服务的样子配上会话信息与消息。
  func serve(_ stub: OpencodeStub, _ session: String, messages: [String], info: [String: HcJSON] = ["id": .string("x")]) {
    stub.serve(session: session, messages: OpencodeFixture.messages(messages), info: info)
  }

  // MARK: - 找到服务、认证、分页

  /// 读登记文件找到服务，带 Basic 认证（用户名 opencode、登记里的口令）取回这个会话的全部消息，按先后。
  @Test func findsTheServiceInTheRegistrationAndAuthenticates() async throws {
    try await withService { service, stub in
      serve(stub, "ses_a", messages: OpencodeFixture.firstTurn)
      let messages = try await service.messages(of: "ses_a")
      let ids = messages.compactMap { $0["id"]?.string }
      #expect(ids.map { String($0.prefix(12)) } == [
        "msg_2538e775", "msg_2538e786", "msg_2538e8db", "msg_2538ea44", "msg_2538ebee",
      ], "\(ids)")
      let requests = stub.requests
      let paths = requests.map { $0.path }
      #expect(paths == ["/api/session/ses_a/message", "/api/session/ses_a/message"], "一页 + 一张空页")
      // `#expect` 里放不了键路径实参（宏展开编不过），先取出来
      let authorized = requests.allSatisfy { $0.authorized }
      #expect(authorized, "每个请求都带着对的认证头")
    }
  }

  /// 分页拉全：第一页带 order=asc 与一页几条，之后只跟着 cursor.next 走；末页也带 next，所以靠空页知道到底了。
  @Test func followsTheCursorUntilAnEmptyPage() async throws {
    try await withService(pageSize: 100) { service, stub in
      serve(stub, "ses_big", messages: OpencodeFixture.compacted)
      let messages = try await service.messages(of: "ses_big")
      #expect(messages.count == 249, "\(messages.count)")
      // 按先后：与夹具同序
      let expected = OpencodeFixture.messages(OpencodeFixture.compacted).compactMap { $0["id"]?.string }
      #expect(messages.compactMap { $0["id"]?.string } == expected, "各页接起来就是夹具的先后")
      let requests = stub.requests
      #expect(requests.count == 4, "三页 + 一张空页：\(requests.map { "\($0.query)" })")
      #expect(requests.first?.query["order"] == "asc")
      #expect(requests.first?.query["limit"] == "100")
      #expect(requests.first?.query["cursor"] == nil)
      #expect(requests.dropFirst().allSatisfy { $0.query["cursor"] != nil && $0.query["order"] == nil }, "之后不带 order")
      let limited = requests.dropFirst().allSatisfy { $0.query["limit"] == "100" }
      #expect(limited, "翻页时 limit 照带（不带的话服务端按它自己的缺省给）：\(requests.map { "\($0.query)" })")
    }
  }

  // MARK: - 用不了的时候

  /// 跑一段会抛的代码，交出它抛的错（没抛 = nil）。`#expect(throws:)` 里放 async 调用看不到实际抛的是什么。
  func thrown(_ body: () async throws -> Void) async -> Error? {
    do {
      try await body()
      return nil
    } catch {
      return error
    }
  }

  /// 没有登记文件（共享服务没开、或被关了）：不可用——没登记。连请求都不发。
  @Test func noRegistrationIsUnavailable() async throws {
    try await withService { service, stub in
      try FileManager.default.removeItem(atPath: service.registrationFile)
      let error = await thrown { _ = try await service.messages(of: "ses_a") }
      #expect(error as? OpencodeServiceError == .unavailable(.notRegistered), "\(String(describing: error))")
      #expect(stub.requests.isEmpty)
    }
  }

  /// 登记在，但那个端口上没人应（服务停了、登记过期）：不可用——连不上。
  @Test func aServiceThatIsNotRunningIsUnreachable() async throws {
    // 起一个桩只为拿到一个空闲端口，随即停掉：登记指向一个没人听的端口
    let dead = try await OpencodeStub.start(password: password)
    let url = dead.url
    await dead.stop()
    try await withService(registration: { _ in ["url": .string(url), "password": .string(self.password)] }) { service, _ in
      let error = await thrown { _ = try await service.messages(of: "ses_a") }
      #expect(error as? OpencodeServiceError == .unavailable(.unreachable), "\(String(describing: error))")
    }
  }

  /// 口令不对（服务重起后换了口令、登记是旧的）：不可用——口令不对。口令不进错误——对的那个、错的那个都不进。
  @Test func aWrongPasswordIsUnauthorizedAndNoPasswordReachesTheError() async throws {
    try await withService(registration: { url in
      ["url": .string(url), "password": .string("wrong-password-51bd7e")]
    }) { service, _ in
      let error = await thrown { _ = try await service.messages(of: "ses_a") }
      #expect(error as? OpencodeServiceError == .unavailable(.unauthorized), "\(String(describing: error))")
      let text = String(describing: error) + " " + String(reflecting: error)
      #expect(!text.contains("wrong-password-51bd7e") && !text.contains(password), "错误里带了口令：\(text)")
    }
  }

  /// 登记的不是本机回环地址（有人把服务开到了别的网卡上）：不连——口令是明文发出去的，不能出这台 Mac。
  @Test func anAddressThatIsNotLoopbackIsNeverContacted() async throws {
    try await withService(registration: { _ in
      ["url": "http://192.168.1.20:49374", "password": .string(self.password)]
    }) { service, stub in
      let error = await thrown { _ = try await service.messages(of: "ses_a") }
      #expect(error as? OpencodeServiceError == .unavailable(.notLocal), "\(String(describing: error))")
      #expect(stub.requests.isEmpty)
    }
  }

  /// 服务应了但一直不回话：不可用——没有应答（等满一次请求的时限）。
  @Test func aServiceThatNeverAnswersTimesOut() async throws {
    try await withService(timeout: 0.3) { service, stub in
      serve(stub, "ses_a", messages: OpencodeFixture.firstTurn)
      stub.fail(next: .delay(.seconds(5)))
      let error = await thrown { _ = try await service.messages(of: "ses_a") }
      #expect(error as? OpencodeServiceError == .unavailable(.timedOut), "\(String(describing: error))")
    }
  }

  // MARK: - 不是「用不了」的失败

  /// 服务在、口令也对，但这个会话在它那里没有了：不是用不了，是找不到（适配器按空会话算）。
  @Test func aSessionTheServiceDoesNotHaveIsNotFound() async throws {
    try await withService { service, _ in
      let error = await thrown { _ = try await service.messages(of: "ses_gone") }
      #expect(error as? OpencodeServiceError == .notFound, "\(String(describing: error))")
    }
  }

  /// 服务自己出了岔子（5xx）：不是用不了，是读会话失败。
  @Test func aBrokenAnswerIsNotUnavailable() async throws {
    try await withService { service, stub in
      stub.fail(next: .status(500))
      let error = await thrown { _ = try await service.messages(of: "ses_a") }
      #expect(error as? OpencodeServiceError == .badResponse("HTTP 500"), "\(String(describing: error))")
    }
  }

  /// 游标不往前走（服务端的岔子）：不无限翻下去，按读会话失败回。
  @Test func aCursorThatDoesNotAdvanceStopsThePaging() async throws {
    try await withService(pageSize: 2) { service, stub in
      serve(stub, "ses_a", messages: OpencodeFixture.firstTurn)
      stub.fail(next: .stuckCursor)
      let error = await thrown { _ = try await service.messages(of: "ses_a") }
      #expect(error as? OpencodeServiceError == .badResponse("游标不往前走"), "\(String(describing: error))")
      #expect(stub.requests.count <= 4, "没有无限翻下去：\(stub.requests.count) 个请求")
    }
  }

  /// 登记文件的缺省位置照 opencode 自己的客户端：`XDG_STATE_HOME` 设了在它下面，没设（或是空串）在 `~/.local/state`。
  @Test func theRegistrationFileFollowsXdgStateHome() {
    #expect(OpencodeService.defaultRegistrationFile(env: ["XDG_STATE_HOME": "/tmp/xdg-state"]) == "/tmp/xdg-state/opencode/service.json")
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    #expect(OpencodeService.defaultRegistrationFile(env: [:]) == home + "/.local/state/opencode/service.json")
    #expect(OpencodeService.defaultRegistrationFile(env: ["XDG_STATE_HOME": ""]) == home + "/.local/state/opencode/service.json")
  }
}
