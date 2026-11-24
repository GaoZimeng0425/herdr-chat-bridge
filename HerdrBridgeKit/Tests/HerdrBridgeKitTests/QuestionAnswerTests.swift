import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// stateless-bridge 11：选择题（AskUserQuestion）端到端，同 10 票的 seam：
/// POST AskUserQuestion 负载 → 流上 shown 带问题结构 → 设备作答 → hook 响应体
/// `updatedInput` = 原入参 + answers（问题原文 → 答案，多选用 ", " 连接）。
@Suite
struct QuestionAnswerTests {

  let world = PermissionApprovalTests()

  let questionInput: HcJSON = [
    "questions": [
      [
        "question": "选哪种颜色？", "header": "颜色", "multiSelect": false,
        "options": [
          ["label": "红", "description": "热烈"],
          ["label": "绿", "description": "安静"],
        ],
      ],
      [
        "question": "要哪些水果？", "header": "水果", "multiSelect": true,
        "options": [
          ["label": "苹果", "description": ""],
          ["label": "香蕉", "description": "黄"],
          ["label": "橙子", "description": ""],
        ],
      ],
    ],
  ]

  typealias Chat = Bridge_V1_ChatService.Client<HTTP2ClientTransport.Posix>

  func response(_ index: Int32, labels: [String] = [], text: String = "") -> Bridge_V1_QuestionResponse {
    .with {
      $0.index = index
      $0.labels = labels
      $0.text = text
    }
  }

  func answer(_ chat: Chat, requestId: String, _ responses: [Bridge_V1_QuestionResponse]) async throws {
    _ = try await chat.answerPrompt(
      .with {
        $0.terminal = "t1"
        $0.requestID = requestId
        $0.question = .with { $0.responses = responses }
      },
      options: world.base.options
    )
  }

  /// 挂起一个选择题、开好流，交给 body（shown 已到）。
  func withPendingQuestion(
    _ body: (PermissionApprovalTests.World, Chat, PermissionApprovalTests.StreamLog, Bridge_V1_ChatPrompt, PermissionApprovalTests.HookCall) async throws -> Void
  ) async throws {
    let lines = [
      world.base.userMsg("问我", "0001"),
      world.assistantToolUse(id: "toolu_q", uuid: "a1", name: "AskUserQuestion", input: questionInput),
    ]
    try await world.withWorld(lines: lines) { w in
      try await world.client(w) { chat, _ in
        let log = PermissionApprovalTests.StreamLog()
        let stream = world.openStream(chat, log: log)
        defer { stream.cancel() }
        await world.eventually("流拿到快照") { await log.events.count > 0 }
        let hook = try world.postHook(
          w, payload: world.payload(w, toolName: "AskUserQuestion", toolInput: questionInput)
        )
        await world.eventually("流收到 prompt.shown") { await log.prompts.count == 1 }
        let shown = try #require(await log.prompts.first)
        try await body(w, chat, log, shown, hook)
      }
    }
  }

  func updatedInput(of hook: PermissionApprovalTests.HookCall) async -> HcJSON? {
    let (status, body) = await world.reply(of: hook)
    #expect(status == 200)
    let decision = HcJSON.parse(Data(body.utf8))?["hookSpecificOutput"]?["decision"]
    #expect(decision?["behavior"]?.string == "allow")
    return decision?["updatedInput"]
  }

  @Test
  func shownCarriesQuestionStructure() async throws {
    try await withPendingQuestion { _, _, _, shown, hook in
      guard case .question(let q)? = shown.content else {
        Issue.record("shown 不是选择题：\(String(describing: shown.content))")
        hook.terminate()
        return
      }
      #expect(q.questions.count == 2)
      #expect(q.questions[0].question == "选哪种颜色？")
      #expect(q.questions[0].header == "颜色")
      #expect(!q.questions[0].multiSelect)
      #expect(q.questions[0].options.map(\.label) == ["红", "绿"])
      #expect(q.questions[0].options.map(\.description_p) == ["热烈", "安静"])
      #expect(q.questions[1].multiSelect)
      #expect(q.questions[1].options.map(\.label) == ["苹果", "香蕉", "橙子"])
      hook.terminate()
      await hook.exited()
    }
  }

  @Test
  func choicesBecomeUpdatedInputAnswers() async throws {
    try await withPendingQuestion { _, chat, log, shown, hook in
      // 多选按选项顺序以 ", " 连接（与作答顺序无关）
      try await answer(chat, requestId: shown.requestID, [
        response(0, labels: ["绿"]),
        response(1, labels: ["橙子", "苹果"]),
      ])
      let input = await updatedInput(of: hook)
      #expect(input?["questions"] == questionInput["questions"])
      #expect(input?["answers"] == ["选哪种颜色？": "绿", "要哪些水果？": "苹果, 橙子"])
      await world.eventually("流收到 resolved") { await log.resolved.count == 1 }
      #expect(await log.resolved.first?.outcome == .answered)
    }
  }

  @Test
  func freeTextIsPassedVerbatim() async throws {
    try await withPendingQuestion { _, chat, _, shown, hook in
      try await answer(chat, requestId: shown.requestID, [
        response(0, text: "都不要，吃饺子"),
        response(1, labels: ["香蕉"]),
      ])
      let input = await updatedInput(of: hook)
      #expect(input?["answers"] == ["选哪种颜色？": "都不要，吃饺子", "要哪些水果？": "香蕉"])
    }
  }

  @Test
  func invalidAnswersAreRejectedAndKeepThePrompt() async throws {
    try await withPendingQuestion { _, chat, log, shown, hook in
      let id = shown.requestID
      let invalid: [[Bridge_V1_QuestionResponse]] = [
        [response(0, labels: ["绿"])],  // 漏答一题
        [response(0, labels: ["绿", "红"]), response(1, labels: ["苹果"])],  // 单选给了两个
        [response(0, labels: ["紫"]), response(1, labels: ["苹果"])],  // label 不在选项里
        [response(0, labels: ["绿"], text: "也行"), response(1, labels: ["苹果"])],  // 选项与文本同给
        [response(0, labels: ["绿"]), response(1, text: "   ")],  // 空白文本
        [response(0, labels: ["绿"]), response(0, labels: ["红"]), response(1, labels: ["苹果"])],  // 重复下标
        [response(0, labels: ["绿"]), response(5, labels: ["苹果"])],  // 下标越界
      ]
      for responses in invalid {
        #expect(await world.code { try await answer(chat, requestId: id, responses) } == .invalidArgument)
      }
      // 选择题拿权限载荷来答也不行
      #expect(await world.code { try await world.answer(chat, requestId: id, allow: true) } == .invalidArgument)
      #expect(await log.resolved.isEmpty)
      // 仍挂着，合法作答照常生效
      try await answer(chat, requestId: id, [response(0, labels: ["红"]), response(1, labels: ["香蕉"])])
      let input = await updatedInput(of: hook)
      #expect(input?["answers"] == ["选哪种颜色？": "红", "要哪些水果？": "香蕉"])
    }
  }

  @Test
  func answeredInTerminalResolvesAnsweredElsewhere() async throws {
    try await withPendingQuestion { w, _, log, shown, hook in
      // 电脑上作答：jsonl 写入该 AskUserQuestion 的 tool_result（关联键 = name + 嵌套 questions 入参）
      try world.base.append(world.toolResult(id: "toolu_q", uuid: "r1") + "\n", to: w.jsonl)
      await world.eventually("流收到 answeredElsewhere") { await log.resolved.count == 1 }
      #expect(await log.resolved.first?.requestID == shown.requestID)
      #expect(await log.resolved.first?.outcome == .answeredElsewhere)
      let (status, body) = await world.reply(of: hook)
      #expect(status == 200)
      #expect(body.isEmpty)
    }
  }

  @Test(arguments: [
    ["questions": [["question": "同一句？", "options": [["label": "A"]]], ["question": "同一句？", "options": [["label": "B"]]]]],
    ["questions": [["question": "缺 label？", "options": [["description": "x"]]]]],
    ["questions": [["header": "缺问题原文", "options": [["label": "A"]]]]],
    ["questions": []],
  ] as [HcJSON])
  func unrecognizedShapeHandsBackToTerminal(input: HcJSON) async throws {
    try await world.withWorld { w in
      try await world.client(w) { chat, _ in
        let log = PermissionApprovalTests.StreamLog()
        let stream = world.openStream(chat, log: log)
        defer { stream.cancel() }
        await world.eventually("流拿到快照") { await log.events.count > 0 }
        let hook = try world.postHook(w, payload: world.payload(w, toolName: "AskUserQuestion", toolInput: input))
        // 不挂卡（当成权限卡「批准」会让 Claude 拿不到答案），hook 立即拿空响应、终端照常
        let (status, body) = await world.reply(of: hook)
        #expect(status == 200)
        #expect(body.isEmpty)
        #expect(await log.prompts.isEmpty)
      }
    }
  }

  @Test
  func permissionPromptRejectsQuestionPayload() async throws {
    try await world.withWorld { w in
      try await world.client(w) { chat, _ in
        let log = PermissionApprovalTests.StreamLog()
        let stream = world.openStream(chat, log: log)
        defer { stream.cancel() }
        let hook = try world.postHook(w)
        await world.eventually("流收到 prompt.shown") { await log.prompts.count == 1 }
        let shown = try #require(await log.prompts.first)
        #expect(await world.code { try await answer(chat, requestId: shown.requestID, [response(0, labels: ["x"])]) } == .invalidArgument)
        hook.terminate()
        await hook.exited()
      }
    }
  }
}
