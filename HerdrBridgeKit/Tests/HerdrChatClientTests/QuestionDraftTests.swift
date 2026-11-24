import Testing
@testable import HerdrChatClient

/// 选择题作答草稿（stateless-bridge 11）：单选替换、多选切换、文字与选项互斥、答全才可提交。
@Suite struct QuestionDraftTests {

  let color = Question(
    question: "选哪种颜色？", header: "颜色",
    options: [.init(label: "红", description: "热烈"), .init(label: "绿", description: "")],
    multiSelect: false
  )
  let fruit = Question(
    question: "要哪些水果？", header: "水果",
    options: [.init(label: "苹果", description: ""), .init(label: "香蕉", description: ""), .init(label: "橙子", description: "")],
    multiSelect: true
  )

  @Test func emptyDraftIsIncomplete() {
    let draft = QuestionDraft(questions: [color, fruit])
    #expect(!draft.isComplete)
    #expect(draft.responses == nil)
  }

  @Test func singleSelectReplaces() {
    var draft = QuestionDraft(questions: [color])
    draft.toggle(question: 0, label: "红")
    draft.toggle(question: 0, label: "绿")
    #expect(draft.isSelected(question: 0, label: "绿"))
    #expect(!draft.isSelected(question: 0, label: "红"))
    #expect(draft.responses == [QuestionResponse(index: 0, labels: ["绿"], text: "")])
  }

  @Test func singleSelectTappingAgainKeepsSelection() {
    var draft = QuestionDraft(questions: [color])
    draft.toggle(question: 0, label: "红")
    draft.toggle(question: 0, label: "红")
    #expect(draft.isSelected(question: 0, label: "红"))
  }

  @Test func multiSelectTogglesInOptionOrder() {
    var draft = QuestionDraft(questions: [fruit])
    draft.toggle(question: 0, label: "橙子")
    draft.toggle(question: 0, label: "苹果")
    draft.toggle(question: 0, label: "香蕉")
    draft.toggle(question: 0, label: "香蕉")
    #expect(draft.responses == [QuestionResponse(index: 0, labels: ["苹果", "橙子"], text: "")])
    draft.toggle(question: 0, label: "苹果")
    draft.toggle(question: 0, label: "橙子")
    #expect(!draft.isComplete)
  }

  @Test func textAndChoicesAreExclusive() {
    var draft = QuestionDraft(questions: [color])
    draft.toggle(question: 0, label: "红")
    draft.setText(question: 0, "都不要")
    #expect(!draft.isSelected(question: 0, label: "红"))
    #expect(draft.responses == [QuestionResponse(index: 0, labels: [], text: "都不要")])
    draft.toggle(question: 0, label: "绿")
    #expect(draft.text(question: 0) == "")
    #expect(draft.responses == [QuestionResponse(index: 0, labels: ["绿"], text: "")])
  }

  @Test func blankTextDoesNotCount() {
    var draft = QuestionDraft(questions: [color])
    draft.setText(question: 0, "   ")
    #expect(!draft.isComplete)
  }

  @Test func completeOnlyWhenEveryQuestionAnswered() {
    var draft = QuestionDraft(questions: [color, fruit])
    draft.toggle(question: 0, label: "绿")
    #expect(!draft.isComplete)
    draft.toggle(question: 1, label: "香蕉")
    #expect(draft.responses == [
      QuestionResponse(index: 0, labels: ["绿"], text: ""),
      QuestionResponse(index: 1, labels: ["香蕉"], text: ""),
    ])
  }

  @Test func outOfRangeIsIgnored() {
    var draft = QuestionDraft(questions: [color])
    draft.toggle(question: 3, label: "红")
    draft.toggle(question: 0, label: "紫")
    draft.setText(question: 9, "x")
    #expect(!draft.isComplete)
  }

  @Test func pagingStartsAtFirstAndClampsAtEdges() {
    var draft = QuestionDraft(questions: [color, fruit])
    #expect(draft.page == 0)
    #expect(!draft.hasPrevious)
    #expect(draft.hasNext)
    draft.next()
    #expect(draft.page == 1)
    #expect(draft.isLastPage)
    draft.next()
    #expect(draft.page == 1)
    draft.previous()
    draft.previous()
    #expect(draft.page == 0)
  }

  @Test func answeringKeepsPageAndTracksPerQuestion() {
    var draft = QuestionDraft(questions: [color, fruit])
    draft.next()
    draft.toggle(question: 1, label: "香蕉")
    #expect(draft.page == 1)
    #expect(draft.isAnswered(question: 1))
    #expect(!draft.isAnswered(question: 0))
    #expect(!draft.isComplete)
  }

  @Test func singleQuestionIsLastPage() {
    let draft = QuestionDraft(questions: [color])
    #expect(draft.isLastPage)
    #expect(!draft.hasNext)
  }
}
