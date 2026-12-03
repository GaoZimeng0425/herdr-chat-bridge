import Foundation
import HerdrBridgeKitProto
import Testing
@testable import HerdrChatClient

/// proto → 模型映射（07 票「协议类型零手写」的守门）。样例走生成类型
/// serializedData → 反序列化 → 映射的完整链（等于线上形态进 UI 前的全换算）。
@Suite struct ProtoMappingTests {

  func roundtrip(_ event: Bridge_V1_ProjectedEvent) throws -> Bridge_V1_ProjectedEvent {
    try Bridge_V1_ProjectedEvent(serializedData: event.serializedData())
  }

  @Test func projectedListRoundtrip() throws {
    let proto = Bridge_V1_ProjectedEvent.with {
      $0.list = .with {
        $0.entries = [
          .with {
            $0.id = "m1"
            $0.ts = "2026-11-21T10:00:00.000Z"
            $0.user = .with { $0.text = "第一句" }
          },
          .with {
            $0.id = "m2"
            $0.ts = "2026-11-21T10:00:01.000Z"
            $0.assistant = .with {
              $0.parts = [
                .with { $0.reasoning = .with { $0.text = "想一想" } },
                .with { $0.text = "答" },
                .with {
                  $0.tool = .with {
                    $0.toolUseID = "tu1"
                    $0.name = "Bash"
                    $0.summary = "ls"
                    $0.result = .with { $0.ok = true; $0.preview = "file" }
                  }
                },
              ]
            }
          },
        ]
        $0.more = true
      }
    }
    guard case .projectedList(let terminal, let entries, let more) = try ProtoMapping.projectedEvent(roundtrip(proto), terminal: "t1") else {
      Issue.record("应为 projectedList")
      return
    }
    #expect(terminal == "t1")
    #expect(more)
    #expect(entries == [
      ChatMessage(id: "m1", terminal: "t1", role: .user, ts: "2026-11-21T10:00:00.000Z", parts: [.text("第一句")]),
      ChatMessage(
        id: "m2", terminal: "t1", role: .assistant, ts: "2026-11-21T10:00:01.000Z",
        parts: [
          .reasoning(Thinking(text: "想一想")),
          .text("答"),
          .tool(ToolCall(toolUseID: "tu1", name: "Bash", summary: "ls", result: ToolResult(ok: true, preview: "file"))),
        ]),
    ])
  }

  /// 追加 / 改一条 / 确认卡 / 撤卡四种事件各自映射，terminal 取打开时的那个。
  @Test func appendedUpdatedPromptResolvedMap() throws {
    let entry = Bridge_V1_ProjectedEntry.with {
      $0.id = "a1"
      $0.assistant = .with { $0.parts = [.with { $0.text = "说" }] }
    }
    let expected = ChatMessage(id: "a1", terminal: "t1", role: .assistant, parts: [.text("说")])
    #expect(try ProtoMapping.projectedEvent(roundtrip(.with { $0.appended = entry }), terminal: "t1")
      == .projectedAppended(terminal: "t1", entry: expected))
    #expect(try ProtoMapping.projectedEvent(roundtrip(.with { $0.updated = entry }), terminal: "t1")
      == .projectedUpdated(terminal: "t1", entry: expected))
    let shown = try ProtoMapping.projectedEvent(
      roundtrip(.with {
        $0.prompt = .with {
          $0.requestID = "r1"
          $0.createdAt = 9
          $0.permission = .with { $0.toolName = "Bash"; $0.summary = "rm x"; $0.description_p = "删文件" }
        }
      }), terminal: "t1")
    #expect(shown == .promptShown(prompt: Prompt(
      terminal: "t1", requestId: "r1", createdAt: 9,
      content: .permission(toolName: "Bash", summary: "rm x", description: "删文件"))))
    let resolved = try ProtoMapping.projectedEvent(
      roundtrip(.with { $0.resolved = .with { $0.requestID = "r1"; $0.outcome = .answeredElsewhere } }), terminal: "t1")
    #expect(resolved == .promptResolved(terminal: "t1", requestId: "r1"))
  }

  /// 提示行（已压缩 / 打断 / API 出错）与未设置 kind 的条目 iOS 不显示：从整串里滤掉，追加 / 改一条直接丢。
  @Test func noticeAndEmptyEntriesAreSkipped() throws {
    let notice = Bridge_V1_ProjectedEntry.with { $0.id = "n1"; $0.notice = .with { $0.kind = .interrupted } }
    let empty = Bridge_V1_ProjectedEntry.with { $0.id = "e1" }
    let user = Bridge_V1_ProjectedEntry.with { $0.id = "u1"; $0.user = .with { $0.text = "问" } }
    let listed = try ProtoMapping.projectedEvent(
      roundtrip(.with { $0.list = .with { $0.entries = [notice, user, empty] } }), terminal: "t1")
    #expect(listed == .projectedList(
      terminal: "t1", entries: [ChatMessage(id: "u1", terminal: "t1", role: .user, parts: [.text("问")])], more: false))
    #expect(try ProtoMapping.projectedEvent(roundtrip(.with { $0.appended = notice }), terminal: "t1") == nil)
    #expect(try ProtoMapping.projectedEvent(roundtrip(.with { $0.updated = empty }), terminal: "t1") == nil)
  }

  /// 图片（message-model 08）iOS 不跟：用户气泡里的图片引用不进正文；AI 条目里的图片块跳过，其余块照常。
  @Test func imagesAreSkippedAndTheRestKept() throws {
    let ref = Bridge_V1_ImageRef.with { $0.rowID = "row1"; $0.block = 1; $0.mediaType = "image/png"; $0.bytes = 10 }
    let user = Bridge_V1_ProjectedEntry.with {
      $0.id = "u1"
      $0.user = .with { $0.text = "看图"; $0.images = [ref] }
    }
    let assistant = Bridge_V1_ProjectedEntry.with {
      $0.id = "a1"
      $0.assistant = .with { $0.parts = [.with { $0.image = ref }, .with { $0.text = "看到了" }] }
    }
    let mapped = try ProtoMapping.projectedEvent(
      roundtrip(.with { $0.list = .with { $0.entries = [user, assistant] } }), terminal: "t1")
    #expect(mapped == .projectedList(terminal: "t1", entries: [
      ChatMessage(id: "u1", terminal: "t1", role: .user, parts: [.text("看图")]),
      ChatMessage(id: "a1", terminal: "t1", role: .assistant, parts: [.text("看到了")]),
    ], more: false))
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
          $0.branch = "feature/si-01"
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
    #expect(agents[0].branch == "feature/si-01")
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
    #expect(ProtoMapping.agentState(.blocked) == .blocked)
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
    #expect(ProtoMapping.projectedEvent(Bridge_V1_ProjectedEvent(), terminal: "t1") == nil)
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

  /// 进行中区域（接字 / 整段重设）iOS 不显示：两种一律跳过（nil），不变成别的事件。
  @Test func liveEventsAreSkippedWithoutBecomingOtherEvents() throws {
    let lives: [Bridge_V1_ProjectedEvent] = [
      .with { $0.liveDelta = .with { $0.id = "b1"; $0.text = "你好" } },
      .with {
        $0.liveReset = .with {
          $0.blocks = [.with { $0.id = "b1"; $0.text = "你好" }, .with { $0.id = "u"; $0.user = .with { $0.text = "发" } }]
          $0.cursor = .with { $0.replying = true; $0.liveBlockID = "b1" }
        }
      },
      .with { $0.liveReset = .init() },
    ]
    for live in lives {
      #expect(ProtoMapping.projectedEvent(try roundtrip(live), terminal: "t1") == nil, "\(live)")
    }
  }

  /// 整串里带的进行中区域（list.live）不影响整串本身的映射。
  @Test func listWithLiveStateStillMaps() throws {
    let proto = Bridge_V1_ProjectedEvent.with {
      $0.list = .with {
        $0.entries = [.with { $0.id = "m1"; $0.user = .with { $0.text = "问" } }]
        $0.live = .with {
          $0.blocks = [.with { $0.id = "b1"; $0.text = "答到一半" }]
          $0.cursor = .with { $0.replying = true; $0.liveBlockID = "b1" }
        }
      }
    }
    guard case .projectedList(let terminal, let entries, _) = try ProtoMapping.projectedEvent(roundtrip(proto), terminal: "t1") else {
      Issue.record("应为 projectedList")
      return
    }
    #expect(terminal == "t1")
    #expect(entries.map(\.id) == ["m1"])
  }

  /// 向后兼容的底线：对端以后再加事件（这里手拼 kind 的 8 号分支），客户端当未知事件跳过，
  /// 解包不失败——旧版 iOS 就是靠这一条不受新事件影响。
  @Test func eventKindFromANewerBridgeIsSkippedNotFatal() throws {
    // 线上字节：ProjectedEvent 的 8 号字段（长度 0 的子消息）——现在的协议里没有它
    let newer = try Bridge_V1_ProjectedEvent(serializedData: Data([0x42, 0x00]))
    #expect(newer.kind == nil)
    #expect(ProtoMapping.projectedEvent(newer, terminal: "t1") == nil)
  }

  /// 条目 kind 来自更新的对端（ProjectedEntry 的 9 号字段）：整条丢弃，不崩。
  @Test func entryKindFromANewerBridgeIsSkipped() throws {
    let newer = try Bridge_V1_ProjectedEntry(serializedData: Data([0x0A, 0x02, 0x69, 0x64, 0x4A, 0x00]))
    #expect(newer.id == "id")
    #expect(newer.kind == nil)
    #expect(ProtoMapping.entry(newer, terminal: "t1") == nil)
  }
}
