import Foundation
import HerdrBridgeKitProto

/// AI 条目里的块（投影层的内部形态；推给手机前经 ``toProto(_:)`` 映射成 proto 的 Part）。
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

/// 一个块 → 协议 Part（整串的 AI 条目）。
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
