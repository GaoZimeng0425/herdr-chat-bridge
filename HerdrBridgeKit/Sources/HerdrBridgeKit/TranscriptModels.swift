import Foundation
import HerdrBridgeKitProto

/// 归一化聊天消息（移植 bridge/src/transcript/types.ts，bridge 内部形态；
/// 推给手机前再映射成 proto 的 ChatMessage——见 ``toProto(_:)``）。
public enum ChatRole: String, Equatable, Sendable {
  case user
  case assistant
}

public struct ChatToolResult: Equatable, Sendable {
  public var ok: Bool
  public var preview: String

  public init(ok: Bool, preview: String) {
    self.ok = ok
    self.preview = preview
  }
}

public struct ChatToolCall: Equatable, Sendable {
  public var toolUseId: String
  public var name: String
  public var summary: String
  /// tool_result 事后挂回（未回填时缺省）
  public var result: ChatToolResult?
  /// MCP/外部 provider 执行（ZCode metadata.providerExecuted；nil=不标）。06 票。
  public var providerExecuted: Bool?

  public init(toolUseId: String, name: String, summary: String, result: ChatToolResult? = nil, providerExecuted: Bool? = nil) {
    self.toolUseId = toolUseId
    self.name = name
    self.summary = summary
    self.result = result
    self.providerExecuted = providerExecuted
  }
}

/// 思考块（Claude thinking block / ZCode reasoning part）。05 票。
public struct ChatThinking: Equatable, Sendable {
  /// 服务端截 2000 字+…（两源归一化统一额度）
  public var text: String
  /// 思考耗时（ZCode part time 差；Claude 无=nil）
  public var durationMs: Int64?

  public init(text: String, durationMs: Int64? = nil) {
    self.text = text
    self.durationMs = durationMs
  }
}

public enum ChatPart: Equatable, Sendable {
  case text(String)
  case tool(ChatToolCall)
  case reasoning(ChatThinking)
}

public struct ChatMsg: Equatable, Sendable {
  /// 首条记录的 uuid（assistant 按 message.id 合并后取最早一条）
  public var id: String
  public var terminal: String
  public var role: ChatRole
  /// ISO 时间，取首条记录的 timestamp
  public var ts: String
  public var parts: [ChatPart]
  /// 排队输入标记（jsonl 记录级 promptSource=="queued"；typed/缺省 = nil）。00 票。
  public var queued: Bool?

  public init(id: String, terminal: String, role: ChatRole, ts: String, parts: [ChatPart], queued: Bool? = nil) {
    self.id = id
    self.terminal = terminal
    self.role = role
    self.ts = ts
    self.parts = parts
    self.queued = queued
  }
}

/// 内部归一化消息 → 协议 ChatMessage（字段映射单点）。
public func toProto(_ m: ChatMsg) -> Herdr_Chat_V1_ChatMessage {
  .with {
    $0.id = m.id
    $0.terminal = m.terminal
    $0.role = m.role == .user ? .user : .assistant
    $0.ts = m.ts
    $0.parts = m.parts.map { part in
      switch part {
      case .text(let text):
        return .with { $0.text = text }
      case .tool(let call):
        return .with {
          $0.tool = .with {
            $0.toolUseID = call.toolUseId
            $0.name = call.name
            $0.summary = call.summary
            if let result = call.result {
              $0.result = .with {
                $0.ok = result.ok
                $0.preview = result.preview
              }
            }
            if let providerExecuted = call.providerExecuted { $0.providerExecuted = providerExecuted }
          }
        }
      case .reasoning(let thinking):
        return .with {
          $0.reasoning = .with {
            $0.text = thinking.text
            if let durationMs = thinking.durationMs { $0.durationMs = durationMs }
          }
        }
      }
    }
    $0.source = .claudeCode
    if let queued = m.queued { $0.queued = queued }  // 非 nil 透传（真源只有 true；缺省=普通输入）
  }
}
