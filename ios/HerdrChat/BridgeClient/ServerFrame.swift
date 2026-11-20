import Foundation

// bridge ↔ 手机 协议 v1 的线上类型，契约见仓库 docs/protocol.md。
// fixtures 在 protocol/fixtures/，两端测试 + bridge 共用同一份样本。

enum ServerFrame: Decodable, Sendable {
    case authOk(bridgeVersion: String, hcVersion: String)
    case agents(rid: Int?, agents: [Agent])
    case agentUpdate(agent: Agent)
    case spaces(rid: Int?, spaces: [SpaceInfo])
    case agentGone(terminal: String)
    case chatMessages(rid: Int, terminal: String, messages: [ChatMessage], hasMore: Bool)
    case chatAppend(terminal: String, message: ChatMessage)
    case chatUpdate(terminal: String, message: ChatMessage)
    case chatReset(terminal: String)
    case prompt(terminal: String, screen: String, options: [PromptOption])
    case ack(rid: Int, ok: Bool, error: AckError?)

    private enum CodingKeys: String, CodingKey {
        case t, rid, agents, agent, terminal, message, messages, hasMore, spaces
        case bridgeVersion, hcVersion, screen, options, ok, error
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .t) {
        case "auth.ok":
            self = .authOk(
                bridgeVersion: try c.decode(String.self, forKey: .bridgeVersion),
                hcVersion: try c.decode(String.self, forKey: .hcVersion))
        case "spaces":
            self = .spaces(
                rid: try c.decodeIfPresent(Int.self, forKey: .rid),
                spaces: try c.decode([SpaceInfo].self, forKey: .spaces))
        case "agents":
            self = .agents(
                rid: try c.decodeIfPresent(Int.self, forKey: .rid),
                agents: try c.decodeIfPresent([Agent].self, forKey: .agents) ?? [])
        case "agent.update":
            self = .agentUpdate(agent: try c.decode(Agent.self, forKey: .agent))
        case "agent.gone":
            self = .agentGone(terminal: try c.decode(String.self, forKey: .terminal))
        case "chat.messages":
            self = .chatMessages(
                rid: try c.decode(Int.self, forKey: .rid),
                terminal: try c.decode(String.self, forKey: .terminal),
                messages: try c.decodeIfPresent([ChatMessage].self, forKey: .messages) ?? [],
                hasMore: try c.decodeIfPresent(Bool.self, forKey: .hasMore) ?? false)
        case "chat.append":
            self = .chatAppend(
                terminal: try c.decode(String.self, forKey: .terminal),
                message: try c.decode(ChatMessage.self, forKey: .message))
        case "chat.update":
            self = .chatUpdate(
                terminal: try c.decode(String.self, forKey: .terminal),
                message: try c.decode(ChatMessage.self, forKey: .message))
        case "chat.reset":
            self = .chatReset(terminal: try c.decode(String.self, forKey: .terminal))
        case "prompt":
            self = .prompt(
                terminal: try c.decode(String.self, forKey: .terminal),
                screen: try c.decodeIfPresent(String.self, forKey: .screen) ?? "",
                options: try c.decodeIfPresent([PromptOption].self, forKey: .options) ?? [])
        case "ack":
            self = .ack(
                rid: try c.decode(Int.self, forKey: .rid),
                ok: try c.decode(Bool.self, forKey: .ok),
                error: try c.decodeIfPresent(AckError.self, forKey: .error))
        case let unknown:
            throw DecodingError.dataCorrupted(.init(
                codingPath: [CodingKeys.t],
                debugDescription: "未知帧类型 \(unknown)"))
        }
    }
}

struct Agent: Decodable, Equatable, Identifiable, Sendable {
    var id: String { terminal }
    let terminal: String
    let title: String?
    /// 线上字段名是 `where`（Swift 关键字），映射为 location
    let location: String?
    let cwd: String?
    let app: String?
    let state: String?
    let stateSince: Int?
    let turn: Int?
    let hasTranscript: Bool?
    // v1.1：Herdr 概念透传（pinned/space/seen 来自 herdr.* labels，helpers 来自 status.records，index 为自定义看板 label）
    let pinned: Bool?
    let space: String?
    let helpers: Int?
    let seen: Int?
    let index: String?

    private enum CodingKeys: String, CodingKey {
        case terminal, title, cwd, app, state, turn, hasTranscript, pinned, space, helpers, seen, index
        case location = "where"
        case stateSince
    }
}

/// 协议 v1.2 的 Space（含无 agent 的空间）。
struct SpaceInfo: Decodable, Equatable, Identifiable, Sendable {
    var id: String { name }
    let name: String
    let terminals: Int?
    let agents: Int?
    let hottest: String?
}

struct ChatMessage: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let terminal: String?
    let role: String
    let ts: String?
    let parts: [Part]?

    private enum CodingKeys: String, CodingKey { case id, terminal, role, ts, parts }
}

enum Part: Decodable, Equatable, Sendable {
    case text(String)
    case tool(toolUseId: String, name: String, summary: String, result: ToolResult?)

    private enum CodingKeys: String, CodingKey {
        case kind, text, toolUseId, name, summary, result
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "text":
            self = .text(try c.decode(String.self, forKey: .text))
        case "tool":
            self = .tool(
                toolUseId: try c.decode(String.self, forKey: .toolUseId),
                name: try c.decode(String.self, forKey: .name),
                summary: try c.decode(String.self, forKey: .summary),
                result: try c.decodeIfPresent(ToolResult.self, forKey: .result))
        case let unknown:
            throw DecodingError.dataCorrupted(.init(
                codingPath: [CodingKeys.kind],
                debugDescription: "未知 part 类型 \(unknown)"))
        }
    }
}

struct ToolResult: Decodable, Equatable, Sendable {
    let ok: Bool
    let preview: String?
}

struct PromptOption: Decodable, Equatable, Sendable {
    let label: String
    let keys: [String]
}

struct AckError: Decodable, Equatable, Sendable {
    let code: String
    let message: String?
}
