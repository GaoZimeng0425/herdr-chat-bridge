import Foundation
import HerdrBridgeKitProto

// zcode-agent 票 02：ZCode 会话 → Agent/Space/消息视图的纯函数层。
// 规则出处 .scratch/zcode-agent/spec.md「Implementation Decisions」；快照语义，
// 增量（sequence 游标轮询）是 03 票。

/// 列表/状态派生的活跃窗口：presence 存在的会话无条件进列表；
/// 无 presence 的看 7 天内更新（spec US9）。
public let zcodeListWindowMs: Int64 = 7 * 24 * 3600 * 1000

/// 回合在途判定（2026-11-21 活体验证，替代时间窗近似——UI 的流式光标/停止键
/// 跟着 working 走，窗口判定让结束后的会话最多误亮 5 分钟被用户抓包）：
/// 最后一条消息是 user = 已提交在途（并发写排队，spike 04 结论）；assistant 且
/// `data.finish` 未落（NULL）= 正在流式；`finish == "tool-calls"` = 回合中工具
/// 间隙；其余 finish 值（stop/completed/interrupted/length/skipped/…）= 已收尾。
public func zcodeTurnInFlight(lastRole: String?, lastFinish: String?) -> Bool {
  switch lastRole {
  case "user": return true
  case "assistant": return lastFinish == nil || lastFinish == "tool-calls"
  default: return false
  }
}

/// 状态派生（spec 拍板）：等桌面确认（pendingAsk）= blocked；presence 有活进程 +
/// 回合在途 = working；presence 退场 = done/idle 按 last_outcome。
/// blocked 信号源（05 票终审，2026-11-22）：tool_usage 观测镜像 approval_status=
/// 'requested' 且 status='running'——Desktop 等权限/等用户答话的唯一落库痕迹；
/// 手机驱动的回合（`-p` spawn，缺省 yolo）永不触发。presence 前置 = 僵尸行过滤
/// （runtime 死于等待时 resolution 永不落笔）。机制与复现见
/// `.scratch/zcode-agent/issues/05-zcode-permission.md`。
public func deriveZcodeState(
  presence: Bool,
  turnInFlight: Bool,
  lastOutcome: String?,
  pendingAsk: Bool = false
) -> Herdr_Chat_V1_AgentState {
  if pendingAsk, presence { return .blocked }
  if presence {
    return turnInFlight ? .working : .idle
  }
  switch lastOutcome {
  case "completed", "interrupted": return .done
  case "error": return .error
  default: return .idle
  }
}

/// 只通知卡片文案（05 票）：ChatPrompt.screen 的 zcode 形态。options 恒空
/// （代答不可行，mini-spike 三路全死），「来源 + 不能代答」写进首行自证；
/// 内容按工具摘要行呈现（票面拍板：不 dump 结构化数据）——AskUserQuestion
/// 展示问题与选项标签（等待期 part 已落库，实测形状 state.input.questions[]），
/// 其余工具取 state.title / 常见入参（command/file_path/description）首值，
/// part 缺席（部分工具等收尾才写 part）退化为工具名行。未知形状静默降级。
public func zcodeAskScreen(ask: ZcPendingAsk, partData: String?, extraCount: Int = 0) -> String {
  var lines = ["ZCode 等桌面确认（手机不能代答）"]
  if let object = partData.flatMap({ HcJSON.parse(Data($0.utf8)) })?.object {
    let state = object["state"]?.object ?? [:]
    let input = state["input"]?.object ?? [:]
    if let questions = input["questions"]?.array,
       let first = questions.first?.object {
      let question = first["question"]?.string ?? ""
      if !question.isEmpty { lines.append("问题：" + truncateZcode(question, limit: 300)) }
      let labels = (first["options"]?.array ?? []).compactMap { $0.object?["label"]?.string }
      if !labels.isEmpty { lines.append("选项：" + labels.joined(separator: " / ")) }
    } else {
      let summary = input["command"]?.string ?? input["file_path"]?.string
        ?? input["description"]?.string ?? state["title"]?.string
      if let summary, !summary.isEmpty {
        lines.append("工具：\(ask.tool) — " + truncateZcode(summary, limit: 200))
      } else {
        lines.append("工具：\(ask.tool)")
      }
    }
  } else {
    lines.append("工具：\(ask.tool)")
  }
  if extraCount > 0 { lines.append("（另有 \(extraCount) 项待确认）") }
  return lines.joined(separator: "\n")
}

/// ZCode 会话 → 协议 Agent（字段对照 ``toAgent(_:hasTranscript:)`` 的 hc 侧）。
/// where/space 取 directory 尾段（hc 的 where 是人读短标签，全路径太长）；
/// turn 用 user 消息数替身；transcript 恒可读（同一 db）。
public func toZcodeAgent(
  _ s: ZcSessionRow,
  state: Herdr_Chat_V1_AgentState,
  turnCount: Int
) -> Herdr_Chat_V1_Agent {
  let short = s.directory.split(separator: "/").last.map(String.init) ?? ""
  let name = short.isEmpty ? "—" : short
  return .with {
    $0.terminal = s.id
    $0.title = s.title
    $0.where = name
    $0.space = name
    $0.cwd = s.directory
    $0.app = "zcode"
    $0.state = state
    $0.stateSince = s.timeUpdated
    $0.turn = Int32(turnCount)
    $0.withTranscript = true
    $0.source = .zcode
  }
}

/// zcode 侧空间聚合（按 cwd 尾段分组；spec「ZCode 会话按其 cwd 进 Spaces 分组」）。
/// 语义对齐 ``toSpaces(_:)``：hottest 按 blocked > working > idle > done > error；
/// 会话即终端——空间计数 = 落进该目录的活跃会话数。
public func zcodeSpaces(_ entries: [(name: String, state: Herdr_Chat_V1_AgentState)]) -> [Herdr_Chat_V1_Space] {
  let rank: [Herdr_Chat_V1_AgentState] = [.blocked, .working, .idle, .done, .error]
  func hotter(_ a: Herdr_Chat_V1_AgentState, _ b: Herdr_Chat_V1_AgentState) -> Herdr_Chat_V1_AgentState {
    let ra = rank.firstIndex(of: a) ?? rank.count
    let rb = rank.firstIndex(of: b) ?? rank.count
    return ra <= rb ? a : b
  }

  var order: [String] = []
  var byName: [String: (count: Int32, hottest: Herdr_Chat_V1_AgentState)] = [:]
  for (name, state) in entries {
    if byName[name] == nil { order.append(name) }
    var entry = byName[name] ?? (count: 0, hottest: .unspecified)
    entry.count += 1
    entry.hottest = entry.hottest == .unspecified ? state : hotter(entry.hottest, state)
    byName[name] = entry
  }
  return order.map { name in
    let entry = byName[name]!
    return .with {
      $0.name = name
      $0.terminals = entry.count
      $0.agents = entry.count
      $0.hottest = entry.hottest
    }
  }
}

/// 合并两侧空间视图（MultiAgentSource 用）：同名空间计数相加、hottest 取更热；
/// 顺序 = 主侧（hc）序在前，次侧新名追加。hc 与 zcode 指向同一目录时归并为
/// 一个空间——用户心智里空间=目录。
public func mergeSpaces(
  _ primary: [Herdr_Chat_V1_Space], _ secondary: [Herdr_Chat_V1_Space]
) -> [Herdr_Chat_V1_Space] {
  let rank: [Herdr_Chat_V1_AgentState] = [.blocked, .working, .idle, .done, .error]
  func hotter(_ a: Herdr_Chat_V1_AgentState, _ b: Herdr_Chat_V1_AgentState) -> Herdr_Chat_V1_AgentState {
    if a == .unspecified { return b }
    if b == .unspecified { return a }
    let ra = rank.firstIndex(of: a) ?? rank.count
    let rb = rank.firstIndex(of: b) ?? rank.count
    return ra <= rb ? a : b
  }

  var merged: [String: Herdr_Chat_V1_Space] = [:]
  var order: [String] = []
  for space in primary + secondary {
    if merged[space.name] == nil { order.append(space.name) }
    if var existing = merged[space.name] {
      existing.terminals += space.terminals
      existing.agents += space.agents
      existing.hottest = hotter(existing.hottest, space.hottest)
      merged[space.name] = existing
    } else {
      merged[space.name] = space
    }
  }
  return order.compactMap { merged[$0] }
}

/// ZCode 库消息 → 归一化 ChatMsg（易碎模块纪律：未知 part 类型静默跳过不抛错）。
/// text → 文本块（空白跳过）；tool → 工具块（state.status completed/error 回填
/// result，running/其它不回填）；reasoning → 思考块（text 截 2000、时长=part
/// time 差；05 票）；step-*/timeline/compaction/file 跳过。
/// 零有效 part 的消息整条跳过。
public func normalizeZcodeMessages(
  _ messages: [ZcMessageRow],
  partsByMessage: [String: [ZcPartRow]],
  terminal: String
) -> [ChatMsg] {
  var out: [ChatMsg] = []
  for message in messages {
    guard let role = message.role == "user" ? ChatRole.user : message.role == "assistant" ? ChatRole.assistant : nil
    else { continue }
    var parts: [ChatPart] = []
    for part in partsByMessage[message.id] ?? [] {
      guard let data = HcJSON.parse(Data(part.data.utf8))?.object else { continue }
      switch data["type"]?.string {
      case "text":
        let text = data["text"]?.string ?? ""
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          parts.append(.text(text))
        }
      case "tool":
        parts.append(.tool(toolCall(data)))
      case "reasoning":
        let text = data["text"]?.string ?? ""
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          parts.append(.reasoning(ChatThinking(
            text: truncateZcode(text, limit: 2_000),
            durationMs: thinkingDurationMs(part)
          )))
        }
      default:
        continue
      }
    }
    if !parts.isEmpty {
      out.append(ChatMsg(
        id: message.id,
        terminal: terminal,
        role: role,
        ts: zcodeIsoTs(message.timeCreated),
        parts: parts
      ))
    }
  }
  return out
}

/// tool part.data → ChatToolCall。summary 优先 state.title（ZCode 自带的工具行
/// 标题），preview 截 500（对齐 ``resultPreview(_:)`` 的额度）；
/// metadata.providerExecuted 透传（MCP/外部 provider 执行标识，06 票）。
private func toolCall(_ data: [String: HcJSON]) -> ChatToolCall {
  let state = data["state"]?.object ?? [:]
  let status = state["status"]?.string
  var result: ChatToolResult?
  if status == "completed" {
    result = ChatToolResult(ok: true, preview: zcodePreview(state["output"]))
  } else if status == "error" {
    result = ChatToolResult(ok: false, preview: zcodePreview(state["error"]))
  }
  return ChatToolCall(
    toolUseId: data["callID"]?.string ?? "",
    name: data["tool"]?.string ?? "",
    summary: truncateZcode(state["title"]?.string ?? data["tool"]?.string ?? "", limit: 80),
    result: result,
    providerExecuted: data["metadata"]?.object?["providerExecuted"]?.bool
  )
}

/// reasoning part 的思考耗时：part 行 time 差（创建=开始写、更新=收笔）；
/// 快照老路径无时间字段 → nil（UI 显「已思考」不带 Ns）。
private func thinkingDurationMs(_ part: ZcPartRow) -> Int64? {
  guard let created = part.timeCreated, let updated = part.timeUpdated else { return nil }
  return updated - created
}

private func zcodePreview(_ content: HcJSON?) -> String {
  let text = content?.string ?? ""
  return truncateZcode(text, limit: 500)
}

private func truncateZcode(_ s: String, limit: Int) -> String {
  s.count > limit ? String(s.prefix(limit)) + "…" : s
}

/// epoch 毫秒 → ISO 8601（毫秒精度，对齐 Claude jsonl 的 timestamp 形状）。
public func zcodeIsoTs(_ ms: Int64) -> String {
  let seconds = Double(ms) / 1000
  let date = Date(timeIntervalSince1970: seconds)
  let formatter = ISO8601DateFormatter()
  formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
  return formatter.string(from: date)
}
