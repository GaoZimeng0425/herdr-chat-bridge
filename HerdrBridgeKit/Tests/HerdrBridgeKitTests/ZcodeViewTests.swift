import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// zcode 视图层纯函数：状态派生（spec 拍板规则逐分支）、Agent 映射、
/// 空间分组/归并、消息归一化（未知类型跳过不抛错）。
@Suite
struct ZcodeViewTests {

  // MARK: - 状态派生

  @Test func turnInFlightSignal() {
    // user 收尾 = 已提交在途（并发写排队）；assistant 无 finish = 流式中；
    // tool-calls = 回合中工具间隙；stop/completed/interrupted/… = 已收尾
    #expect(zcodeTurnInFlight(lastRole: "user", lastFinish: nil))
    #expect(zcodeTurnInFlight(lastRole: "assistant", lastFinish: nil))
    #expect(zcodeTurnInFlight(lastRole: "assistant", lastFinish: "tool-calls"))
    #expect(!zcodeTurnInFlight(lastRole: "assistant", lastFinish: "stop"))
    #expect(!zcodeTurnInFlight(lastRole: "assistant", lastFinish: "completed"))
    #expect(!zcodeTurnInFlight(lastRole: "assistant", lastFinish: "interrupted"))
    #expect(!zcodeTurnInFlight(lastRole: nil, lastFinish: nil))  // 无消息
  }

  @Test func stateWorkingWhenPresenceAndTurnInFlight() {
    #expect(
      deriveZcodeState(presence: true, turnInFlight: true, lastOutcome: "completed") == .working
    )
  }

  @Test func stateIdleWhenPresenceButTurnEnded() {
    // 回合结束即 idle——不再有时间窗滞留（真机反馈：结束后光标/停止键误亮 5 分钟）
    #expect(
      deriveZcodeState(presence: true, turnInFlight: false, lastOutcome: nil) == .idle
    )
  }

  @Test func stateBlockedWhenAskPendingWithPresence() {
    // 05 票：待确认优先于 working/idle（tool_usage 观测镜像，唯一落库信号）
    #expect(
      deriveZcodeState(presence: true, turnInFlight: true, lastOutcome: nil, pendingAsk: true) == .blocked
    )
    #expect(
      deriveZcodeState(presence: true, turnInFlight: false, lastOutcome: nil, pendingAsk: true) == .blocked
    )
    // 无 presence 不算 blocked（runtime 死于等待 = 僵尸行，resolution 永不落笔）
    #expect(
      deriveZcodeState(presence: false, turnInFlight: true, lastOutcome: nil, pendingAsk: true) != .blocked
    )
    // 默认参（02 时代调用形状）不派生 blocked
    #expect(
      deriveZcodeState(presence: true, turnInFlight: true, lastOutcome: nil) == .working
    )
  }

  @Test func askScreenFormatsAskUserQuestion() {
    // 真库实测形状（等待期 part 已落库，state.input.questions[]）
    let partData = """
      {"type":"tool","callID":"call_a","tool":"AskUserQuestion","state":{"status":"running",
      "input":{"questions":[{"header":"Approval","question":"接下来怎么做？",
      "options":[{"label":"Approve"},{"label":"Request Changes"}]}]},"title":"AskUserQuestion"}}
      """
    let screen = zcodeAskScreen(
      ask: ZcPendingAsk(session: "s", callId: "call_a", tool: "AskUserQuestion", startedAt: 0),
      partData: partData
    )
    #expect(screen.contains("不能代答"))
    #expect(screen.contains("接下来怎么做？"))
    #expect(screen.contains("Approve / Request Changes"))
    #expect(!screen.contains("工具："))
  }

  @Test func askScreenFormatsGenericToolAndFallbacks() {
    let bashPart = """
      {"type":"tool","callID":"call_b","tool":"Bash","state":{"status":"running",
      "input":{"command":"rm -f /tmp/x","description":"清理"},"title":"Bash"}}
      """
    let screen = zcodeAskScreen(
      ask: ZcPendingAsk(session: "s", callId: "call_b", tool: "Bash", startedAt: 0),
      partData: bashPart, extraCount: 2
    )
    #expect(screen.contains("工具：Bash — rm -f /tmp/x"))
    #expect(screen.contains("另有 2 项待确认"))
    // part 缺席（部分工具等收尾才落 part）：退化为工具名行，不炸
    let bare = zcodeAskScreen(
      ask: ZcPendingAsk(session: "s", callId: "call_c", tool: "WebFetch", startedAt: 0),
      partData: nil
    )
    #expect(bare.contains("工具：WebFetch"))
    // 坏 JSON 同样静默降级（易碎逻辑纪律：未知格式跳过不报错）
    #expect(
      zcodeAskScreen(
        ask: ZcPendingAsk(session: "s", callId: "call_d", tool: "Bash", startedAt: 0),
        partData: "{broken"
      ).contains("工具：Bash")
    )
  }

  @Test func stateByOutcomeWithoutPresence() {
    #expect(deriveZcodeState(presence: false, turnInFlight: false, lastOutcome: "completed") == .done)
    #expect(deriveZcodeState(presence: false, turnInFlight: false, lastOutcome: "interrupted") == .done)
    #expect(deriveZcodeState(presence: false, turnInFlight: false, lastOutcome: "error") == .error)
    #expect(deriveZcodeState(presence: false, turnInFlight: false, lastOutcome: nil) == .idle)
  }

  // MARK: - Agent 映射

  @Test func agentFieldMapping() {
    let session = ZcSessionRow(
      id: "sess_abc", directory: "/Users/x/Documents/Learn/macos/herdr-chat-bridge",
      title: "梳理待办", taskType: "interactive",
      timeCreated: 1, timeUpdated: 1_795_258_599_230, lastOutcome: nil
    )
    let agent = toZcodeAgent(session, state: .working, turnCount: 7)
    #expect(agent.terminal == "sess_abc")
    #expect(agent.title == "梳理待办")
    #expect(agent.where == "herdr-chat-bridge")
    #expect(agent.space == "herdr-chat-bridge")
    #expect(agent.cwd == "/Users/x/Documents/Learn/macos/herdr-chat-bridge")
    #expect(agent.app == "zcode")
    #expect(agent.state == .working)
    #expect(agent.stateSince == 1_795_258_599_230)
    #expect(agent.turn == 7)
    #expect(agent.withTranscript)
    #expect(agent.source == .zcode)
  }

  // MARK: - 空间

  @Test func zcodeSpacesGroupsByCwdTailAndRanksHottest() {
    let spaces = zcodeSpaces([
      ("alpha", .idle),
      ("beta", .working),
      ("alpha", .blocked),
    ])
    #expect(spaces.map(\.name) == ["alpha", "beta"])
    // 会话即终端：同目录两会话 → 计数 2（评审 P2-1：真实计数，非常数 1）
    #expect(spaces[0].terminals == 2)
    #expect(spaces[0].agents == 2)
    #expect(spaces[0].hottest == .blocked)
    #expect(spaces[1].terminals == 1)
    #expect(spaces[1].hottest == .working)
  }

  @Test func mergeSpacesSumsCountsAndKeepsPrimaryOrder() {
    let primary = [
      Herdr_Chat_V1_Space.with { $0.name = "herdr"; $0.terminals = 3; $0.agents = 2; $0.hottest = .idle },
      Herdr_Chat_V1_Space.with { $0.name = "pulse"; $0.terminals = 1; $0.agents = 1; $0.hottest = .error },
    ]
    let secondary = [
      Herdr_Chat_V1_Space.with { $0.name = "herdr"; $0.terminals = 1; $0.agents = 1; $0.hottest = .working },
      Herdr_Chat_V1_Space.with { $0.name = "zcode-only"; $0.terminals = 1; $0.agents = 1; $0.hottest = .done },
    ]
    let merged = mergeSpaces(primary, secondary)
    #expect(merged.map(\.name) == ["herdr", "pulse", "zcode-only"])
    #expect(merged[0].terminals == 4)
    #expect(merged[0].agents == 3)
    #expect(merged[0].hottest == .working)  // working 比 idle 热
    #expect(merged[1].hottest == .error)
  }

  @Test func mergeSpacesUnspecifiedYieldsToOther() {
    // hc 侧无 agent 的空间 hottest=UNSPECIFIED：与 zcode 合并后取 zcode 的
    let primary = [
      Herdr_Chat_V1_Space.with { $0.name = "s"; $0.terminals = 2; $0.agents = 0; $0.hottest = .unspecified }
    ]
    let secondary = [
      Herdr_Chat_V1_Space.with { $0.name = "s"; $0.terminals = 1; $0.agents = 1; $0.hottest = .idle }
    ]
    let merged = mergeSpaces(primary, secondary)
    #expect(merged[0].hottest == .idle)
    #expect(merged[0].agents == 1)
  }

  // MARK: - 消息归一化

  private func partRow(_ id: String, message: String, seq: Int64, data: String) -> ZcPartRow {
    ZcPartRow(id: id, messageId: message, sequence: seq, data: data)
  }

  @Test func normalizeMapsTextAndToolsSkipsUnknown() {
    let messages = [
      ZcMessageRow(id: "msg_u1", sessionId: "s", timeCreated: 1_795_258_599_230, sequence: 1, role: "user"),
      ZcMessageRow(id: "msg_a1", sessionId: "s", timeCreated: 1_795_258_600_000, sequence: 2, role: "assistant"),
      ZcMessageRow(id: "msg_a2", sessionId: "s", timeCreated: 1_795_258_601_000, sequence: 3, role: "assistant"),
    ]
    let parts: [String: [ZcPartRow]] = [
      "msg_u1": [
        partRow("p1", message: "msg_u1", seq: 10, data: jobj(("type", "text"), ("text", "继续重构"))),
      ],
      "msg_a1": [
        // 未知类型（未来 part 变体）静默跳过
        partRow("p2", message: "msg_a1", seq: 11, data: jobj(("type", "step-finish"), ("reason", "tool-calls"))),
        partRow("p3", message: "msg_a1", seq: 12, data: toolData(
          callID: "call_1", tool: "Edit", title: "Edit",
          status: "completed", output: "The file x.swift has been updated."
        )),
      ],
      "msg_a2": [
        // 05 票起 reasoning 是有效 part：纯 reasoning 消息产出思考块（不再整条跳过）
        partRow("p4", message: "msg_a2", seq: 13, data: jobj(("type", "reasoning"), ("text", "想想"))),
      ],
    ]
    let out = normalizeZcodeMessages(messages, partsByMessage: parts, terminal: "sess_abc")
    #expect(out.count == 3)
    #expect(out[0].role == .user)
    #expect(out[0].parts == [.text("继续重构")])
    #expect(out[0].terminal == "sess_abc")
    #expect(out[0].id == "msg_u1")
    guard case .tool(let call)? = out[1].parts.first else {
      Issue.record("应为工具块")
      return
    }
    #expect(call.toolUseId == "call_1")
    #expect(call.name == "Edit")
    #expect(call.summary == "Edit")
    #expect(call.result?.ok == true)
    #expect(call.result?.preview == "The file x.swift has been updated.")
    guard case .reasoning(let thinking)? = out[2].parts.first else {
      Issue.record("msg_a2 应为思考块")
      return
    }
    #expect(thinking.text == "想想")
  }

  // —— 05/06 票：reasoning 思考块 + MCP 标识 ——

  @Test func normalizeReasoningCarriesDurationAndTruncates() {
    // part 行自带时间：created=写入起点、updated=收笔——差值即思考耗时
    let long = String(repeating: "思", count: 2_500)
    let messages = [ZcMessageRow(id: "m", sessionId: "s", timeCreated: 1, sequence: 1, role: "assistant")]
    let parts: [String: [ZcPartRow]] = [
      "m": [
        ZcPartRow(
          id: "p1", messageId: "m", sequence: 1,
          data: jobj(("type", "reasoning"), ("text", long)),
          timeCreated: 1_000, timeUpdated: 132_000
        ),
      ],
    ]
    let out = normalizeZcodeMessages(messages, partsByMessage: parts, terminal: "s")
    guard case .reasoning(let thinking)? = out.first?.parts.first else {
      Issue.record("应为思考块")
      return
    }
    #expect(thinking.durationMs == 131_000)
    #expect(thinking.text.count == 2_001)  // 2000 + 省略号
  }

  @Test func normalizeReasoningWithoutTimesHasNilDuration() {
    // 快照老路径无时间字段（缺省 nil）——duration nil，UI 显「已思考」不带 Ns
    let messages = [ZcMessageRow(id: "m", sessionId: "s", timeCreated: 1, sequence: 1, role: "assistant")]
    let parts: [String: [ZcPartRow]] = [
      "m": [partRow("p", message: "m", seq: 1, data: jobj(("type", "reasoning"), ("text", "快照")))],
    ]
    let out = normalizeZcodeMessages(messages, partsByMessage: parts, terminal: "s")
    guard case .reasoning(let thinking)? = out.first?.parts.first else { return }
    #expect(thinking.durationMs == nil)
    #expect(thinking.text == "快照")
  }

  @Test func normalizeToolCarriesProviderExecutedMarker() {
    let messages = [ZcMessageRow(id: "m", sessionId: "s", timeCreated: 1, sequence: 1, role: "assistant")]
    let parts: [String: [ZcPartRow]] = [
      "m": [
        partRow("p1", message: "m", seq: 1, data: toolData(
          callID: "c1", tool: "analyze_image", title: "分析图片",
          status: "completed", output: "ok", providerExecuted: true
        )),
        partRow("p2", message: "m", seq: 2, data: toolData(
          callID: "c2", tool: "Bash", title: "Bash", status: "completed", output: "ok"
        )),
      ],
    ]
    let out = normalizeZcodeMessages(messages, partsByMessage: parts, terminal: "s")
    guard out.count == 1, out[0].parts.count == 2 else { return }
    guard case .tool(let mcp)? = out[0].parts.first, case .tool(let builtin)? = out[0].parts.last else { return }
    #expect(mcp.providerExecuted == true)   // MCP 工具带标识
    #expect(builtin.providerExecuted == nil) // 内置工具不标
  }

  @Test func normalizeToolErrorAndRunning() {
    let messages = [
      ZcMessageRow(id: "msg_a", sessionId: "s", timeCreated: 1, sequence: 1, role: "assistant"),
    ]
    let parts: [String: [ZcPartRow]] = [
      "msg_a": [
        partRow("p1", message: "msg_a", seq: 1, data: toolData(
          callID: "call_err", tool: "Bash", title: "Bash", status: "error",
          output: nil, error: "command not found"
        )),
        partRow("p2", message: "msg_a", seq: 2, data: toolData(
          callID: "call_run", tool: "Agent", title: "Agent", status: "running"
        )),
      ],
    ]
    let out = normalizeZcodeMessages(messages, partsByMessage: parts, terminal: "s")
    guard out.count == 1, out[0].parts.count == 2 else {
      Issue.record("应保留两个工具块")
      return
    }
    guard case .tool(let err)? = out[0].parts.first else { return }
    #expect(err.result?.ok == false)
    #expect(err.result?.preview == "command not found")
    guard case .tool(let running)? = out[0].parts.last else { return }
    #expect(running.result == nil)  // 进行中不回填 result
  }

  @Test func normalizeSkipsUnknownRoleAndEmptyText() {
    let messages = [
      ZcMessageRow(id: "m1", sessionId: "s", timeCreated: 1, sequence: 1, role: "system"),
      ZcMessageRow(id: "m2", sessionId: "s", timeCreated: 2, sequence: 2, role: "user"),
    ]
    let parts: [String: [ZcPartRow]] = [
      "m2": [partRow("p", message: "m2", seq: 1, data: jobj(("type", "text"), ("text", "  ")))],
    ]
    #expect(normalizeZcodeMessages(messages, partsByMessage: parts, terminal: "s").isEmpty)
  }

  @Test func isoTsMillisecondPrecision() {
    #expect(zcodeIsoTs(1_795_258_599_230).hasPrefix("2026-"))
    #expect(zcodeIsoTs(0) == "1970-01-01T00:00:00.000Z")
  }

  /// tool part.data 的真实形状（state.status/output/error/title）。
  private func toolData(
    callID: String, tool: String, title: String, status: String,
    output: String? = nil, error: String? = nil, providerExecuted: Bool? = nil
  ) -> String {
    let state = "\"status\":\"\(status)\""
      + (output.map { ",\"output\":\"\($0)\"" } ?? "")
      + (error.map { ",\"error\":\"\($0)\"" } ?? "")
      + ",\"title\":\"\(title)\""
    let metadata = (providerExecuted.map { ",\"metadata\":{\"providerExecuted\":\($0)}}" } ?? "")
    return "{\"type\":\"tool\",\"callID\":\"\(callID)\",\"tool\":\"\(tool)\"\(metadata),\"state\":{\(state)}}"
  }
}
