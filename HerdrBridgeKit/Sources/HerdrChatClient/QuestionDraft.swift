import Foundation

/// 选择题作答草稿（stateless-bridge 11；Android `QuestionDraft.kt` 同语义）。
///
/// 单选 = 点谁选谁；多选 = 点一下切换；一题选了选项就清掉文字，打了文字就清掉选项。
/// 每题都有非空作答才 ``isComplete``，``responses`` 才非 nil（labels 按选项顺序）。
/// 分页：一次只显示 ``page`` 这一题，``previous()``/``next()`` 在两端夹住。
public struct QuestionDraft: Equatable, Sendable {
  public let questions: [Question]
  public private(set) var page = 0
  private var labels: [Set<String>]
  private var texts: [String]

  public init(questions: [Question]) {
    self.questions = questions
    labels = Array(repeating: [], count: questions.count)
    texts = Array(repeating: "", count: questions.count)
  }

  public func isSelected(question: Int, label: String) -> Bool {
    labels.indices.contains(question) && labels[question].contains(label)
  }

  public func text(question: Int) -> String {
    texts.indices.contains(question) ? texts[question] : ""
  }

  public mutating func toggle(question: Int, label: String) {
    guard questions.indices.contains(question),
      questions[question].options.contains(where: { $0.label == label })
    else { return }
    texts[question] = ""
    if !questions[question].multiSelect {
      labels[question] = [label]
    } else if labels[question].contains(label) {
      labels[question].remove(label)
    } else {
      labels[question].insert(label)
    }
  }

  public mutating func setText(question: Int, _ text: String) {
    guard questions.indices.contains(question) else { return }
    texts[question] = text
    if !text.isEmpty { labels[question] = [] }
  }

  public var hasPrevious: Bool { page > 0 }
  public var hasNext: Bool { page < questions.count - 1 }
  public var isLastPage: Bool { !hasNext }

  public mutating func previous() {
    if hasPrevious { page -= 1 }
  }

  public mutating func next() {
    if hasNext { page += 1 }
  }

  public func isAnswered(question: Int) -> Bool {
    guard questions.indices.contains(question) else { return false }
    return !texts[question].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !labels[question].isEmpty
  }

  public var isComplete: Bool { responses != nil }

  public var responses: [QuestionResponse]? {
    var result: [QuestionResponse] = []
    for (index, question) in questions.enumerated() {
      let text = texts[index]
      if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        result.append(QuestionResponse(index: index, labels: [], text: text))
      } else if !labels[index].isEmpty {
        let ordered = question.options.map(\.label).filter(labels[index].contains)
        result.append(QuestionResponse(index: index, labels: ordered, text: ""))
      } else {
        return nil
      }
    }
    return result
  }
}
