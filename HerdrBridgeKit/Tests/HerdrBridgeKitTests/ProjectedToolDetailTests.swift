import Foundation
import GRPCCore
@testable import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// tool-detail 主缝：工具调用详情。会话文件夹具 + 假的 Mods 上报 + 进程内 bridge + 真实 gRPC 客户端：整串里的工具卡只有摘要与预览，
/// 客户端拿卡上的调用号调 ToolDetailProjected，取回这次调用「怎么画」的分段；拿不到时有明确的失败。
@Suite
struct ProjectedToolDetailTests {

  let mods = ModsLiveChannelTests()

  /// 一段在网线上的样子。
  struct Shown: Equatable, Sendable {
    var kind: Bridge_V1_ProjectedToolSectionKind
    var title: String
    var text: String
    var omitted: Int
  }

  /// 一次调用在夹具里的详情：工具名、卡片摘要、结果状态（nil = 还没有结果）、分段。
  struct Case: Sendable, CustomTestStringConvertible {
    var id: String
    var name: String
    var summary: String
    var ok: Bool?
    var sections: [Shown]

    var testDescription: String { "\(name) \(id)" }
  }

  static func text(_ title: String, _ text: String) -> Shown {
    Shown(kind: .text, title: title, text: text, omitted: 0)
  }

  static func failure(_ text: String) -> Shown {
    Shown(kind: .failure, title: "失败", text: text, omitted: 0)
  }

  static func diff(_ text: String) -> Shown {
    Shown(kind: .diff, title: "改动", text: text, omitted: 0)
  }

  static func note(_ text: String) -> Shown {
    Shown(kind: .note, title: "说明", text: text, omitted: 0)
  }

  static func shown(_ reply: Bridge_V1_ProjectedToolDetailReply) -> [Shown] {
    reply.sections.map { Shown(kind: $0.kind, title: $0.title, text: $0.text, omitted: Int($0.omitted)) }
  }

  func fetch(_ world: ModsLiveChannelTests.World, _ id: String, terminal: String = "t1") async throws
    -> Bridge_V1_ProjectedToolDetailReply
  {
    try await world.chat.toolDetailProjected(.with { $0.terminal = terminal; $0.toolUseID = id }, options: CallOptions.defaults)
  }

  /// 这一步应当回 FAILED_PRECONDITION（message 前缀 tool_unavailable）。
  func expectUnavailable(_ body: () async throws -> Void) async {
    do {
      try await body()
      Issue.record("应当回 tool_unavailable")
    } catch let error as RPCError {
      #expect(error.code == .failedPrecondition)
      #expect(error.message.hasPrefix("tool_unavailable"))
    } catch {
      Issue.record("意外的错误 \(error)")
    }
  }

  /// 夹具形状的一行（tool-detail 夹具的公共字段 + 这一行自己的字段）。
  private func toolRow(_ uuid: String, _ fields: [String: HcJSON]) -> String {
    let base: [String: HcJSON] = [
      "isSidechain": false, "promptId": "prompt-fx", "type": "user", "userType": "external", "entrypoint": "cli",
      "cwd": "/Users/demo/app", "sessionId": "fx-tools-0000-0000-0000-000000000001", "version": "2.1.333",
      "gitBranch": "main", "timestamp": "2026-12-03T11:00:39.000Z",
    ]
    return String(decoding: HcJSON.object(base.merging(fields) { _, new in new }).encoded(), as: UTF8.self)
  }

  // MARK: - 测试

  /// 成功的 Bash：先它干了什么（命令），后结果（输出）。
  @Test func bashDetailShowsCommandThenOutput() async throws {
    try await mods.withWorld(lines: ProjectionFixture.tools) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      let reply = try await fetch(world, "repl_fx_bash_1")
      #expect(reply.name == "Bash")
      #expect(reply.summary == "跑一遍单测")
      #expect(reply.ok == true)
      #expect(Self.shown(reply) == [
        Self.text("命令", "npm test"),
        Self.text("输出", "593 hooks/register.js\n6 .claude-plugin/plugin.json\nΣ 599"),
      ])
      stream.close()
    }
  }

  /// 失败的调用：一段「失败」，正文是工具结果的全文。
  @Test func failedCallShowsTheWholeFailureText() async throws {
    try await mods.withWorld(lines: ProjectionFixture.tools) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      let reply = try await fetch(world, "repl_fx_bash_2")
      #expect(reply.ok == false)
      #expect(Self.shown(reply) == [
        Self.text("命令", "ls nope"),
        Self.failure("Exit code 1\nls: nope: No such file or directory"),
      ])
      stream.close()
    }
  }

  /// 结果还没到的调用：只有「它干了什么」，状态是「还没有结果」。
  @Test func callWithoutResultYetOnlySaysWhatItDid() async throws {
    try await mods.withWorld(lines: ProjectionFixture.tools) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      let reply = try await fetch(world, "repl_fx_pending_1")
      #expect(reply.hasOk == false)
      #expect(Self.shown(reply) == [Self.text("命令", "sleep 30")])
      stream.close()
    }
  }

  static let shapes: [Case] = [
    Case(id: "repl_fx_bash_3", name: "Bash", summary: "看长文件", ok: true, sections: [
      Self.text("命令", "cat big.md"),
      Self.text("输出", "# 提案\n\n## 为什么要做\n\n手机上看会话时工具卡只有一行。\n\n## 要做什么\n\n- 加一个详情页"),
      Self.note(
        "输出太大，完整内容（34,162 字节）存在 Mac 上：/Users/demo/.claude/projects/-Users-demo-app/2e21bcda-c0de-4000-8000-000000000001/tool-results/boz5be5ix.txt"
      ),
    ]),
    Case(id: "repl_fx_bash_4", name: "Bash", summary: "编译（只看警告）", ok: true, sections: [
      Self.text("命令", "make build 2>&1 1>/dev/null"),
      Self.text("错误输出", "warning: unused variable 'x'\nwarning: unreachable code"),
    ]),
    Case(id: "repl_fx_read_1", name: "Read", summary: "Main.kt", ok: true, sections: [
      Self.text("文件", "/Users/demo/app/src/Main.kt"),
      Self.text("内容", "fun main() {\n    println(\"hi\")\n}\n"),
    ]),
    Case(id: "repl_fx_read_2", name: "Read", summary: "shot.png", ok: true, sections: [
      Self.text("文件", "/tmp/shot.png"),
      Self.note("文件类型 image/png，828×1792，219,995 字节（图片在对话里）"),
    ]),
    Case(id: "repl_fx_edit_1", name: "Edit", summary: "Main.kt", ok: true, sections: [
      Self.text("文件", "/Users/demo/app/src/Main.kt"),
      Self.diff("@@ -1,3 +1,4 @@\n fun main() {\n-    println(\"hi\")\n+    println(\"hello\")\n+    println(\"world\")\n }"),
    ]),
    Case(id: "repl_fx_write_1", name: "Write", summary: "notes.md", ok: true, sections: [
      Self.text("文件", "/Users/demo/app/notes.md"),
      Self.text("内容", "# 备注\n\n第一条。\n"),
    ]),
    Case(id: "repl_fx_write_2", name: "Write", summary: "notes.md", ok: true, sections: [
      Self.text("文件", "/Users/demo/app/notes.md"),
      Self.diff("@@ -3,1 +3,2 @@\n 第一条。\n+第二条。"),
    ]),
    Case(id: "repl_fx_mcp_1", name: "mcp__demo__get_issue", summary: "mcp__demo__get_issue", ok: true, sections: [
      Self.text("参数", "issue_key: DEV-1"),
      Self.text("结果", "count: 1\ndata:\n  fields:\n    labels: [\"mobile\",\"p1\"]\n    summary: 修一个 bug\n  id: 101\n  key: DEV-1\nok: true\nsource: jira"),
    ]),
    Case(id: "repl_fx_web_1", name: "WebSearch", summary: "WebSearch", ok: true, sections: [
      Self.text("参数", "query: compose lazy list initial position"),
      Self.text(
        "结果",
        "Found 3 result(s) matching \"compose lazy list\".\n\n### developer.android.com\n**LazyListState**\nRemember the list state."
      ),
    ]),
    // 卡片摘要是路径的末段（同工具卡：带 path 的工具取文件名）
    Case(id: "repl_fx_grep_1", name: "Grep", summary: "src", ok: true, sections: [
      Self.text("参数", "path: src\npattern: RoundedCorner"),
      Self.text("结果", "src/A.kt:12: RoundedCorner(8.dp)\nsrc/B.kt:40: RoundedCorner(12.dp)"),
    ]),
    // 非 Code Mode：结果在 tool_result 的 content 里，toolUseResult 同样在
    Case(id: "toolu_fx_plain_1", name: "Bash", summary: "打招呼", ok: true, sections: [
      Self.text("命令", "echo hi"),
      Self.text("输出", "hi\n"),
    ]),
    // 没有 toolUseResult、content 非空：结果 = content 全文
    Case(id: "repl_fx_skill_1", name: "Skill", summary: "Skill", ok: true, sections: [
      Self.text("参数", "command: ub-mode"),
      Self.text("结果", "Launching skill: ub-mode"),
    ]),
  ]

  /// 每种形状的调用按规格分段：命令类的输出 / 错误输出 / 另存说明，Read 的内容与图片说明，Edit / Write 的改动与内容，
  /// 其余工具的参数与结果（对象逐字段、字符串照给、文字块数组拼文字），非 Code Mode 的调用，没有 toolUseResult 的调用。
  @Test(arguments: shapes) func detailByToolShape(_ c: Case) async throws {
    try await mods.withWorld(lines: ProjectionFixture.tools) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      let reply = try await fetch(world, c.id)
      #expect(reply.name == c.name)
      #expect(reply.summary == c.summary)
      #expect(reply.ok == c.ok)
      #expect(Self.shown(reply) == c.sections)
      stream.close()
    }
  }

  /// Read 的图片：详情里不出 base64（图在对话里看）。
  @Test func imageReadNeverCarriesBase64() async throws {
    try await mods.withWorld(lines: ProjectionFixture.tools) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      let wire = String(decoding: try await fetch(world, "repl_fx_read_2").serializedBytes() as Data, as: UTF8.self)
      #expect(!wire.contains("QUJDQUJD"))
      stream.close()
    }
  }

  /// 一段超过 6 万字：留头 4.5 万 + 尾 1.5 万，中间一行说明省了多少字，省略字数单独带出。
  @Test func oversizedSectionKeepsHeadAndTail() async throws {
    let big = String(repeating: "ab", count: 35_000)
    let lines = ProjectionFixture.tools + [
      toolRow("t038-0000-4000-8000-000000000000", [
        "parentUuid": "t037-0000-4000-8000-000000000000", "uuid": "t038-0000-4000-8000-000000000000", "type": "assistant",
        "message": [
          "id": "synthetic-msg-38", "model": "<synthetic>", "role": "assistant", "stop_reason": "stop_sequence", "type": "message",
          "content": [["type": "tool_use", "id": "repl_fx_big_1", "name": "Bash", "input": ["command": "cat huge.log", "description": "看大日志"]]],
        ],
      ]),
      toolRow("t039-0000-4000-8000-000000000000", [
        "parentUuid": "t038-0000-4000-8000-000000000000", "uuid": "t039-0000-4000-8000-000000000000",
        "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": "repl_fx_big_1", "content": "", "is_error": false]]],
        "toolUseResult": ["stdout": .string(big), "stderr": "", "interrupted": false, "isImage": false, "noOutputExpected": false],
      ]),
    ]
    try await mods.withWorld(lines: lines) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      let sections = Self.shown(try await fetch(world, "repl_fx_big_1"))
      #expect(sections.map(\.title) == ["命令", "输出"])
      let output = try #require(sections.count == 2 ? sections[1] : nil)
      #expect(output.omitted == 10_000)
      #expect(output.text.hasPrefix(String(big.prefix(45_000))))
      #expect(output.text.hasSuffix(String(big.suffix(15_000))))
      #expect(output.text.contains("\n…（中间省略 10,000 字）…\n"))
      stream.close()
    }
  }

  /// 形状不全时安静降级，不拿占位符凑：Read 的 PDF 只说明类型与大小（不说「图片在对话里」）；另存了文件但没给大小的说明不带字数；
  /// 改动块缺行号就不出 `@@` 行头；规格没点的工具（NotebookEdit）入参逐字段出、不只出文件名。
  @Test func oddShapesDegradeQuietly() async throws {
    func call(_ n: Int, _ name: String, _ id: String, _ input: [String: HcJSON]) -> String {
      toolRow("t0\(n)-0000-4000-8000-000000000000", [
        "parentUuid": .string("t0\(n - 1)-0000-4000-8000-000000000000"), "uuid": .string("t0\(n)-0000-4000-8000-000000000000"),
        "type": "assistant",
        "message": [
          "id": .string("synthetic-msg-\(n)"), "model": "<synthetic>", "role": "assistant", "stop_reason": "stop_sequence", "type": "message",
          "content": [["type": "tool_use", "id": .string(id), "name": .string(name), "input": .object(input)]],
        ],
      ])
    }
    func result(_ n: Int, _ id: String, _ toolUseResult: HcJSON) -> String {
      toolRow("t0\(n)-0000-4000-8000-000000000000", [
        "parentUuid": .string("t0\(n - 1)-0000-4000-8000-000000000000"), "uuid": .string("t0\(n)-0000-4000-8000-000000000000"),
        "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": .string(id), "content": "", "is_error": false]]],
        "toolUseResult": toolUseResult,
      ])
    }
    let lines = ProjectionFixture.tools + [
      call(40, "Read", "repl_fx_pdf_1", ["file_path": "/tmp/doc.pdf"]),
      result(41, "repl_fx_pdf_1", ["type": "pdf", "file": ["filePath": "/tmp/doc.pdf", "fileSize": 12_345, "pageCount": 3]]),
      call(42, "Bash", "repl_fx_nosize_1", ["command": "cat huge.log", "description": "看大日志"]),
      result(43, "repl_fx_nosize_1", [
        "stdout": "开头", "stderr": "", "interrupted": false, "isImage": false, "noOutputExpected": false,
        "persistedOutputPath": "/tmp/huge.txt",
      ]),
      call(44, "Edit", "repl_fx_nolines_1", ["file_path": "/tmp/a.kt", "old_string": "a", "new_string": "b"]),
      result(45, "repl_fx_nolines_1", ["filePath": "/tmp/a.kt", "structuredPatch": [["lines": ["-a", "+b"]]]]),
      call(46, "NotebookEdit", "repl_fx_nb_1", ["notebook_path": "/tmp/nb.ipynb", "new_source": "print(1)"]),
    ]
    try await mods.withWorld(lines: lines) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      #expect(Self.shown(try await fetch(world, "repl_fx_pdf_1")) == [
        Self.text("文件", "/tmp/doc.pdf"),
        Self.note("文件类型 pdf，12,345 字节"),
      ])
      #expect(Self.shown(try await fetch(world, "repl_fx_nosize_1")).last == Self.note("输出太大，完整内容存在 Mac 上：/tmp/huge.txt"))
      #expect(Self.shown(try await fetch(world, "repl_fx_nolines_1")).last == Self.diff("-a\n+b"))
      let notebook = try await fetch(world, "repl_fx_nb_1")
      #expect(notebook.hasOk == false)
      #expect(Self.shown(notebook) == [Self.text("参数", "new_source: print(1)\nnotebook_path: /tmp/nb.ipynb")])
      stream.close()
    }
  }

  /// 打开之后实时到的调用：Mods 的行里没有真结果（合成结果的 content 为空），详情从会话文件里那两行取——打开时读到的末尾往后找。
  /// 会话文件还没写到 → tool_unavailable（手机显示失败、可重试）；写进去之后取到的与重开会话（读文件那一路）取到的相同。
  @Test func liveCallIsFetchedFromTheFileOnceWritten() async throws {
    let all = ProjectionFixture.tools
    try await mods.withWorld(lines: Array(all.dropLast(2))) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      let call = try #require(HcJSON.parse(Data(all[all.count - 2].utf8))?.object)
      let result = try #require(HcJSON.parse(Data(all[all.count - 1].utf8))?.object)
      await world.ingest([
        ProjectedLiveTests.row(
          world, door: "response", uuid: "t036-0000-4000-8000-000000000000",
          message: ["type": "assistant", "role": "assistant", "content": .array(try #require(call["message"]?["content"]?.array))],
          origin: ["model": "<synthetic>"]),
        ProjectedLiveTests.userRow(
          world, door: "tool-result", "t037-0000-4000-8000-000000000000", try #require(result["message"]?["content"]?.array)),
      ])
      await expectUnavailable { _ = try await fetch(world, "repl_fx_live_1") }

      // Claude 把这两行写进会话文件
      let handle = try FileHandle(forWritingTo: world.jsonl)
      try handle.seekToEnd()
      try handle.write(contentsOf: Data((all.suffix(2).joined(separator: "\n") + "\n").utf8))
      try handle.close()
      let live = try await fetch(world, "repl_fx_live_1")
      #expect(live.ok == true)
      #expect(Self.shown(live) == [
        Self.text("命令", "git status --short"),
        Self.text("输出", " M notes.md\n?? build/"),
      ])

      stream.close()
      let reopened = ProjectedLiveTests.open(world)
      _ = await reopened.events(1)
      let again = try await fetch(world, "repl_fx_live_1")
      #expect(Self.shown(again) == Self.shown(live))
      reopened.close()
    }
  }

  /// 调用那一行已在会话文件里、结果那一行还没写进去（Mods 先报了结果）：不拿「没有结果」糊弄，回 tool_unavailable；写进去后再取。
  @Test func resultRowNotYetWrittenIsUnavailableNotEmpty() async throws {
    let all = ProjectionFixture.tools
    try await mods.withWorld(lines: Array(all.dropLast(1))) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      let result = try #require(HcJSON.parse(Data(all[all.count - 1].utf8))?.object)
      await world.ingest([
        ProjectedLiveTests.userRow(
          world, door: "tool-result", "t037-0000-4000-8000-000000000000", try #require(result["message"]?["content"]?.array)),
      ])
      await expectUnavailable { _ = try await fetch(world, "repl_fx_live_1") }

      let handle = try FileHandle(forWritingTo: world.jsonl)
      try handle.seekToEnd()
      try handle.write(contentsOf: Data((all.last! + "\n").utf8))
      try handle.close()
      #expect(Self.shown(try await fetch(world, "repl_fx_live_1")).map(\.title) == ["命令", "输出"])
      stream.close()
    }
  }

  /// 调用号不在这条会话里、外壳工具（不出卡）：tool_unavailable。
  @Test func unknownCallOrShellToolIsUnavailable() async throws {
    try await mods.withWorld(lines: ProjectionFixture.tools) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      await expectUnavailable { _ = try await fetch(world, "no-such-call") }
      await expectUnavailable { _ = try await fetch(world, "toolu_fx_repl_1") }
      stream.close()
    }
  }

  /// 流关了（手机退出了会话页）再拿旧的调用号来取：tool_unavailable。
  @Test func closedStreamIsUnavailable() async throws {
    try await mods.withWorld(lines: ProjectionFixture.tools) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      _ = try await fetch(world, "repl_fx_bash_1")
      stream.close()
      #expect(await awaitUntil { (try? await self.fetch(world, "repl_fx_bash_1")) == nil })
      await expectUnavailable { _ = try await fetch(world, "repl_fx_bash_1") }
    }
  }

  /// 会话换号（/clear、/resume）后拿旧的调用号来取：tool_unavailable（重开会话拿新的整串）。
  @Test func switchedSessionIsUnavailable() async throws {
    try await mods.withWorld(lines: ProjectionFixture.tools) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      _ = try await fetch(world, "repl_fx_bash_1")
      let newSid = "sess-new-\(UUID().uuidString.prefix(6))"
      try world.makePidFile(pid: world.base.pid, sid: newSid)
      await world.ingest([world.hello(sid: newSid)])
      #expect(await awaitUntil { stream.ended.value != nil })
      await expectUnavailable { _ = try await fetch(world, "repl_fx_bash_1") }
      stream.close()
    }
  }

  /// 会话文件读不了（被删了）：UNAVAILABLE（read_transcript_failed），不是「拿不到」。
  @Test func unreadableFileIsAReadFailure() async throws {
    try await mods.withWorld(lines: ProjectionFixture.tools) { world in
      let stream = ProjectedLiveTests.open(world)
      _ = await stream.events(1)
      try FileManager.default.removeItem(at: world.jsonl)
      do {
        _ = try await fetch(world, "repl_fx_bash_1")
        Issue.record("应当回 read_transcript_failed")
      } catch let error as RPCError {
        #expect(error.code == .unavailable)
        #expect(error.message.hasPrefix("read_transcript_failed"))
      }
      stream.close()
    }
  }

  /// 未知终端 → NOT_FOUND；非 agent → FAILED_PRECONDITION（not_an_agent）。
  @Test func unknownTerminalAndNonAgentAreRejected() async throws {
    try await mods.withWorld(
      lines: ProjectionFixture.tools,
      extraTerminals: [.object(["address": "t9", "state": "live", "status": nil, "status_ms": nil, "turn": 0, "title": ""])]
    ) { world in
      do {
        _ = try await fetch(world, "repl_fx_bash_1", terminal: "nope")
        Issue.record("nope 应返回 NOT_FOUND")
      } catch let error as RPCError {
        #expect(error.code == .notFound)
      }
      do {
        _ = try await fetch(world, "repl_fx_bash_1", terminal: "t9")
        Issue.record("t9 应返回 FAILED_PRECONDITION")
      } catch let error as RPCError {
        #expect(error.code == .failedPrecondition)
        #expect(error.message.contains("not_an_agent"))
      }
    }
  }
}
