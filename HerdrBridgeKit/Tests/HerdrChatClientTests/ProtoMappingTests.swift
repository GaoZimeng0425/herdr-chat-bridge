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
          $0.helpers = 1
          $0.seen = 3
          $0.index = "waiting"
        },
        Bridge_V1_Agent.with {
          $0.terminal = "t2"  // 全缺省：UNSPECIFIED 状态、无 index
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
    #expect(agents[0].index == "waiting")
    #expect(agents[0].pinned)
    #expect(agents[0].where_ == "MEETING / 1")
    #expect(agents[1].state == nil)
    #expect(agents[1].index == nil)
    #expect(spaces == [Space(name: "MEETING", terminals: 3, agents: 2, hottest: .blocked)])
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
}
