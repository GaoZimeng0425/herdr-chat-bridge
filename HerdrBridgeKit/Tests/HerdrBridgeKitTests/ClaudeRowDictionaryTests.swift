import Foundation
@testable import HerdrBridgeKit
import Testing

/// Claude 词典的历史侧（agent-adapters 03）：会话文件的一行 → 中立行。这里只钉「这条记录算什么」——分类、原文、
/// 图片引用、工具摘要、任务变更；成组、回填、编号这些画法规矩归投影（`TranscriptProjection` 的测试）。
@Suite
struct ClaudeRowDictionaryTests {

  private let ts: HcJSON = "2026-12-02T09:00:00Z"

  // MARK: - 造行的小工具

  private func obj(_ fields: [String: HcJSON]) -> HcJSON { .object(fields) }

  private func text(_ s: String) -> HcJSON { ["type": "text", "text": .string(s)] }

  private func thinking(_ s: String) -> HcJSON { ["type": "thinking", "thinking": .string(s)] }

  private func image(_ mediaType: String, _ data: String) -> HcJSON {
    obj(["type": "image", "source": obj(["type": "base64", "media_type": .string(mediaType), "data": .string(data)])])
  }

  private func toolUse(_ id: String, _ name: String, input: [String: HcJSON] = [:]) -> HcJSON {
    obj(["type": "tool_use", "id": .string(id), "name": .string(name), "input": obj(input)])
  }

  private func user(_ uuid: String, content: HcJSON, extra: [String: HcJSON] = [:]) -> [String: HcJSON] {
    ["type": "user", "uuid": .string(uuid), "timestamp": ts, "message": ["role": "user", "content": content]]
      .merging(extra) { $1 }
  }

  private func assistant(_ uuid: String, blocks: [HcJSON], model: String = "claude-opus-5-5") -> [String: HcJSON] {
    [
      "type": "assistant", "uuid": .string(uuid), "timestamp": ts,
      "message": obj(["role": "assistant", "model": .string(model), "content": .array(blocks)]),
    ]
  }

  private func result(_ toolUseId: String?, content: HcJSON, isError: Bool? = nil) -> HcJSON {
    var fields: [String: HcJSON] = ["type": "tool_result", "content": content]
    if let toolUseId { fields["tool_use_id"] = .string(toolUseId) }
    if let isError { fields["is_error"] = .bool(isError) }
    return obj(fields)
  }

  private func queuedAttachment(_ uuid: String, prompt: String, attachment extra: [String: HcJSON] = [:]) -> [String: HcJSON] {
    var attachment: [String: HcJSON] = [
      "type": "queued_command", "commandMode": "prompt", "origin": obj(["kind": "human"]), "prompt": .string(prompt),
    ]
    extra.forEach { attachment[$0.key] = $0.value }
    return ["type": "attachment", "uuid": .string(uuid), "timestamp": ts, "attachment": obj(attachment)]
  }

  private func spoken(_ id: String, _ text: String, spokenId: String? = nil, images: [ImageRefValue] = []) -> NeutralRow {
    NeutralRow(id: id, ts: "2026-12-02T09:00:00Z", kind: .user(text: text, images: images, spokenId: spokenId ?? id))
  }

  private func notice(_ id: String, _ value: ProjectedNoticeValue) -> NeutralRow {
    NeutralRow(id: id, ts: "2026-12-02T09:00:00Z", kind: .notice(value))
  }

  private static let reply = ReplyConfig(model: "opus-5-5", modelName: "Opus 5.5")

  private func assistantRow(
    _ id: String, _ parts: [NeutralPart], landed: [String] = [], reply: ReplyConfig? = reply
  ) -> NeutralRow {
    NeutralRow(id: id, ts: "2026-12-02T09:00:00Z", kind: .assistant(parts: parts, landedTools: landed, reply: reply))
  }

  // MARK: - 你说的话

  @Test func spokenUserRowBecomesYourSentence() {
    #expect(ClaudeRowDictionary.row(user("u1", content: "改成圆角")) == spoken("u1", "改成圆角"))
  }

  /// 粘贴了图片的那句：正文取其中的文字块，图片只给引用（行号、块号、格式、大小）。
  @Test func userRowWithPastedImagesKeepsTheTextAndReferencesTheImages() {
    let row = user("u2", content: .array([text("看这张"), image("image/png", "AAAA")]))
    let ref = ImageRefValue(rowId: "u2", block: 1, inner: nil, mediaType: "image/png", bytes: 3)
    #expect(ClaudeRowDictionary.row(row) == spoken("u2", "看这张", images: [ref]))
  }

  /// 斜杠命令那一行显示成「/命令名 参数」（06，用户拍板 2026-12-03）。
  @Test func slashCommandRowBecomesTheCommandWithItsArguments() {
    let row = user(
      "u3", content: "<command-name>/review</command-name>\n            <command-message>review</command-message>\n            <command-args>pr 123</command-args>")
    #expect(ClaudeRowDictionary.row(row) == spoken("u3", "/review pr 123"))
  }

  /// 插进这一轮的排队附件 = 你说的一句话：编号取附件行自己的，「同一句只出一次」按它的来源行认。
  @Test func queuedAttachmentBecomesYourSentenceKeyedByItsSourceRow() {
    let row = queuedAttachment("a1", prompt: "稍等我一下", attachment: ["source_uuid": "u9"])
    #expect(ClaudeRowDictionary.row(row) == spoken("a1", "稍等我一下", spokenId: "u9"))
  }

  // MARK: - 不该显示的（词典丢弃）

  @Test func recordsThatAreNotShownAreDropped() {
    let dropped: [[String: HcJSON]] = [
      // 压缩摘要（给模型看的总结）不是你说的话
      user("c1", content: "此前讨论了…", extra: ["isCompactSummary": true]),
      // 系统注入：命令的 caveat 说明
      user("c2", content: "<local-command-caveat>caveat</local-command-caveat>", extra: ["isMeta": true]),
      // 后台任务通知（宿主以 user 身份写的）
      user("c3", content: "<task-notification>done</task-notification>"),
      // 子代理的行
      user("c4", content: "子代理说的话", extra: ["isSidechain": true]),
      // 没有 uuid 认不出是哪一行
      ["type": "user", "message": ["role": "user", "content": "没有编号"]],
      // 别的类型的记录
      ["type": "summary", "uuid": "c6", "summary": "..."],
      // 不是压缩边界的系统行
      ["type": "system", "subtype": "turn_duration", "uuid": "c11"],
      // 不是排队附件的附件、不是 prompt 模式的、来源不是人的、isMeta 的
      queuedAttachment("c7", prompt: "x", attachment: ["type": "hook"]),
      queuedAttachment("c8", prompt: "ls", attachment: ["commandMode": "bash"]),
      queuedAttachment("c9", prompt: "x", attachment: ["origin": obj(["kind": "agent"])]),
      queuedAttachment("c10", prompt: "x", attachment: ["isMeta": true]),
    ]
    for row in dropped {
      #expect(
        ClaudeRowDictionary.row(row) == nil,
        "不该显示的记录出了中立行：\(row["uuid"]?.string ?? row["type"]?.string ?? "")")
    }
  }

  // MARK: - 提示行

  /// 打断标记是宿主以 user 身份写的一行（不是 isMeta）；API 出错是合成的助手行；压缩边界是系统行。
  @Test func interruptMarkerCompactionBoundaryAndApiErrorBecomeNotices() {
    let interrupted = user("n1", content: "[Request interrupted by user for tool use]")
    #expect(ClaudeRowDictionary.row(interrupted) == notice("n1", .interrupted))

    let boundary: [String: HcJSON] = ["type": "system", "subtype": "compact_boundary", "uuid": "n2", "timestamp": ts]
    #expect(ClaudeRowDictionary.row(boundary) == notice("n2", .compacted))

    // API 出错：宿主合成的助手行（model 是 <synthetic>）、只有文字
    let apiError = assistant("n3", blocks: [text("API Error: 529")], model: "<synthetic>")
    #expect(ClaudeRowDictionary.row(apiError) == notice("n3", .apiError("API Error: 529")))

    // 合成的「No response requested.」不是出错：照常是 AI 正文
    #expect(
      ClaudeRowDictionary.row(assistant("n4", blocks: [text("No response requested.")], model: "<synthetic>"))
        == assistantRow("n4", [.text("No response requested.")], reply: nil))
  }

  // MARK: - AI 内容块

  /// 正文与思考（空的丢弃）、出卡的工具调用（摘要与任务变更算好）；REPL / Poll 外壳不出卡，但它的调用号照样报给投影。
  @Test func assistantRowBecomesPartsPlusEveryToolCallItContains() {
    let row = assistant("a1", blocks: [
      text(""),
      thinking("想一下"),
      text("好"),
      toolUse("t1", "Bash", input: ["command": "ls -la", "description": "列目录"]),
      toolUse("t2", "REPL", input: ["code": "x"]),
      toolUse("t3", "TaskCreate", input: ["subject": "换圆角", "description": "把 #fff 换成 token"]),
      toolUse("t4", "Read", input: ["file_path": "/Users/x/work/a.kt"]),
      obj(["type": "server_tool_use", "id": "t5"]),
    ])
    #expect(
      ClaudeRowDictionary.row(row)
        == assistantRow("a1", [
          .thinking("想一下"),
          .text("好"),
          .tool(id: "t1", name: "Bash", summary: "列目录", task: nil),
          .tool(
            id: "t3", name: "TaskCreate", summary: "TaskCreate",
            task: .created(id: nil, title: "换圆角", description: "把 #fff 换成 token")),
          .tool(id: "t4", name: "Read", summary: "a.kt", task: nil),
        ], landed: ["t1", "t2", "t3", "t4"]))
  }

  // MARK: - 工具结果

  @Test func toolResultsCarryOkPreviewAndTheCreatedTaskNumber() {
    let row = user("r1", content: .array([
      result("t1", content: "Task #4 created successfully: 换圆角"),
      result("t2", content: .array([text("出错了")]), isError: true),
      // 多块正文用换行拼；超过 500 字只留预览
      result("t3", content: .array([text(String(repeating: "长", count: 600)), text("结尾")])),
      // 没有调用号的结果挂不上任何卡：丢弃
      result(nil, content: "孤儿结果"),
    ]))
    let results: [NeutralToolResult] = [
      NeutralToolResult(toolUseId: "t1", ok: true, preview: "Task #4 created successfully: 换圆角", createdTaskId: 4),
      NeutralToolResult(toolUseId: "t2", ok: false, preview: "出错了", createdTaskId: nil),
      NeutralToolResult(toolUseId: "t3", ok: true, preview: String(repeating: "长", count: 500) + "…", createdTaskId: nil),
    ]
    #expect(ClaudeRowDictionary.row(row)?.kind == .toolResults(results: results, images: []))
  }

  /// 工具看的图（tool_result 的 content 里一层）在结果行里给引用。
  @Test func imagesSeenByToolsAreReferencedInTheResultRow() {
    let row = user("r2", content: .array([
      obj([
        "type": "tool_result", "tool_use_id": "t1",
        "content": .array([image("image/jpeg", "AAAA")]),
      ]),
    ]))
    let ref = ImageRefValue(rowId: "r2", block: 0, inner: 0, mediaType: "image/jpeg", bytes: 3)
    let results = [NeutralToolResult(toolUseId: "t1", ok: true, preview: "", createdTaskId: nil)]
    #expect(ClaudeRowDictionary.row(row)?.kind == .toolResults(results: results, images: [ref]))
  }

  // MARK: - 词典接口

  /// 一段记录按先后翻；不该显示的丢弃，不占位置。
  @Test func rowsKeepsFileOrderAndDropsWhatIsNotShown() {
    let rows: [[String: HcJSON]] = [
      user("u1", content: "你好"),
      ["type": "summary", "uuid": "x"],
      assistant("a1", blocks: [text("有什么可以帮你？")]),
    ]
    let neutral: [NeutralRow] = ClaudeRowDictionary().rows(from: rows)
    #expect(
      neutral
        == [
          spoken("u1", "你好"),
          assistantRow("a1", [.text("有什么可以帮你？")]),
        ])
  }
}
