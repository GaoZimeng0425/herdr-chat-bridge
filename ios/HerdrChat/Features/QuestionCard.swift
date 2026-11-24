import HerdrChatClient
import SwiftUI

/// 选择题卡体（stateless-bridge 11，DESIGN `question-panel` 行；Android `QuestionPanel.kt` 同形）：
/// 分页一次一题（多题时标题行右端「‹ 1/2 ›」切换）：header 小签 + 问题 + 选项行（单选 ○/●、
/// 多选 ☐/☑，label + 说明）+ 自由文本框，超高内滚；底部键非末题 =「下一题」（本题答了才可点），
/// 末题 =「提交」（每题都答了才可点）。选项与文本互斥（``QuestionDraft``）。
struct QuestionCard<Header: View>: View {
  let questions: [Question]
  let error: String?
  let header: Header
  let onSubmit: ([QuestionResponse]) -> Void

  @State private var draft: QuestionDraft

  init(questions: [Question], error: String?, header: Header, onSubmit: @escaping ([QuestionResponse]) -> Void) {
    self.questions = questions
    self.error = error
    self.header = header
    self.onSubmit = onSubmit
    _draft = State(initialValue: QuestionDraft(questions: questions))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        header
        Spacer(minLength: 8)
        if questions.count > 1 { pager }
      }
      ScrollView {
        block(draft.page, questions[draft.page])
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

  /// 标题行右端翻页「‹ 1/2 ›」：两端的箭头置灰不可点。
  private var pager: some View {
    HStack(spacing: 2) {
      arrow("chevron.left", enabled: draft.hasPrevious) { draft.previous() }
      Text("\(draft.page + 1)/\(questions.count)")
        .font(.caption)
        .foregroundStyle(Theme.textSecondary)
      arrow("chevron.right", enabled: draft.hasNext) { draft.next() }
    }
  }

  private func arrow(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.footnote.weight(.semibold))
        .foregroundStyle(enabled ? Theme.textPrimary : Theme.textTertiary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .contentShape(RoundedRectangle(cornerRadius: Theme.confirmChoiceRadius))
    }
    .buttonStyle(.plain)
    .disabled(!enabled)
  }

  private var submit: some View {
    let responses = draft.responses
    let last = draft.isLastPage
    let enabled = last ? responses != nil : draft.isAnswered(question: draft.page)
    return Button {
      if last, let responses { onSubmit(responses) } else if !last { draft.next() }
    } label: {
      Text(last ? "提交" : "下一题")
        .font(.footnote.weight(.semibold))
        .foregroundStyle(enabled ? Theme.tint : Theme.textTertiary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Theme.surfaceEmphasis, in: RoundedRectangle(cornerRadius: Theme.confirmChoiceRadius))
        .contentShape(RoundedRectangle(cornerRadius: Theme.confirmChoiceRadius))
    }
    .buttonStyle(.plain)
    .disabled(!enabled)
  }
}
