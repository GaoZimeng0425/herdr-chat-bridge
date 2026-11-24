import HerdrChatClient
import SwiftUI

/// 选择题卡体（stateless-bridge 11，DESIGN `question-panel` 行；Android `QuestionPanel.kt` 同形）：
/// 每题 = header 小签 + 问题 + 选项行（单选 ○/●、多选 ☐/☑，label + 说明）+ 自由文本框，
/// 多题纵排、超高内滚；每题答上才能「提交」。选项与文本互斥（``QuestionDraft``）。
struct QuestionCard: View {
  let questions: [Question]
  let error: String?
  let onSubmit: ([QuestionResponse]) -> Void

  @State private var draft: QuestionDraft

  init(questions: [Question], error: String?, onSubmit: @escaping ([QuestionResponse]) -> Void) {
    self.questions = questions
    self.error = error
    self.onSubmit = onSubmit
    _draft = State(initialValue: QuestionDraft(questions: questions))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          ForEach(Array(questions.enumerated()), id: \.offset) { index, question in
            block(index, question)
          }
        }
      }
      .frame(maxHeight: Theme.questionScrollMax)
      .fixedSize(horizontal: false, vertical: true)
      if let error {
        Text(error)
          .font(.caption)
          .foregroundStyle(Theme.stateWarn)
      }
      submit
    }
  }

  private func block(_ index: Int, _ question: Question) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        if !question.header.isEmpty {
          Text(question.header)
            .font(.caption2)
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: Theme.tagRadius).strokeBorder(Theme.textTertiary))
        }
        if question.multiSelect {
          Text("可多选").font(.caption2).foregroundStyle(Theme.textTertiary)
        }
      }
      Text(question.question)
        .font(.subheadline)
        .foregroundStyle(Theme.textPrimary)
      ForEach(question.options, id: \.label) { option in
        optionRow(index, question, option)
      }
      TextField(
        "或者直接输入…",
        text: Binding(get: { draft.text(question: index) }, set: { draft.setText(question: index, $0) }),
        axis: .vertical
      )
      .textFieldStyle(.plain)
      .lineLimit(1...4)
      .font(.subheadline)
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .background(Theme.surfaceEmphasis, in: RoundedRectangle(cornerRadius: Theme.confirmChoiceRadius))
    }
  }

  private func optionRow(_ index: Int, _ question: Question, _ option: QuestionOption) -> some View {
    let on = draft.isSelected(question: index, label: option.label)
    let mark = question.multiSelect ? (on ? "checkmark.square.fill" : "square") : (on ? "largecircle.fill.circle" : "circle")
    return Button {
      draft.toggle(question: index, label: option.label)
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        Image(systemName: mark)
          .foregroundStyle(on ? Theme.tint : Theme.textTertiary)
        VStack(alignment: .leading, spacing: 2) {
          Text(option.label)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(on ? Theme.tint : Theme.textPrimary)
          if !option.description.isEmpty {
            Text(option.description)
              .font(.caption)
              .foregroundStyle(Theme.textSecondary)
          }
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .background(Theme.surfaceEmphasis, in: RoundedRectangle(cornerRadius: Theme.confirmChoiceRadius))
      .contentShape(RoundedRectangle(cornerRadius: Theme.confirmChoiceRadius))
    }
    .buttonStyle(.plain)
  }

  private var submit: some View {
    let responses = draft.responses
    return Button {
      if let responses { onSubmit(responses) }
    } label: {
      Text(questions.count > 1 ? "提交 \(questions.count) 个回答" : "提交")
        .font(.footnote.weight(.semibold))
        .foregroundStyle(responses != nil ? Theme.tint : Theme.textTertiary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Theme.surfaceEmphasis, in: RoundedRectangle(cornerRadius: Theme.confirmChoiceRadius))
        .contentShape(RoundedRectangle(cornerRadius: Theme.confirmChoiceRadius))
    }
    .buttonStyle(.plain)
    .disabled(responses == nil)
  }
}
