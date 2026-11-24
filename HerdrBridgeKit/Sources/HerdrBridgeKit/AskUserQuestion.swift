import Foundation
import GRPCCore
import HerdrBridgeKitProto

/// AskUserQuestion 的入参与作答翻译（stateless-bridge 11，格式见 01 spike §4）。
///
/// 入参 `tool_input.questions[]`：`{question, header, options:[{label, description}], multiSelect}`。
/// 作答 = hook decision `allow` + `updatedInput`：原入参加 `answers{问题原文: 答案}`；
/// 单选 = label，多选 = labels 按选项顺序以 ", " 连接，自由文本原样。
enum AskUserQuestion {

  static let toolName = "AskUserQuestion"

  /// 入参 → 卡片上的问题结构。不是 AskUserQuestion 或形状认不出（没有可答的问题）= nil，
  /// 调用方退回工具权限卡（易碎逻辑：未知格式不报错）。
  static func prompt(toolName: String, input: HcJSON) -> Bridge_V1_QuestionPrompt? {
    guard toolName == Self.toolName, let items = input["questions"]?.array else { return nil }
    let questions = items.compactMap(question)
    guard !questions.isEmpty, questions.count == items.count else { return nil }
    return .with { $0.questions = questions }
  }

  private static func question(_ item: HcJSON) -> Bridge_V1_Question? {
    guard let text = item["question"]?.string, !text.isEmpty else { return nil }
    return .with {
      $0.question = text
      $0.header = item["header"]?.string ?? ""
      $0.multiSelect = item["multiSelect"]?.bool ?? false
      $0.options = (item["options"]?.array ?? []).compactMap { option in
        guard let label = option["label"]?.string, !label.isEmpty else { return nil }
        return .with {
          $0.label = label
          $0.description_p = option["description"]?.string ?? ""
        }
      }
    }
  }

  /// 设备作答 → `updatedInput`（原入参 + answers）。不完整、重复、越界、label 不在选项里、
  /// 单选多给、选项与文本同给或都空 → INVALID_ARGUMENT（不动挂起）。
  static func updatedInput(
    original: HcJSON, questions: Bridge_V1_QuestionPrompt, answer: Bridge_V1_QuestionAnswer
  ) throws -> HcJSON {
    var answers: [String: HcJSON] = [:]
    var seen: Set<Int32> = []
    for response in answer.responses {
      let index = Int(response.index)
      guard questions.questions.indices.contains(index), seen.insert(response.index).inserted else {
        throw invalid("问题下标 \(response.index) 越界或重复")
      }
      let question = questions.questions[index]
      answers[question.question] = .string(try value(of: response, for: question))
    }
    guard seen.count == questions.questions.count else {
      throw invalid("还有 \(questions.questions.count - seen.count) 个问题没答")
    }
    guard case .object(var fields) = original else { throw invalid("原入参不是对象") }
    fields["answers"] = .object(answers)
    return .object(fields)
  }

  private static func value(of response: Bridge_V1_QuestionResponse, for question: Bridge_V1_Question) throws -> String {
    let text = response.text.trimmingCharacters(in: .whitespacesAndNewlines)
    switch (text.isEmpty, response.labels.isEmpty) {
    case (false, true):
      return response.text
    case (true, false):
      let chosen = Set(response.labels)
      let known = question.options.map(\.label)
      guard chosen.isSubset(of: known), chosen.count == response.labels.count else {
        throw invalid("「\(question.question)」的选项不在列表里或重复")
      }
      guard question.multiSelect || chosen.count == 1 else {
        throw invalid("「\(question.question)」是单选")
      }
      return known.filter(chosen.contains).joined(separator: ", ")
    default:
      throw invalid("「\(question.question)」要么选选项、要么填文字")
    }
  }

  private static func invalid(_ reason: String) -> RPCError {
    RPCError(code: .invalidArgument, message: "bad_request: 选择题作答不合法：\(reason)")
  }
}
