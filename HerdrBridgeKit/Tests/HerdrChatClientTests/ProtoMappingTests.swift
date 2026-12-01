import Foundation
import HerdrBridgeKitProto
import Testing
@testable import HerdrChatClient

/// proto → 模型映射（07 票「协议类型零手写」的守门）。样例走生成类型
/// serializedData → 反序列化 → 映射的完整链（等于线上形态进 UI 前的全换算）。
@Suite struct ProtoMappingTests {

  func roundtrip(_ event: Bridge_V1_ChatEvent) throws -> Bridge_V1_ChatEvent {
    try Bridge_V1_ChatEvent(serializedData: event.serializedData())
  }

  @Test func chatSnapshotRoundtrip() throws {
    let proto = Bridge_V1_ChatEvent.with {
      $0.snapshot = .with {
        $0.messages = [
          Bridge_V1_ChatMessage.with {
            $0.id = "m1"
            $0.terminal = "t1"
            $0.role = .user
            $0.ts = "2026-11-21T10:00:00.000Z"
            $0.parts = [
              .with { $0.text = "第一句" },
              .with {
                $0.tool = .with {
                  $0.toolUseID = "tu1"
                  $0.name = "Bash"
                  $0.summary = "ls"
                  $0.result = .with { $0.ok = true; $0.preview = "file" }
                }
              },
            ]
          },
          Bridge_V1_ChatMessage.with {
            $0.id = "m2"
            $0.role = .assistant
            $0.parts = [.with { $0.text = "答" }]
          },
        ]
        $0.more = true
        $0.before = "cur-1"
      }
    }
    guard case .chatSnapshot(let terminal, let messages, let more, let before) = try ProtoMapping.chatEvent(roundtrip(proto), terminal: "t1") else {
      Issue.record("应为 chatSnapshot")
      return
    }
    #expect(terminal == "t1")
    #expect(more)
    #expect(before == "cur-1")
    #expect(messages.count == 2)
    #expect(messages[0].parts == [.text("第一句"), .tool(ToolCall(toolUseID: "tu1", name: "Bash", summary: "ls", result: ToolResult(ok: true, preview: "file")))])
    #expect(messages[1].role == .assistant)
  }

  @Test func agentFieldsAndOptionals() throws {
    let proto = Bridge_V1_AgentSnapshot.with {
      $0.agents = [
        Bridge_V1_Agent.with {
          $0.terminal = "t1"
          $0.title = "题"
          $0.`where` = "MEETING / 1"
          $0.space = "sp1"
          $0.state = .working
          $0.stateSince = 1234
          $0.turn = 2
          $0.withTranscript = true
          $0.pinned = true
          $0.tools = 1
          $0.seen = 3
          $0.effort = "high"
          $0.contextUsedTokens = 123_000
          $0.contextWindowTokens = 1_000_000
          $0.isAgent = true
        },
        Bridge_V1_Agent.with {
          $0.terminal = "t2"  // 全缺省：UNSPECIFIED 状态
        },
      ]
      $0.spaces = [
        Bridge_V1_Space.with {
          $0.name = "MEETING"
          $0.terminals = 3
          $0.agents = 2
          $0.hottest = .blocked
        }
      ]
    }
    let decoded = try Bridge_V1_AgentSnapshot(serializedData: proto.serializedData())
    guard case .agentsSnapshot(let agents, let spaces) = ProtoMapping.watchEvent(.with { $0.snapshot = decoded }) else {
      Issue.record("应为 agentsSnapshot")
      return
    }
    #expect(agents.count == 2)
    #expect(agents[0].state == .working)
    #expect(agents[0].seen == 3)
    #expect(agents[0].pinned)
    #expect(agents[0].where_ == "MEETING / 1")
    #expect(agents[0].tools == 1)
    #expect(agents[0].effort == "high")
    #expect(agents[0].contextUsedTokens == 123_000)
    #expect(agents[0].contextWindowTokens == 1_000_000)
    #expect(agents[0].isAgent)
    #expect(agents[1].state == nil)
    #expect(!agents[1].isAgent)
    #expect(spaces == [Space(name: "MEETING", terminals: 3, agents: 2, hottest: .blocked)])

    // iOS 分组一律跳过非 agent 子终端
    let grouped = InboxGrouping.groups(agents: agents)
    #expect(grouped.flatMap(\.agents).map(\.terminal) == ["t1"])
  }

  @Test func questionPromptMaps() {
    let p = Bridge_V1_ChatPrompt.with {
      $0.requestID = "r1"
      $0.createdAt = 7
      $0.question = .with {
        $0.questions = [.with {
          $0.question = "选哪种颜色？"
          $0.header = "颜色"
          $0.multiSelect = true
          $0.options = [.with { $0.label = "红"; $0.description_p = "热烈" }]
        }]
      }
    }
    let prompt = ProtoMapping.prompt(p, terminal: "t1")
    #expect(prompt.content == .question([
      Question(question: "选哪种颜色？", header: "颜色", options: [.init(label: "红", description: "热烈")], multiSelect: true)
    ]))
  }

  @Test func unknownEnumMapsToNil() {
    // 服务端比客户端新：未知枚举值 → nil（跳过不报错）
    #expect(ProtoMapping.agentState(.UNRECOGNIZED(99)) == nil)
    #expect(ProtoMapping.agentState(.unspecified) == nil)
    #expect(ProtoMapping.role(.UNRECOGNIZED(42)) == nil)
    // 未知 role 的整条消息丢弃
    var m = Bridge_V1_ChatMessage()
    m.id = "m1"
    m.role = .UNRECOGNIZED(7)
    #expect(ProtoMapping.chatMessage(m) == nil)
  }

  @Test func bridgeStatusMaps() throws {
    let proto = Bridge_V1_AgentEvent.with {
      $0.status = .with { $0.hcConnected = false; $0.bridgeVersion = "1.4.0"; $0.hcVersion = "0.1.21" }
    }
    let wire = try Bridge_V1_AgentEvent(serializedData: proto.serializedData())
    #expect(ProtoMapping.watchEvent(wire) == .bridgeStatus(
      BridgeStatus(hcConnected: false, bridgeVersion: "1.4.0", hcVersion: "0.1.21")
    ))
  }

  @Test func unknownOneofSkipped() {
    // kind=nil（proto3 oneof 未设置 / 未知分支落 unknownFields）：事件丢弃
    #expect(ProtoMapping.chatEvent(Bridge_V1_ChatEvent(), terminal: "t1") == nil)
    #expect(ProtoMapping.watchEvent(Bridge_V1_AgentEvent()) == nil)
  }

  @Test func toolWithoutResultKeepsNil() throws {
    let proto = Bridge_V1_Part.with {
      $0.tool = .with {
        $0.toolUseID = "tu9"
        $0.name = "Read"
        $0.summary = "读文件"
        // result 未回填
      }
    }
    let decoded = try Bridge_V1_Part(serializedData: proto.serializedData())
    #expect(
      ProtoMapping.part(decoded) == .tool(ToolCall(toolUseID: "tu9", name: "Read", summary: "读文件", result: nil)))
  }

  /// parity-1-discover 00：父会话与模型（协议里是普通 string，空串 = 没有）。
  @Test func parentAndModelMapAndEmptyMeansNone() throws {
    let proto = Bridge_V1_AgentSnapshot.with {
      $0.agents = [
        Bridge_V1_Agent.with { $0.terminal = "t9"; $0.parent = "t3"; $0.model = "opus-5-5" },
        Bridge_V1_Agent.with { $0.terminal = "t3" },  // 两个字段都缺省
      ]
    }
    let decoded = try Bridge_V1_AgentSnapshot(serializedData: proto.serializedData())
    guard case .agentsSnapshot(let agents, _) = ProtoMapping.watchEvent(.with { $0.snapshot = decoded }) else {
      Issue.record("应为 agentsSnapshot")
      return
    }
    #expect(agents[0].parent == "t3")
    #expect(agents[0].model == "opus-5-5")
    #expect(agents[1].parent == "")
    #expect(agents[1].model == "")
  }

  /// parity-1-discover 00：工具调用上的任务变更，两种各一条 + 没有。
  @Test func taskChangeMapsBothKindsAndAbsence() throws {
    func wireTool(_ configure: (inout Bridge_V1_ToolCall) -> Void) throws -> ToolCall? {
      let part = Bridge_V1_Part.with { $0.tool = .with { $0.toolUseID = "tu1"; configure(&$0) } }
      let decoded = try Bridge_V1_Part(serializedData: part.serializedData())
      guard case .tool(let call)? = ProtoMapping.part(decoded) else { return nil }
      return call
    }
    let created = try wireTool {
      $0.name = "TaskCreate"
      $0.taskCreated = .with { $0.id = 4; $0.title = "换掉硬编码颜色"; $0.description_p = "把 #fff 换成 token" }
    }
    #expect(created?.task == .created(id: 4, title: "换掉硬编码颜色", description: "把 #fff 换成 token"))
    let status = try wireTool {
      $0.name = "TaskUpdate"
      $0.taskStatus = .with { $0.id = 1; $0.status = "in_progress" }
    }
    #expect(status?.task == .status(id: 1, status: "in_progress"))
    let plain = try wireTool { $0.name = "Bash"; $0.summary = "ls" }
    #expect(plain?.task == nil)
    #expect(plain?.toolUseID == "tu1")  // 没带任务变更的工具调用照常映射
  }

  @Test func historyPageMapsMessages() {
    let reply = Bridge_V1_HistoryReply.with {
      $0.messages = [
        Bridge_V1_ChatMessage.with { $0.id = "old1"; $0.role = .user; $0.parts = [.with { $0.text = "旧消息" }] }
      ]
      $0.more = true
      $0.before = "cur-2"
    }
    guard case .historyPage(_, let messages, let more, let before) = ProtoMapping.historyPage(reply, terminal: "t1") else {
      Issue.record("应为 historyPage")
      return
    }
    #expect(messages.map(\.id) == ["old1"])
    #expect(more)
    #expect(before == "cur-2")
  }

  @Test func screenPromptMapsTextAndOptionLabels() throws {
    let proto = Bridge_V1_ChatEvent.with {
      $0.prompt = .with {
        $0.requestID = "r9"
        $0.createdAt = 42
        $0.screen = .with {
          $0.screen = "Quick safety check\n❯ No, exit\n  Yes, I trust this folder"
          $0.options = [.with { $0.label = "No, exit" }, .with { $0.label = "Yes, I trust this folder" }]
        }
      }
    }
    guard case .promptShown(let prompt) = try ProtoMapping.chatEvent(roundtrip(proto), terminal: "t1") else {
      Issue.record("应为 promptShown")
      return
    }
    #expect(prompt.requestId == "r9")
    #expect(prompt.content == .screen(
      text: "Quick safety check\n❯ No, exit\n  Yes, I trust this folder",
      options: ["No, exit", "Yes, I trust this folder"]
    ))
  }

  /// mods-live-channel 01：实时内容本线不做 iOS 界面——六种一律跳过（nil），不变成别的事件。
  @Test func liveEventsAreSkippedWithoutBecomingOtherEvents() throws {
    let lives: [Bridge_V1_ChatLive] = [
      .with { $0.started = .with { $0.blockID = "b1"; $0.kind = .text } },
      .with { $0.delta = .with { $0.blockID = "b1"; $0.text = "你好" } },
      .with { $0.commit = .with { $0.dropBlockIds = ["b1"]; $0.append = .with { $0.id = "m2" } } },
      .with { $0.drop = .with { $0.blockIds = ["b1"] } },
      .with { $0.turnDone = .init() },
      .with { $0.modsState = .with { $0.connected = true } },
    ]
    for live in lives {
      let proto = Bridge_V1_ChatEvent.with { $0.live = live }
      #expect(ProtoMapping.chatEvent(try roundtrip(proto), terminal: "t1") == nil, "\(live)")
    }
  }

  /// 快照带 mods_connected：iOS 不显示它，但快照照常映射成 chatSnapshot（历史不受影响）。
  @Test func snapshotWithModsFlagStillMaps() throws {
    let proto = Bridge_V1_ChatEvent.with {
      $0.snapshot = .with {
        $0.messages = [Bridge_V1_ChatMessage.with { $0.id = "m1"; $0.role = .user; $0.parts = [.with { $0.text = "问" }] }]
        $0.modsConnected = true
      }
    }
    guard case .chatSnapshot(let terminal, let messages, _, _) = try ProtoMapping.chatEvent(roundtrip(proto), terminal: "t1") else {
      Issue.record("应为 chatSnapshot")
      return
    }
    #expect(terminal == "t1")
    #expect(messages.map(\.id) == ["m1"])
  }

  /// 向后兼容的底线：对端以后再加事件（这里手拼 kind 的 8 号分支），客户端当未知事件跳过，
  /// 解包不失败——这次加 live 之后，旧版 iOS 就是靠这一条不受影响。
  @Test func eventKindFromANewerBridgeIsSkippedNotFatal() throws {
    // 线上字节：ChatEvent 的 8 号字段（长度 0 的子消息）——现在的协议里没有它
    let newer = try Bridge_V1_ChatEvent(serializedData: Data([0x42, 0x00]))
    #expect(newer.kind == nil)
    #expect(ProtoMapping.chatEvent(newer, terminal: "t1") == nil)
  }
}
