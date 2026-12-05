import Foundation
import Testing
@testable import HerdrBridgeKit

/// mods-live-channel 02：上报入口——回环端口上的 HTTP/1，收 Claude Code 里 Mods 的上报。
/// 只从外部驱动：对进程内的端口发真实 HTTP POST，断言落在状态码、sink 收到的对象和日志上。
/// 口令错或缺失、超限、坏 JSON、认不出的上报各有各的状态码；认不出的跳过并把它的大致形状记进日志。
@Suite
struct ModsIngestEndpointTests {

  let token = "0123456789abcdef0123456789abcdef"

  actor Sink {
    var reports: [ModsReport] = []
    func add(_ report: ModsReport) { reports.append(report) }
  }

  func hello(_ sid: String = "sess-0001") -> Data {
    let json: HcJSON = ["v": 1, "ev": "hello", "sid": .string(sid), "term": "t1", "t": 1_764_498_300_000]
    return json.encoded()
  }

  func withEndpoint(
    token configured: String?,
    _ body: (ModsIngestEndpoint, Sink, LogBox) async throws -> Void
  ) async throws {
    let sink = Sink()
    let log = LogBox()
    let endpoint = try await ModsIngestEndpoint.start(
      token: { configured }, log: { log.record($0) }, sink: { await sink.add($0) })
    do {
      try await body(endpoint, sink, log)
    } catch {
      await endpoint.stop()
      throw error
    }
    await endpoint.stop()
  }

  func post(
    _ endpoint: ModsIngestEndpoint, _ body: Data, token: String?,
    path: String = ModsIngestEndpoint.reportPath, method: String = "POST"
  ) async throws -> (status: Int, body: Data) {
    var request = URLRequest(url: URL(string: "http://\(endpoint.host):\(endpoint.port)\(path)")!)
    request.httpMethod = method
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if let token { request.setValue(token, forHTTPHeaderField: ModsIngestEndpoint.tokenHeader) }
    let (data, response) = try await URLSession.shared.upload(for: request, from: body)
    return ((response as? HTTPURLResponse)?.statusCode ?? -1, data)
  }

  /// 发出去、比状态码。`#expect` 的宏展开里放不下 `try await`（闭包签名靠推断时编译器不认），先发再断。
  func expectStatus(
    _ expected: Int, _ reply: (status: Int, body: Data), sourceLine: Int = #line
  ) {
    #expect(
      reply.status == expected, "状态码应是 \(expected)，实际 \(reply.status)",
      sourceLocation: SourceLocation(fileID: #fileID, filePath: #filePath, line: sourceLine, column: 1))
  }

  // MARK: - 通

  @Test func reportReachesTheSinkParsed() async throws {
    try await withEndpoint(token: token) { endpoint, sink, log in
      let reply = try await post(endpoint, hello(), token: token)
      #expect(reply.status == 200)
      let reports = await sink.reports
      #expect(reports == [ModsReport(
        sessionId: "sess-0001", terminal: "t1", time: Date(timeIntervalSince1970: 1_764_498_300),
        event: .hello(plugin: nil, blocks: []))])
      #expect(log.lines.isEmpty, "通的上报不该记日志：\(log.lines)")
    }
  }

  @Test func bindsLoopbackOnly() async throws {
    try await withEndpoint(token: token) { endpoint, _, _ in
      #expect(endpoint.host == "127.0.0.1")
      #expect(endpoint.port > 0)
    }
  }

  @Test func stopClosesTheListener() async throws {
    let sink = Sink()
    let endpoint = try await ModsIngestEndpoint.start(token: { token }, sink: { await sink.add($0) })
    try await expectStatus(200, post(endpoint, hello(), token: token))
    await endpoint.stop()
    await #expect(throws: URLError.self) {
      _ = try await post(endpoint, hello(), token: token)
    }
  }

  // MARK: - 鉴权

  @Test func wrongOrMissingTokenIsRejectedAndLogged() async throws {
    try await withEndpoint(token: token) { endpoint, sink, log in
      try await expectStatus(401, post(endpoint, hello(), token: "deadbeef"))
      try await expectStatus(401, post(endpoint, hello(), token: token + "0"))
      try await expectStatus(401, post(endpoint, hello(), token: nil))
      #expect(await sink.reports.isEmpty)
      #expect(log.lines.count == 3, "每次拒绝记一行日志：\(log.lines)")
      #expect(log.lines.allSatisfy { $0.contains("mods") && $0.contains("口令") }, "\(log.lines)")
    }
  }

  @Test func endpointWithoutTokenRejectsEverything() async throws {
    try await withEndpoint(token: nil) { endpoint, sink, log in
      try await expectStatus(401, post(endpoint, hello(), token: token))
      try await expectStatus(401, post(endpoint, hello(), token: ""))
      #expect(await sink.reports.isEmpty)
    }
  }

  /// 配下来的口令是空串（文件还没写好、或被清空了）：同样拒绝一切，哪怕对端也带一个空头。
  @Test func emptyConfiguredTokenRejectsEverything() async throws {
    try await withEndpoint(token: "") { endpoint, sink, _ in
      try await expectStatus(401, post(endpoint, hello(), token: ""))
      try await expectStatus(401, post(endpoint, hello(), token: token))
      #expect(await sink.reports.isEmpty)
    }
  }

  /// 鉴权排在体积前面：没带对口令的超限请求按 401 回，不替人读满 4 MiB 再告诉它超了。
  @Test func authIsCheckedBeforeSize() async throws {
    try await withEndpoint(token: token) { endpoint, sink, _ in
      let big = Data(count: ModsIngestEndpoint.maxBodyBytes + 1)
      try await expectStatus(401, post(endpoint, big, token: "wrong"))
      #expect(await sink.reports.isEmpty)
    }
  }

  // MARK: - 体积

  @Test func oversizedBodyIsRejected() async throws {
    try await withEndpoint(token: token) { endpoint, sink, log in
      let big = Data(count: ModsIngestEndpoint.maxBodyBytes + 1)
      try await expectStatus(413, post(endpoint, big, token: token))
      #expect(await sink.reports.isEmpty)
      #expect(log.lines.contains { $0.contains("413") }, "超限要记日志：\(log.lines)")
    }
  }

  // MARK: - 认不出的内容

  @Test func malformedJsonIsRejected() async throws {
    try await withEndpoint(token: token) { endpoint, sink, log in
      try await expectStatus(400, post(endpoint, Data("not json".utf8), token: token))
      try await expectStatus(400, post(endpoint, Data("[1,2]".utf8), token: token))
      #expect(await sink.reports.isEmpty)
      #expect(log.lines.count == 2, "坏 JSON 各记一行：\(log.lines)")
    }
  }

  /// 官方以后给 Mods 加新事件、或本 bridge 没跟上的形状：跳过这一条、回 422、日志里有事件名和大致形状。
  @Test func unknownEventIsSkippedWithItsShape() async throws {
    try await withEndpoint(token: token) { endpoint, sink, log in
      let json: HcJSON = [
        "v": 1, "ev": "turn.step", "sid": "sess-0001", "term": "t1", "t": 1,
        "e": ["kind": "engine", "ref": 7, "text": "不该进日志的正文"],
      ]
      try await expectStatus(422, post(endpoint, json.encoded(), token: token))
      #expect(await sink.reports.isEmpty)
      #expect(log.lines.count == 1, "\(log.lines)")
      let line = log.lines[0]
      #expect(line.contains("mods") && line.contains("turn.step") && line.contains("422"), "\(line)")
      // 形状 = 键名和类型，不带内容的值
      #expect(line.contains("e") && line.contains("kind") && line.contains("ref"), "\(line)")
      #expect(!line.contains("不该进日志的正文"), "日志里不该有上报的内容：\(line)")
    }
  }

  @Test func unknownVersionIsRejected() async throws {
    try await withEndpoint(token: token) { endpoint, sink, _ in
      let json: HcJSON = ["v": 2, "ev": "hello", "sid": "sess-0001"]
      try await expectStatus(422, post(endpoint, json.encoded(), token: token))
      #expect(await sink.reports.isEmpty)
    }
  }

  /// 认识的事件、缺了必填的字段（没有会话号 / 片段没有 step）：同样是认不出，422。
  @Test func knownEventMissingRequiredFieldsIsRejected() async throws {
    try await withEndpoint(token: token) { endpoint, sink, log in
      let noSid: HcJSON = ["v": 1, "ev": "hello", "term": "t1"]
      try await expectStatus(422, post(endpoint, noSid.encoded(), token: token))
      let noStep: HcJSON = ["v": 1, "ev": "delta", "sid": "sess-0001", "block": 1, "kind": "text", "text": "你"]
      try await expectStatus(422, post(endpoint, noStep.encoded(), token: token))
      #expect(await sink.reports.isEmpty)
      #expect(log.lines.count == 2, "\(log.lines)")
    }
  }

  /// 旧版 Mods 的落盘行每条都会 422（mods-outdated 之前两天刷了 691 行）：日志按「会话 + 事件」限速——
  /// 第 1 条必记、第 2 条不记、第 101 条再记并带累计数；会话号取原始对象里的 `sid`（前 8 位）；不同会话各算各的。
  @Test func unknownReportsAreRateLimitedPerSessionAndEvent() async throws {
    try await withEndpoint(token: token) { endpoint, sink, log in
      let bad: HcJSON = ["v": 1, "ev": "append", "sid": "sess-abcd1234", "t": 1, "door": "response"]
      try await expectStatus(422, post(endpoint, bad.encoded(), token: token))
      try #require(log.lines.count == 1, "首条必记：\(log.lines)")
      #expect(log.lines[0].contains("sess-ab") && log.lines[0].contains("append"), "\(log.lines[0])")
      #expect(!log.lines[0].contains("已累计"), "\(log.lines[0])")
      // 第 2 条到第 100 条：都不记
      for _ in 2...100 {
        try await expectStatus(422, post(endpoint, bad.encoded(), token: token))
      }
      try #require(log.lines.count == 1, "限速之内不该再记：\(log.lines)")
      // 第 101 条：再记，带累计数
      try await expectStatus(422, post(endpoint, bad.encoded(), token: token))
      try #require(log.lines.count == 2, "\(log.lines)")
      #expect(log.lines[1].contains("已累计 101 条"), "\(log.lines[1])")
      // 别的会话另算：首条必记
      let other: HcJSON = ["v": 1, "ev": "append", "sid": "sess-ffff0000", "t": 1, "door": "response"]
      try await expectStatus(422, post(endpoint, other.encoded(), token: token))
      try #require(log.lines.count == 3, "不同会话各算各的：\(log.lines)")
      #expect(!log.lines[2].contains("已累计"), "\(log.lines[2])")
      #expect(await sink.reports.isEmpty)
    }
  }

  /// 04 票：hello 带着 Mods 手上进行中的各块的全文（心跳、失败后的补报），解析后原样交给实时会话台。
  @Test func helloCarriesInProgressBlocksThroughToTheStage() async throws {
    try await withEndpoint(token: token) { endpoint, sink, _ in
      let json: HcJSON = [
        "v": 1, "ev": "hello", "sid": "sess-0001", "t": 1,
        "plugin": ["name": "herdr-chat-bridge", "version": "0.1.0"],
        "blocks": [
          ["step": ["turn": "turn-1", "index": 0], "block": 0, "kind": "thinking", "text": "想一想"],
          ["step": ["turn": "turn-1", "index": 0], "block": 1, "kind": "text", "text": "你好"],
        ],
      ]
      try await expectStatus(200, post(endpoint, json.encoded(), token: token))
      let reports = await sink.reports
      try #require(reports.count == 1)
      guard case .hello(let plugin, let blocks) = reports[0].event else {
        Issue.record("应为 hello：\(reports[0].event)")
        return
      }
      let step = ModsStep(turn: "turn-1", index: 0)
      #expect(plugin == "herdr-chat-bridge@0.1.0")
      #expect(
        blocks == [
          ModsLiveBlock(step: step, block: 0, kind: .thinking, text: "想一想"),
          ModsLiveBlock(step: step, block: 1, kind: .text, text: "你好"),
        ])
    }
  }

  /// 02 票的 Mods 发的 hello 不带 blocks：认得，当作「手上没有进行中的块」。
  @Test func helloWithoutBlocksIsStillAccepted() async throws {
    try await withEndpoint(token: token) { endpoint, sink, _ in
      try await expectStatus(200, post(endpoint, hello(), token: token))
      guard case .hello(_, let blocks)? = await sink.reports.first?.event else {
        Issue.record("应为 hello")
        return
      }
      #expect(blocks.isEmpty)
    }
  }

  /// hello 里的块有一块认不出（没有 step、种类不认识、不是对象）：整条认不出，422——宁可等 Mods 下一次
  /// 心跳重来，也不按残缺的集合去撤块。
  @Test func helloWithAnUnreadableBlockIsRejected() async throws {
    try await withEndpoint(token: token) { endpoint, sink, _ in
      let good: HcJSON = ["step": ["turn": "turn-1", "index": 0], "block": 1, "kind": "text", "text": "你"]
      let noStep: HcJSON = ["block": 1, "kind": "text", "text": "你"]
      let badKind: HcJSON = ["step": ["turn": "turn-1", "index": 0], "block": 1, "kind": "tool", "text": "ls"]
      let cases: [HcJSON] = [
        ["v": 1, "ev": "hello", "sid": "sess-0001", "blocks": .array([good, noStep])],
        ["v": 1, "ev": "hello", "sid": "sess-0001", "blocks": .array([badKind, good])],
        ["v": 1, "ev": "hello", "sid": "sess-0001", "blocks": ["x"]],
      ]
      for json in cases {
        try await expectStatus(422, post(endpoint, json.encoded(), token: token))
      }
      #expect(await sink.reports.isEmpty)
    }
  }

  // MARK: - 路由

  @Test func unknownPathOrMethodIs404() async throws {
    try await withEndpoint(token: token) { endpoint, sink, _ in
      try await expectStatus(404, post(endpoint, hello(), token: token, path: "/other"))
      try await expectStatus(404, post(endpoint, hello(), token: token, method: "PUT"))
      try await expectStatus(404, post(endpoint, Data(), token: token, method: "GET"))
      #expect(await sink.reports.isEmpty)
    }
  }

  /// 之后的上报照常：认不出的一条不影响后面的。
  @Test func rejectedReportDoesNotPoisonTheEndpoint() async throws {
    try await withEndpoint(token: token) { endpoint, sink, _ in
      try await expectStatus(400, post(endpoint, Data("not json".utf8), token: token))
      try await expectStatus(200, post(endpoint, hello(), token: token))
      #expect(await sink.reports.count == 1)
    }
  }
}
