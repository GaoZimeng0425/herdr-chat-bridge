import Foundation
import Testing

@testable import HerdrBridgeKit

/// 12 票：读屏兜底的选项解析（易碎逻辑模块：屏幕原文 → 选项 + 光标；未知格式 = nil，不报错）。
@Suite
struct ScreenPromptParserTests {

  func fixture(_ name: String) throws -> String {
    let url = try #require(Bundle.module.resourceURL?.appendingPathComponent("screens/\(name).txt"))
    return try String(contentsOf: url, encoding: .utf8)
  }

  @Test func trustFolderDialogHasUnnumberedOptionsWithCursorOnFirst() throws {
    let choices = try #require(parseScreenChoices(try fixture("trust-folder")))
    #expect(choices.labels == ["No, exit", "Yes, I trust this folder"])
    #expect(choices.cursor == 0)
  }

  @Test func numberedDialogStripsNumbersAndSkipsWrappedContinuation() throws {
    let choices = try #require(parseScreenChoices(try fixture("bash-permission")))
    #expect(choices.labels == [
      "Yes",
      "Yes, and don't ask again for touch commands in",
      "No, and tell Claude what to do differently (esc)",
    ])
    #expect(choices.cursor == 0)
  }

  @Test func cursorInTheMiddleIsFoundAndBoxBordersAreIgnored() {
    let screen = """
      ╭──────────────────────╮
      │ Pick one             │
      │   1. Alpha           │
      │ ❯ 2. Beta            │
      │   3. Gamma           │
      ╰──────────────────────╯
      """
    let choices = parseScreenChoices(screen)
    #expect(choices?.labels == ["Alpha", "Beta", "Gamma"])
    #expect(choices?.cursor == 1)
  }

  @Test func keysMoveFromCursorToTargetThenEnter() {
    let choices = ScreenChoices(labels: ["a", "b", "c"], cursor: 1)
    #expect(choices.keys(toSelect: 1) == ["enter"])
    #expect(choices.keys(toSelect: 2) == ["down", "enter"])
    #expect(choices.keys(toSelect: 0) == ["up", "enter"])
    let fromTop = ScreenChoices(labels: ["a", "b", "c"], cursor: 0)
    #expect(fromTop.keys(toSelect: 2) == ["down", "down", "enter"])
  }

  @Test func unknownFormatsYieldNil() {
    #expect(parseScreenChoices("") == nil)
    #expect(parseScreenChoices("just some output\nno selector here") == nil)
    // 空输入框的 ❯ 与历史里的用户消息不是选项列表
    #expect(parseScreenChoices("❯ claude\n\n⏺ hi\n\n❯ \n") == nil)
    // 只有一项不算选择框
    #expect(parseScreenChoices(" ❯ 1. Only\n") == nil)
    // 编号不连续 = 不认识，宁可只显示原文
    #expect(parseScreenChoices(" ❯ 1. Yes\n   3. No\n") == nil)
  }

  @Test func picksTheBottomMostSelector() {
    let screen = """
       ❯ 1. Old
         2. Stale

       ❯ New A
         New B
      """
    #expect(parseScreenChoices(screen)?.labels == ["New A", "New B"])
  }
}
