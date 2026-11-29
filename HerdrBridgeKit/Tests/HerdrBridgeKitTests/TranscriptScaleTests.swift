@testable import HerdrBridgeKit
import Foundation
import Testing

/// 2026-11-28 真机回归：手机一连上，mac bridge 吃满一个核、两分半涨到 5.4GB。
/// 根因 = 跟随器每次 poll 都把会话文件从头解析一遍（203MB / 3 万行一轮约 4 秒，追不上 2 秒一拍），
/// 叠加 JSONSerialization 的解析树是自动释放对象、追不上时循环从不让出线程 → 无人回收。
/// 跟随器本身已随 mods-live-channel 票 08（2026-11-29）删除；这里留下的是整读、倒读分页和归一化
/// 在大会话上仍然成立的保证：结果与一次性归一化相同、延迟释放对象就地排空、预览不钉着来源。
/// 数据按真实大会话的形状合成（体积大头是与聊天无关的大行）。
/// 同组串行：内存读数不该被同组的其他测试搅到。别的组仍并行，所以这里的断言只用
/// 线程局部的计数，或「释放前后之差」这种两次读数之间只隔一次释放的窗口。
@Suite(.serialized)
struct TranscriptScaleTests {

  private func writeTemporary(_ lines: [String]) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("scale-\(UUID().uuidString).jsonl")
    try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    return url
  }

  // MARK: - 行为：整读一份超过读取块大小的文件（含横跨多块的单行），结果与一次性归一化相同

  @Test func wholeReadOfAMultiChunkFileMatchesOneShotNormalization() throws {
    let lines = SyntheticTranscript.lines(turns: 8, fillerBytesPerTurn: 2_400_000)  // 单行最大 1.2MB，跨块
    let file = try writeTemporary(lines)
    defer { try? FileManager.default.removeItem(at: file) }
    let transcript = try readWholeTranscript(path: file.path, terminal: "t")

    let expected = normalizeIndexed(lines, terminal: "t")
    var lineStarts: [Int] = []
    var offset = 0
    for line in lines {
      lineStarts.append(offset)
      offset += line.utf8.count + 1
    }
    #expect(transcript.messages.count == 16)
    #expect(transcript.messages == expected.messages)
    // 每条消息首条记录的字节偏移 = 它那一行的行首（快照与翻页的切点靠它）
    #expect(transcript.offsets == expected.firstLines.map { lineStarts[$0] })
  }

  // MARK: - 内存：解析树不滞留在当前线程的延迟释放池里

  /// 一段同步代码往**当前线程**的延迟释放池里塞了几个对象。
  ///
  /// 池是每线程一份；`objc_autoreleasePoolPush` 返回的是池里的位置，调用前后各取一次，
  /// 位置之差就是期间塞进来的对象数（两次 push 各占一格，减掉）。只看当前线程，并行跑的邻座
  /// 测试影响不到它；恰好跨页的罕见情况由调用方「多次取众数」压掉。依赖 ObjC 运行时的这一
  /// 实现行为——它若变了，这里会稳定变红，不会悄悄放过。
  /// `body` 抛错时原样抛出（计数只做了一半，不作数）。
  private func autoreleasedObjects(during body: () throws -> Void) throws -> Int {
    typealias Push = @convention(c) () -> UnsafeMutableRawPointer
    typealias Pop = @convention(c) (UnsafeMutableRawPointer) -> Void
    let handle = dlopen(nil, RTLD_NOW)
    let push = unsafeBitCast(dlsym(handle, "objc_autoreleasePoolPush")!, to: Push.self)
    let pop = unsafeBitCast(dlsym(handle, "objc_autoreleasePoolPop")!, to: Pop.self)
    let before = push()
    defer { pop(before) }  // body 抛错也要把池收掉
    try body()
    let after = push()
    pop(after)
    return (after - before) / MemoryLayout<AnyObject>.stride - 1
  }

  @Test func parseLeavesNothingInTheThreadsReleaseQueue() throws {
    let data = Data(#"{"type":"assistant","message":{"id":"m1","content":[{"type":"text","text":"你好"}]}}"#.utf8)
    var counts: [Int] = []
    for _ in 0..<5 { counts.append(try autoreleasedObjects { _ = HcJSON.parse(data) }) }
    // 回归时每次都把整棵解析树留在线程的延迟释放池里（2 个对象，活到线程让出；203MB 的会话
    // 读一轮就是 180MB，读大文件的循环不让出线程）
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
    // 比一个读取块大得多：一次整读要分十几块
    let file = try writeTemporary(SyntheticTranscript.lines(turns: 3, fillerBytesPerTurn: 2_400_000))
    defer { try? FileManager.default.removeItem(at: file) }
    var counts: [Int] = []
    for _ in 0..<5 {
      counts.append(try autoreleasedObjects { try readWholeTranscript(path: file.path, terminal: "t") })
    }
    // 回归时每读一块留一个对象（read 返回的 Data 是自动释放对象）：206MB 的会话整读后挂了 212MB，
    // 是归一化结果（5MB）的 40 倍
    #expect(counts.filter { $0 == 0 }.count >= 4, "每次整读留在当前线程延迟释放池里的对象数 \(counts)")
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
        try autoreleasedObjects {
          page = readPageBackward(path: file, terminal: "t", end: cursor ?? size, limit: 20)
        })
      #expect(!page.messages.isEmpty)
      cursor = page.olderOffset
    }
    // 回归时逐行剥系统标签、每块读取都会留下延迟释放对象
    #expect(counts.filter { $0 == 0 }.count >= 4, "每次翻页留在当前线程延迟释放池里的对象数 \(counts)")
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
