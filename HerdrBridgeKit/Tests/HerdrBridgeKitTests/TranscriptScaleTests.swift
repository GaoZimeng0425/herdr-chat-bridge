@testable import HerdrBridgeKit
import Foundation
import Testing

/// 2026-11-28 真机回归：手机一连上，mac bridge 吃满一个核、两分半涨到 5.4GB。
/// 根因 = 每次 poll 都把会话文件从头解析一遍（203MB / 3 万行一轮约 4 秒，追不上 2 秒一拍），
/// 叠加 JSONSerialization 的解析树是自动释放对象、追不上时循环从不让出线程 → 无人回收。
/// 前两个测试钉 CPU、最后一个钉内存；数据按真实大会话的形状合成（体积大头是与聊天无关的大行）。
/// 同组串行：计时与内存读数不该被同组的其他测试搅到。别的组仍并行，所以这里的断言只用
/// 同进程的相对比较、线程局部的计数，或「释放前后之差」这种两次读数之间只隔一次释放的窗口。
@Suite(.serialized)
struct TranscriptScaleTests {

  private func writeTemporary(_ lines: [String]) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("scale-\(UUID().uuidString).jsonl")
    try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    return url
  }

  private func append(_ text: String, to url: URL) throws {
    try append(Data(text.utf8), to: url)
  }

  private func append(_ data: Data, to url: URL) throws {
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    _ = try handle.seekToEnd()
    try handle.write(contentsOf: data)
  }

  // MARK: - CPU：文件没变时 poll 只该看一眼文件大小

  @Test func idlePollsDoNotRereadTheFile() throws {
    let file = try writeTemporary(SyntheticTranscript.lines(turns: 200, fillerBytesPerTurn: 16_000))
    defer { try? FileManager.default.removeItem(at: file) }
    let reader = TranscriptReader(filePath: file.path, terminal: "t")
    let started = ContinuousClock.now
    #expect(reader.readAll().count == 400)
    let firstRead = started.duration(to: .now)

    var polls = Duration.zero
    for _ in 0..<20 {
      let t = ContinuousClock.now
      let delta = reader.poll()
      polls += t.duration(to: .now)
      #expect(delta.appended.isEmpty && delta.updated.isEmpty && !delta.reset)
    }
    // 回归时每次 poll ≈ 一整次首读（共 20 倍）；修后只剩一次 stat，20 次合计远不到一次首读
    #expect(polls < firstRead, "20 次空 poll 共 \(polls)，首读 \(firstRead)")
  }

  // MARK: - CPU：追加一行只花一行的钱

  @Test func appendingCostsOnlyTheNewLines() throws {
    let file = try writeTemporary(SyntheticTranscript.lines(turns: 400, fillerBytesPerTurn: 16_000))
    defer { try? FileManager.default.removeItem(at: file) }
    let reader = TranscriptReader(filePath: file.path, terminal: "t")
    let started = ContinuousClock.now
    _ = reader.readAll()
    let firstRead = started.duration(to: .now)

    var cheapest = firstRead  // 取最小值：调度抖动只会让单次变慢
    for i in 0..<8 {
      try append(SyntheticTranscript.userLine(index: 10_000 + i) + "\n", to: file)
      let t = ContinuousClock.now
      let delta = reader.poll()
      cheapest = min(cheapest, t.duration(to: .now))
      #expect(delta.appended.last?.parts == [.text("第 \(10_000 + i) 句")], "第 \(i) 次追加的事件")
    }
    // 回归时每追加一行都把整份文件重新归一化（单次 ≈ 首读的大半）；修后只处理这一行
    #expect(cheapest < firstRead / 5, "最便宜的一次 poll \(cheapest)，首读 \(firstRead)")
  }

  // MARK: - 行为：不管怎么分块写入，增量读出来的始终等于重新从头读一遍

  @Test func incrementalReadAlwaysMatchesAFreshFullRead() throws {
    let lines = SyntheticTranscript.lines(turns: 80, fillerBytesPerTurn: 40_000)
    let file = try writeTemporary([])
    defer { try? FileManager.default.removeItem(at: file) }
    let reader = TranscriptReader(filePath: file.path, terminal: "t")
    #expect(reader.readAll().isEmpty)

    // 确定性的伪随机块长：小的会切在行中间、一次带上好几行、或者正好落在换行符上；
    // 平均每 8 步来一块 1.5MB 的，让这一次 poll 也要分好几块读
    let text = Data((lines.joined(separator: "\n") + "\n").utf8)
    var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
    var position = 0
    var steps = 0
    var bigSteps = 0
    while position < text.count {
      seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      let small = Int(seed >> 33) % 9_000 + 1
      let big = small.isMultiple(of: 8)
      let end = min(position + (big ? 1_500_000 : small), text.count)
      try append(text[position..<end], to: file)
      position = end
      let delta = reader.poll()
      #expect(!delta.reset)
      steps += 1
      if big { bigSteps += 1 }
      if steps.isMultiple(of: 3) || position == text.count {
        #expect(
          reader.currentMessages == TranscriptReader(filePath: file.path, terminal: "t").readAll(),
          "写到第 \(position) 字节后")
      }
    }
    #expect(bigSteps >= 2)  // 「一次 poll 要读多块」确实被走到
    #expect(reader.currentMessages.count == 160)
  }

  // MARK: - 行为：首读一份超过读取块大小的文件（含横跨多块的单行），结果与一次性归一化相同

  @Test func firstReadOfAMultiChunkFileMatchesOneShotNormalization() throws {
    let lines = SyntheticTranscript.lines(turns: 8, fillerBytesPerTurn: 2_400_000)  // 单行最大 1.2MB，跨块
    let file = try writeTemporary(lines)
    defer { try? FileManager.default.removeItem(at: file) }
    let reader = TranscriptReader(filePath: file.path, terminal: "t")
    reader.readAll()

    let expected = normalizeIndexed(lines, terminal: "t")
    var lineStarts: [Int] = []
    var offset = 0
    for line in lines {
      lineStarts.append(offset)
      offset += line.utf8.count + 1
    }
    #expect(reader.currentMessages.count == 16)
    #expect(reader.currentMessages == expected.messages)
    // 每条消息首条记录的字节偏移 = 它那一行的行首（快照与翻页的切点靠它）
    #expect(reader.currentTranscript.offsets == expected.firstLines.map { lineStarts[$0] })
  }

  // MARK: - 内存：解析树不滞留在当前线程的延迟释放池里

  /// 一段同步代码往**当前线程**的延迟释放池里塞了几个对象。
  ///
  /// 池是每线程一份；`objc_autoreleasePoolPush` 返回的是池里的位置，调用前后各取一次，
  /// 位置之差就是期间塞进来的对象数（两次 push 各占一格，减掉）。只看当前线程，并行跑的邻座
  /// 测试影响不到它；恰好跨页的罕见情况由调用方「多次取众数」压掉。依赖 ObjC 运行时的这一
  /// 实现行为——它若变了，这里会稳定变红，不会悄悄放过。
  private func autoreleasedObjects(during body: () -> Void) -> Int {
    typealias Push = @convention(c) () -> UnsafeMutableRawPointer
    typealias Pop = @convention(c) (UnsafeMutableRawPointer) -> Void
    let handle = dlopen(nil, RTLD_NOW)
    let push = unsafeBitCast(dlsym(handle, "objc_autoreleasePoolPush")!, to: Push.self)
    let pop = unsafeBitCast(dlsym(handle, "objc_autoreleasePoolPop")!, to: Pop.self)
    let before = push()
    body()
    let after = push()
    pop(after)
    pop(before)
    return (after - before) / MemoryLayout<AnyObject>.stride - 1
  }

  @Test func parseLeavesNothingInTheThreadsReleaseQueue() {
    let data = Data(#"{"type":"assistant","message":{"id":"m1","content":[{"type":"text","text":"你好"}]}}"#.utf8)
    var counts: [Int] = []
    for _ in 0..<5 { counts.append(autoreleasedObjects { _ = HcJSON.parse(data) }) }
    // 回归时每次都把整棵解析树留在线程的延迟释放池里（2 个对象，活到线程让出；203MB 的会话
    // 一轮就是 180MB，追不上时线程从不让出）
    #expect(counts.filter { $0 == 0 }.count >= 4, "每次解析留在当前线程延迟释放池里的对象数 \(counts)")
  }

  // MARK: - 内存：截出来的预览不再钉着来源的大字符串

  /// 进程当前正在使用的分配字节数（MB）。只在「释放前后之差」里用：两次读数之间只隔一次释放，
  /// 并行的邻座测试来不及干扰。
  private func bytesInUseMB() -> Double { Double(mstats().bytes_used) / 1_048_576 }

  @Test func truncatedPreviewsDoNotPinTheirSource() {
    // 一次工具调用，结果是 64MB 的输出（经 JSON 解析得到，与真实路径一致：这样截断面对的
    // 才是桥接来的字符串）
    let toolUse = #"{"type":"assistant","uuid":"a1","message":{"id":"m1","role":"assistant","content":[{"type":"tool_use","id":"toolu_1","name":"Bash","input":{"command":"cat big.log","description":"看日志"}}]}}"#
    let toolResult = Data(
      #"{"type":"user","uuid":"r1","message":{"role":"user","content":[{"tool_use_id":"toolu_1","type":"tool_result","content":""#.utf8
    ) + Data(repeating: 0x61, count: 64 << 20) + Data("\"}]}}".utf8)
    let lines = [toolUse, String(decoding: toolResult, as: UTF8.self)]
    var messages: [ChatMsg] = []
    autoreleasepool { messages = normalizeRecords(lines, terminal: "t") }  // 解析树在这里面就放掉了
    do {
      guard case .tool(let call)? = messages.first?.parts.first else {
        Issue.record("没归一化出工具调用")
        return
      }
      #expect(call.result?.preview == String(repeating: "a", count: 500) + "…")  // 前 500 字加省略号
    }
    // 来源（解析树）已经放掉：这条消息还占着多少，就是预览自己钉着的量
    let before = bytesInUseMB()
    messages.removeAll()
    let held = before - bytesInUseMB()
    // 性质：截断产物是独立存储。工具输出动辄几十 KB，预览若还引用着来源，
    // 一份 2.2MB 的消息就能在内存里占出上百 MB
    #expect(held < 8, "来源已放掉，这条只有 500 字预览的消息仍占着 \(held)MB")
  }

  @Test func readingLeavesNothingInTheThreadsReleaseQueue() throws {
    // 比一个读取块大得多：首读要分十几块
    let file = try writeTemporary(SyntheticTranscript.lines(turns: 3, fillerBytesPerTurn: 2_400_000))
    defer { try? FileManager.default.removeItem(at: file) }
    var counts: [Int] = []
    for _ in 0..<5 {
      let reader = TranscriptReader(filePath: file.path, terminal: "t")
      counts.append(autoreleasedObjects { _ = reader.readAll() })
    }
    // 回归时每读一块留一个对象（read 返回的 Data 是自动释放对象）：206MB 的会话首读后挂了 212MB，
    // 是归一化结果（5MB）的 40 倍
    #expect(counts.filter { $0 == 0 }.count >= 4, "每次首读留在当前线程延迟释放池里的对象数 \(counts)")
  }

  @Test func pagingLeavesNothingInTheThreadsReleaseQueue() throws {
    // 约 6MB：连翻五页，每页要倒读好几个块、逐行判分组
    let file = try writeTemporary(SyntheticTranscript.lines(turns: 180, fillerBytesPerTurn: 16_000))
    defer { try? FileManager.default.removeItem(at: file) }
    let size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0
    var counts: [Int] = []
    var cursor: Int? = nil
    for _ in 0..<5 {
      var page = TranscriptPage(messages: [], olderOffset: nil)
      counts.append(
        autoreleasedObjects {
          page = readPageBackward(path: file, terminal: "t", end: cursor ?? size, limit: 20)
        })
      #expect(!page.messages.isEmpty)
      cursor = page.olderOffset
    }
    // 回归时逐行剥系统标签、每块读取都会留下延迟释放对象
    #expect(counts.filter { $0 == 0 }.count >= 4, "每次翻页留在当前线程延迟释放池里的对象数 \(counts)")
  }

  // MARK: - 内存：首读后只留消息，不留整份文件

  @Test func firstReadKeepsMessagesNotTheWholeFile() throws {
    // 45MB 的文件只开出 20 条消息
    let file = try writeTemporary(SyntheticTranscript.lines(turns: 10, fillerBytesPerTurn: 3_000_000))
    defer { try? FileManager.default.removeItem(at: file) }
    var reader: TranscriptReader? = TranscriptReader(filePath: file.path, terminal: "t")
    #expect(reader?.readAll().count == 20)
    // 读取器自己还占着多少（释放前后之差）：回归时它留着全量行，这里就是整个文件
    let before = bytesInUseMB()
    reader = nil
    let retained = before - bytesInUseMB()
    #expect(retained < 16, "首读后读取器仍占着 \(retained)MB（消息本身不到 1MB）")
  }

  // MARK: - 行为：读到一半失败，状态停在最后一个成功的块之后

  private struct InjectedReadError: Error {}

  @Test func aFailedReadLeavesTheCursorAfterTheLastGoodChunk() throws {
    let lines = (1...3).map { SyntheticTranscript.userLine(index: $0) }
    let file = try writeTemporary(lines)
    defer { try? FileManager.default.removeItem(at: file) }
    let reader = TranscriptReader(filePath: file.path, terminal: "t")

    // 假的读取器：每次给 50 字节，读完前 6 块（落在第 2 行中间）后抛错一次，之后照常
    let text = Data((lines.joined(separator: "\n") + "\n").utf8)
    var position = 0
    var readsBeforeFailure = 6
    let read: TranscriptReader.ChunkReader = { size in
      if readsBeforeFailure == 0 {
        readsBeforeFailure = -1
        throw InjectedReadError()
      }
      if readsBeforeFailure > 0 { readsBeforeFailure -= 1 }
      let end = min(position + min(size, 50), text.count)
      guard position < end else { return nil }
      let chunk = text[position..<end]
      position = end
      return chunk
    }
    _ = reader.consume(from: read)
    // 第 1 行已开消息；第 2 行的前半在半行缓存里等着
    #expect(reader.currentMessages == normalizeRecords([lines[0]], terminal: "t"))

    _ = reader.consume(from: read)
    // 回归时半行缓存没随偏移一起提交：第 2 行只剩后半，被当成坏行丢掉。
    // 偏移也必须对（假的读取器不认读取器的偏移，内容能碰巧拼对而偏移错位）：翻页游标靠它
    let fresh = TranscriptReader(filePath: file.path, terminal: "t")
    _ = fresh.readAll()
    #expect(reader.currentTranscript == fresh.currentTranscript)
  }
}

/// 按真实大会话形状合成的会话记录（内容虚构）：每轮 = 用户输入 + 助手（思考/文本 → 工具调用 →
/// 收尾，同一 message.id 分三行）+ 工具结果，中间夹 api-request / file-history-snapshot /
/// last-prompt 等与聊天无关的行——真实文件里它们占三分之二的行数和绝大部分体积。
/// 直接拼 JSON 文本而不走 HcJSON.encoded()：后者逐个字符串调 Foundation 序列化，几万次调用
/// 的中间对象同样滞留在测试线程上，既慢又把邻座测试的内存测量带偏。
enum SyntheticTranscript {

  /// 大行里的诱饵（已是 JSON 转义后的形态）：引号、括号、反斜杠、换行、中文，
  /// 以及长得像字段闭合的片段——都在字符串值内部。
  static let fillerChunk = #"a\"b}]{\\ ,\"type\":\"user\", 中文 😀\n"#

  static func filler(_ bytes: Int) -> String {
    String(repeating: fillerChunk, count: max(1, bytes / fillerChunk.utf8.count))
  }

  static func stamp(_ i: Int) -> String {
    "2026-11-20T13:00:00.\(String(format: "%03d", i % 1000))Z"
  }

  private static func record(_ fields: [String]) -> String { "{" + fields.joined(separator: ",") + "}" }
  private static func array(_ items: [String]) -> String { "[" + items.joined(separator: ",") + "]" }
  /// 字符串字段；值由调用方保证不需要转义（或已转义）。
  private static func str(_ name: String, _ value: String) -> String { "\"\(name)\":\"\(value)\"" }
  /// 值本身就是 JSON 的字段。
  private static func raw(_ name: String, _ json: String) -> String { "\"\(name)\":\(json)" }

  static func userLine(index i: Int) -> String {
    record([
      str("parentUuid", "p\(i)"), raw("isSidechain", "false"), str("cwd", "/tmp/demo"),
      str("type", "user"), str("uuid", "u\(i)"), str("timestamp", stamp(i)),
      raw("message", record([
        str("role", "user"),
        str("content", "<system-reminder>注入的提醒</system-reminder>\\n第 \(i) 句"),
      ])),
    ])
  }

  static func lines(turns: Int, fillerBytesPerTurn: Int) -> [String] {
    let half = filler(fillerBytesPerTurn / 2)
    return (0..<turns).flatMap { i -> [String] in
      let ts = str("timestamp", stamp(i))
      let mid = str("id", "m\(i)")
      return [
        record([
          str("type", "api-request"), str("uuid", "q\(i)-1"), ts,
          raw("request", record([
            str("model", "claude"), str("system", half),
            raw("messages", array([record([
              str("role", "user"),
              raw("content", array([record([str("type", "text"), str("text", "看看")])])),
            ])])),
          ])),
        ]),
        userLine(index: i),
        record([
          str("type", "assistant"), str("uuid", "a\(i)-1"), ts,
          raw("message", record([
            mid, str("role", "assistant"),
            raw("content", array([
              record([str("type", "thinking"), str("thinking", "想一想"), str("signature", "sig")]),
              record([str("type", "text"), str("text", "我来看下第 \(i) 处。")]),
            ])),
          ])),
        ]),
        record([
          str("type", "file-history-snapshot"), str("messageId", "m\(i)"),
          raw("snapshot", record([
            raw("trackedFileBackups", record([
              raw("/Users/demo/a.swift", record([str("backupFileName", "b\(i)"), str("version", "v\(i)")])),
            ])),
          ])),
        ]),
        record([
          str("type", "assistant"), str("uuid", "a\(i)-2"), ts,
          raw("message", record([
            mid, str("role", "assistant"),
            raw("content", array([record([
              str("type", "tool_use"), str("id", "toolu_\(i)"), str("name", "Bash"),
              raw("input", record([str("command", "ls -la"), str("description", "看目录")])),
            ])])),
          ])),
        ]),
        record([
          str("type", "user"), str("uuid", "r\(i)"), ts,
          raw("message", record([
            str("role", "user"),
            raw("content", array([record([
              str("tool_use_id", "toolu_\(i)"), str("type", "tool_result"),
              str("content", "total 0\\n" + half),
            ])])),
          ])),
        ]),
        record([
          str("type", "api-request"), str("uuid", "q\(i)-2"), ts,
          raw("request", record([str("model", "claude"), str("system", half), raw("messages", "[]")])),
        ]),
        record([
          str("type", "assistant"), str("uuid", "a\(i)-3"), ts,
          raw("message", record([
            mid, str("role", "assistant"),
            raw("content", array([record([str("type", "text"), str("text", "搞定第 \(i) 处。")])])),
          ])),
        ]),
        record([str("type", "last-prompt"), str("prompt", "第 \(i) 句")]),
        record([str("type", "atis-latch"), raw("latch", "true")]),
        record([str("type", "ai-title"), str("title", "第 \(i) 处")]),
      ]
    }
  }
}
