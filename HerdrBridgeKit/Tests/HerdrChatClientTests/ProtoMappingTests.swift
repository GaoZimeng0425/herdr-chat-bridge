import Foundation
import HerdrBridgeKitProto
import Testing
@testable import HerdrChatClient

/// proto → 模型映射（07 票「协议类型零手写」的守门）。样例走生成类型
/// serializedData → 反序列化 → 映射的完整链（等于线上形态进 UI 前的全换算）。
@Suite struct ProtoMappingTests {

  func roundtrip(_ event: Herdr_Chat_V1_ChatEvent) throws -> Herdr_Chat_V1_ChatEvent {
    try Herdr_Chat_V1_ChatEvent(serializedData: event.serializedData())
  }

  @Test func chatSnapshotRoundtrip() throws {
    let proto = Herdr_Chat_V1_ChatEvent.with {
      $0.snapshot = .with {
        $0.messages = [
          Herdr_Chat_V1_ChatMessage.with {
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
          Herdr_Chat_V1_ChatMessage.with {
            $0.id = "m2"
            $0.role = .assistant
            $0.parts = [.with { $0.text = "答" }]
          },
        ]
        $0.more = true
      }
    }
    guard case .chatSnapshot(let terminal, let messages, let more) = try ProtoMapping.chatEvent(roundtrip(proto), terminal: "t1") else {
      Issue.record("应为 chatSnapshot")
      return
    }
    #expect(terminal == "t1")
    #expect(more)
    #expect(messages.count == 2)
    #expect(messages[0].parts == [.text("第一句"), .tool(ToolCall(toolUseID: "tu1", name: "Bash", summary: "ls", result: ToolResult(ok: true, preview: "file")))])
    #expect(messages[1].role == .assistant)
  }

  @Test func agentFieldsAndOptionals() throws {
    let proto = Herdr_Chat_V1_AgentSnapshot.with {
      $0.agents = [
        Herdr_Chat_V1_Agent.with {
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
        Herdr_Chat_V1_Agent.with {
          $0.terminal = "t2"  // 全缺省：UNSPECIFIED 状态、无 index
        },
      ]
      $0.spaces = [
        Herdr_Chat_V1_Space.with {
          $0.name = "MEETING"
          $0.terminals = 3
          $0.agents = 2
          $0.hottest = .blocked
        }
      ]
    }
    let decoded = try Herdr_Chat_V1_AgentSnapshot(serializedData: proto.serializedData())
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

  @Test func sourceDecodingFollowsAndroidConvention() throws {
    // 07 票：zcode 显式解码；UNSPECIFIED 按 claude（迁移期旧 bridge 不带 source）
    let proto = Herdr_Chat_V1_AgentSnapshot.with {
      $0.agents = [
        Herdr_Chat_V1_Agent.with {
          $0.terminal = "sess_1"
          $0.source = .zcode
        },
        Herdr_Chat_V1_Agent.with {
          $0.terminal = "t1"  // source 未带（proto3 缺省 UNSPECIFIED）
        },
        Herdr_Chat_V1_Agent.with {
          $0.terminal = "t2"
          $0.source = .claudeCode
        },
      ]
    }
    let decoded = try Herdr_Chat_V1_AgentSnapshot(serializedData: proto.serializedData())
    guard case .agentsSnapshot(let agents, _) = ProtoMapping.watchEvent(.with { $0.snapshot = decoded }) else {
      Issue.record("应为 agentsSnapshot")
      return
    }
    #expect(agents.map(\.source) == [.zcode, .claude, .claude])
  }

  @Test func unknownEnumMapsToNil() {
    // 服务端比客户端新：未知枚举值 → nil（跳过不报错）
    #expect(ProtoMapping.agentState(.UNRECOGNIZED(99)) == nil)
    #expect(ProtoMapping.agentState(.unspecified) == nil)
    #expect(ProtoMapping.role(.UNRECOGNIZED(42)) == nil)
    // 未知 role 的整条消息丢弃
    var m = Herdr_Chat_V1_ChatMessage()
    m.id = "m1"
    m.role = .UNRECOGNIZED(7)
    #expect(ProtoMapping.chatMessage(m) == nil)
  }

  @Test func unknownOneofSkipped() {
    // kind=nil（proto3 oneof 未设置 / 未知分支落 unknownFields）：事件丢弃
    #expect(ProtoMapping.chatEvent(Herdr_Chat_V1_ChatEvent(), terminal: "t1") == nil)
    #expect(ProtoMapping.watchEvent(Herdr_Chat_V1_AgentEvent()) == nil)
  }

  @Test func toolWithoutResultKeepsNil() throws {
    let proto = Herdr_Chat_V1_Part.with {
      $0.tool = .with {
        $0.toolUseID = "tu9"
        $0.name = "Read"
        $0.summary = "读文件"
        // result 未回填
      }
    }
    let decoded = try Herdr_Chat_V1_Part(serializedData: proto.serializedData())
    #expect(
      ProtoMapping.part(decoded) == .tool(ToolCall(toolUseID: "tu9", name: "Read", summary: "读文件", result: nil)))
  }

  @Test func historyPageMapsMessages() {
    let reply = Herdr_Chat_V1_HistoryReply.with {
      $0.messages = [
        Herdr_Chat_V1_ChatMessage.with { $0.id = "old1"; $0.role = .user; $0.parts = [.with { $0.text = "旧消息" }] }
      ]
      $0.more = false
    }
    guard case .historyPage(_, let messages, let more) = ProtoMapping.historyPage(reply, terminal: "t1") else {
      Issue.record("应为 historyPage")
      return
    }
    #expect(messages.map(\.id) == ["old1"])
    #expect(!more)
  }
}
