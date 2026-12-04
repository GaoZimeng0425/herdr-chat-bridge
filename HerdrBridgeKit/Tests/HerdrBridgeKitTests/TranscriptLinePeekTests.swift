import Foundation
@testable import HerdrBridgeKit
import Testing

/// 解析前的行类型预筛（``mayBeProjectionRow``）：只扫字节取顶层 "type"，拿不准一律回退完整解析。
/// 钉两件事：扫描器在各种刁钻形状下读得对、拿不准时老实说拿不准；
/// 以及「被筛掉的行」确实不携带任何会话内容——筛前筛后投影出的整串一字不差。
@Suite
struct TranscriptLinePeekTests {

  private func line(_ json: HcJSON) -> String {
    String(decoding: json.encoded(), as: UTF8.self)
  }

  /// type 是 user / assistant、正文里全是诱饵的记录——预筛必须留下它们。
  private var lookalikeLines: [String] {
    let decoy = #"a"b}]{\ ,"type":"api-request", {"type":"user"} 中文 😀"#
    return [
      line([
        "type": "assistant", "uuid": "look-a",
        "message": ["id": "look-m", "role": "assistant", "content": [["type": "text", "text": .string(decoy)]]],
      ]),
      line([
        "text": .string(decoy), "type": "user", "uuid": "look-u",
        "message": ["role": "user", "content": .string(decoy)],
      ]),
      line([
        "meta": ["type": "api-request", "nested": [[["type": "user"]]]],
        "type": "assistant", "uuid": "look-b",
        "message": [
          "id": "look-m", "role": "assistant",
          "content": [["type": "text", "text": .string(decoy + "\\ \" end")]],
        ],
      ]),
    ]
  }

  // MARK: - 读得对

  @Test func readsTopLevelFieldWhereverItSits() {
    #expect(topLevelStringField("type", in: #"{"type":"user"}"#.utf8) == "user")
    #expect(
      topLevelStringField("type", in: #"{"a":1,"b":[1,2,{"x":null}],"type":"assistant","c":{}}"#.utf8)
        == "assistant")
    #expect(topLevelStringField("type", in: "  { \"a\" : \"}\" , \"type\" : \"user\" }  ".utf8) == "user")
    #expect(topLevelStringField("type", in: #"{"type":"api-request"}"#.utf8) == "api-request")
    #expect(topLevelStringField("uuid", in: #"{"type":"user","uuid":"u-1"}"#.utf8) == "u-1")
    // 别处的字符串没引号配对，但只要整行字节结构合法就读得对（完整解析会得到同一个 type）
    #expect(topLevelStringField("type", in: #"{"a":"unclosed","type":"user"}"#.utf8) == "user")
  }

  @Test func ignoresLookalikesInsideStringsAndNestedValues() {
    // 值字符串里的诱饵：引号、括号、转义、长得像字段闭合的片段
    let decoy = #"{"text":"a\"b}]{ ,\"type\":\"assistant\", \\ \"","type":"user"}"#
    #expect(topLevelStringField("type", in: decoy.utf8) == "user")
    #expect(
      topLevelStringField("type", in: #"{"message":{"type":"tool_use"},"type":"assistant"}"#.utf8)
        == "assistant")
    #expect(
      topLevelStringField("type", in: #"{"a":[{"type":"user"}],"type":"file-history-snapshot"}"#.utf8)
        == "file-history-snapshot")
    #expect(topLevelStringField("type", in: #"{"a":"😀 中文","type":"user"}"#.utf8) == "user")
    // 键名只是前缀 / 后缀相似
    #expect(topLevelStringField("type", in: #"{"types":"x","mytype":"y","type":"user"}"#.utf8) == "user")
    for record in lookalikeLines {
      #expect(mayBeProjectionRow(record.utf8), "正文带诱饵的记录被误筛：\(record.prefix(60))")
    }
  }

  // MARK: - 拿不准就说拿不准

  @Test func returnsNilWheneverUnsure() {
    let unsure = [
      "", " ", "null", "true", "[1,2]", "\"user\"",  // 顶层不是对象
      #"{"type":"user""#,  // 半行
      "{}", #"{"other":1}"#,  // 没有该键
      #"{"type":123}"#, #"{"type":null}"#, #"{"type":["user"]}"#,  // 值不是字符串
      #"{"type":"user","type":"assistant"}"#,  // 该键出现两次
      #"{"\u0074ype":"user","x":1}"#,  // 键名带转义
      #"{"type":"us\u0065r"}"#,  // 值带转义
      #"{"a":{"b":1}"#, #"{"a":[1,2"#, #"{"a":"x\"#,  // 容器 / 字符串 / 转义没闭合
      #"{"a":}"#, #"{"a":1 "type":"user"}"#,  // 坏结构
      #"{"type""#,  // 键没闭合
    ]
    for text in unsure {
      #expect(topLevelStringField("type", in: text.utf8) == nil, "应拿不准：\(text)")
    }
  }

  @Test func unsureLinesAreTreatedAsPossiblyRelevant() {
    for text in [#"{"a":1}"#, #"{"\u0074ype":"user"}"#, #"{"type":"us\u0065r"}"#, "{", ""] {
      #expect(mayBeProjectionRow(text.utf8), "拿不准应按可能相关：\(text)")
    }
    #expect(!mayBeProjectionRow(#"{"type":"api-request"}"#.utf8))
    #expect(mayBeProjectionRow(#"{"type":"user"}"#.utf8))
    #expect(mayBeProjectionRow(#"{"type":"assistant"}"#.utf8))
    // 只要有一个 type 是相关的就不筛掉，不管它排在第几个：排第一的读到即走，
    // 排后面的（与前面的构成重复键）算拿不准——两种都交给完整解析
    #expect(mayBeProjectionRow(#"{"type":"user","type":"api-request"}"#.utf8))
    #expect(mayBeProjectionRow(#"{"type":"api-request","type":"assistant"}"#.utf8))
  }

  // MARK: - 契约：预筛说无关的行，完整解析后真的不出条目
  //
  // 基准必须不经预筛——读文件的入口（`readProjectionRead`）内部走预筛，拿它当基准是同义反复（预筛改坏也照样绿）。
  // 所以这里把每行完整解析，经 Claude 词典翻成中立行再喂投影（词典与投影都不预筛）。

  @Test func filteredOutLinesAreNeverProjectionRows() {
    let lines = SyntheticTranscript.lines(turns: 40, fillerBytesPerTurn: 4_000) + lookalikeLines
    let dropped = lines.filter { !mayBeProjectionRow($0.utf8) }
    #expect(dropped.count > 100)  // 确实筛掉了东西
    for record in dropped {
      guard let parsed = HcJSON.parse(Data(record.utf8))?.object else {
        Issue.record("被筛掉的行完整解析失败（合成数据都是合法 JSON）：\(record.prefix(60))")
        continue
      }
      var projection = TranscriptProjection()
      if let neutral = ClaudeRowDictionary.row(parsed) { projection.apply(neutral) }
      #expect(projection.entries.isEmpty, "被筛掉的行出了条目：\(record.prefix(60))")
    }
  }

  @Test func filteringKeepsTheProjectionIdentical() {
    let lines = SyntheticTranscript.lines(turns: 80, fillerBytesPerTurn: 8_000) + lookalikeLines
    let kept = lines.filter { mayBeProjectionRow($0.utf8) }
    #expect(kept.count > 100 && kept.count < lines.count)
    // 基准：每行都完整解析后喂投影，不看 type；对照：只喂预筛留下的行
    let reference = TranscriptProjection.project(ClaudeRowDictionary().rows(from: lines.compactMap { HcJSON.parse(Data($0.utf8))?.object }))
    let actual = TranscriptProjection.project(ClaudeRowDictionary().rows(from: kept.compactMap { HcJSON.parse(Data($0.utf8))?.object }))
    #expect(reference.count > 100)  // 合成会话确实投影出了东西，比对不是空对空
    #expect(actual == reference)
  }
}
