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
  /// 任务变更：只有 TaskCreate / TaskUpdate 有（其余工具缺省）
  public var task: ChatTaskChange?

  public init(
    toolUseId: String, name: String, summary: String, result: ChatToolResult? = nil,
    task: ChatTaskChange? = nil
  ) {
    self.toolUseId = toolUseId
    self.name = name
    self.summary = summary
    self.result = result
    self.task = task
  }
}

/// 思考块（Claude thinking block）。05 票。
public struct ChatThinking: Equatable, Sendable {
  /// 服务端截 2000 字+…
  public var text: String

  public init(text: String) {
    self.text = text
  }
}

public enum ChatPart: Equatable, Sendable {
  case text(String)
  case tool(ChatToolCall)
  case reasoning(ChatThinking)
  /// 图片引用（message-model 08，只在新路的整串里出现）
  case image(ImageRefValue)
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
public func toProto(_ m: ChatMsg) -> Bridge_V1_ChatMessage {
  .with {
    $0.id = m.id
    $0.terminal = m.terminal
    $0.role = m.role == .user ? .user : .assistant
    $0.ts = m.ts
    $0.parts = m.parts.map(toProto)
    if let queued = m.queued { $0.queued = queued }  // 非 nil 透传（真源只有 true；缺省=普通输入）
  }
}

/// 一个块 → 协议 Part（旧 ChatMessage 与新整串的 AI 条目共用）。
func toProto(_ part: ChatPart) -> Bridge_V1_Part {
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
        switch call.task {
        case .created(let id, let title, let description):
          // 没编号的创建不上线：要读到结果那一行才有（定时看文件删掉后，重新打开会话才看得到）
          if let id, let number = Int32(exactly: id) {
            $0.taskCreated = .with {
              $0.id = number
              $0.title = title
              $0.description_p = description  // 生成码避开 CustomStringConvertible.description
            }
          }
        case .status(let id, let status):
          if let number = Int32(exactly: id) {
            $0.taskStatus = .with {
              $0.id = number
              $0.status = status
            }
          }
        case nil:
          break
        }
      }
    }
  case .reasoning(let thinking):
    return .with {
      $0.reasoning = .with { $0.text = thinking.text }
    }
  case .image(let ref):
    return .with { $0.image = toProto(ref) }
  }
}
