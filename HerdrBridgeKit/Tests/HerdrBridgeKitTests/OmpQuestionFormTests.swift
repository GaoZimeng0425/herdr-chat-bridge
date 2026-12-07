import Foundation
import GRPCCore
import Testing
@testable import HerdrBridgeKit

/// omp 提问的表单解析与按键步骤（agent-adapters 09）：一道题的表单 → 手机的作答 → 发给 omp 的按键。
///
/// 期望值的来源是 2026-12-07 在交互模式的真 omp 19.4.7 上按出来的结果（票 09「实验结论」）：`keys` 是当时经 `hc keys` 实际按下去的键
/// （按先后），`received` 是 omp 这次 `ask` 调用的结果里 `details.answers[0].answer`。一个用例 = 「表单 + 手机上选的」必须算出同一串键、
/// 并预期 omp 收到同一个答案。标了「按源码推」的是没在真 omp 上按过的情形（omp 19.4.7 `ui/forms/html-form/model.ts`）。
@Suite
struct OmpQuestionFormTests {

  /// 真 omp 上按过的一个情形。
  struct Case: CustomTestStringConvertible {
    let name: String
    let args: HcJSON
    var labels: [String] = []
    var text: String = ""
    let keys: [String]
    let received: String
    /// 没在真 omp 上按过，是照 omp 源码推的。
    var fromSource = false

    var testDescription: String { name + (fromSource ? "（按源码推）" : "") }
  }

  /// 实验里用的表单（`.scratch/agent-adapters/bench` 那套假模型的剧本，原样）。
  enum Forms {
    static let radio = "<form><p>Pick a color for the button.</p><fieldset><legend>Which color?</legend>"
      + "<label><input type=\"radio\" name=\"color\" value=\"red\"> Red</label>"
      + "<label><input type=\"radio\" name=\"color\" value=\"green\"> Green</label>"
      + "<label><input type=\"radio\" name=\"color\" value=\"blue\"> Blue</label></fieldset></form>"
    static func radio(preselect value: String) -> String {
      radio.replacingOccurrences(of: "value=\"\(value)\"", with: "value=\"\(value)\" checked")
    }
    static let multi = "<form><fieldset><legend>Which fruits?</legend>"
      + "<label><input type=\"checkbox\" name=\"fruit\" value=\"apple\"> Apple</label>"
      + "<label><input type=\"checkbox\" name=\"fruit\" value=\"banana\"> Banana</label>"
      + "<label><input type=\"checkbox\" name=\"fruit\" value=\"cherry\"> Cherry</label></fieldset></form>"
    static func multi(preselect value: String) -> String {
      multi.replacingOccurrences(of: "value=\"\(value)\"", with: "value=\"\(value)\" checked")
    }
    static let select = "<form><label>Size: <select name=\"size\"><option>Small</option><option>Medium</option>"
      + "<option>Large</option></select></label></form>"
    static let text = "<form><label>City: <input name=\"city\" type=\"text\"></label></form>"
    /// 25 行代码块当上下文、8 个选项、第 6 个预选（卡片要滚动）。
    static let long: String = {
      let context = (1...25).map { "<pre>line \($0) of context: something to read before deciding</pre>" }.joined()
      let options = (1...8).map {
        "<label><input type=\"radio\" name=\"pick\" value=\"o\($0)\"\($0 == 6 ? " checked" : "")> Option \($0)</label>"
      }.joined()
      return "<form>\(context)<fieldset><legend>Which one?</legend>\(options)</fieldset></form>"
    }()
  }

  static let cases: [Case] = [
    Case(
      name: "单选，没有预选，选第二项",
      args: ["html": .string(Forms.radio)], labels: ["Green"], keys: ["down", "enter"], received: "Green"),
    Case(
      name: "单选，第二项预选，选第三项（高亮在预选项上，不在第一项）",
      args: ["html": .string(Forms.radio(preselect: "green"))], labels: ["Blue"], keys: ["down", "enter"],
      received: "Blue"),
    Case(
      // 实验时按的是 `up up enter`：到第一行之后再按 up 只是停在原处（把上面没显示的文字滚出来），所以最少一步就够
      name: "单选，第二项预选，选第一项（往上移）",
      args: ["html": .string(Forms.radio(preselect: "green"))], labels: ["Red"], keys: ["up", "enter"],
      received: "Red"),
    Case(
      name: "长上下文 + 8 个选项、第 6 个预选，选第 7 项（滚动不改变计数）",
      args: ["html": .string(Forms.long)], labels: ["Option 7"], keys: ["down", "enter"], received: "Option 7"),
    Case(
      name: "长上下文 + 8 个选项、第 6 个预选，选第 1 项",
      args: ["html": .string(Forms.long)], labels: ["Option 1"],
      keys: ["up", "up", "up", "up", "up", "enter"], received: "Option 1"),
    Case(
      name: "多选，选第一和第三项",
      args: ["html": .string(Forms.multi)], labels: ["Apple", "Cherry"],
      keys: ["space", "down", "down", "space", "tab", "enter"], received: "Apple, Cherry"),
    Case(
      name: "多选，第一项预选，只选第二和第三项（先取消预选）",
      args: ["html": .string(Forms.multi(preselect: "apple"))],
      labels: ["Banana", "Cherry"], keys: ["space", "down", "space", "down", "space", "tab", "enter"],
      received: "Banana, Cherry"),
    Case(
      name: "多选，第一项预选，手机选的正是它（什么都不用按，只提交）",
      args: ["html": .string(Forms.multi(preselect: "apple"))],
      labels: ["Apple"], keys: ["tab", "enter"], received: "Apple", fromSource: true),
    Case(
      name: "下拉，选第三项（←/→ 换选项）",
      args: ["html": .string(Forms.select)], labels: ["Large"], keys: ["right", "right", "enter"], received: "Large"),
    Case(
      // 实验时按的是 `left enter`：已经在第一项上，left 到头停住，与不按一样
      name: "下拉，选第一项（已经在第一项上，不用动）",
      args: ["html": .string(Forms.select)], labels: ["Small"], keys: ["enter"], received: "Small"),
    Case(
      name: "填空：单行文本框",
      args: ["html": .string(Forms.text)], text: "oslo", keys: ["o", "s", "l", "o", "enter"], received: "oslo"),
    Case(
      name: "填空：大写、空格、数字、打得进去的符号",
      args: ["html": .string(Forms.text)], text: "O 1-.,/", keys: ["shift+o", "space", "1", "-", ".", ",", "/", "enter"],
      received: "O 1-.,/"),
    Case(
      name: "填空：反斜杠的键名是 backslash",
      args: ["html": .string(Forms.text)], text: "\\", keys: ["backslash", "enter"], received: "\\"),
    Case(
      name: "填空：多行文本域里打一行",
      args: ["html": .string("<form><label>Notes:<br><textarea name=\"notes\"></textarea></label></form>")],
      text: "helloworld", keys: ["h", "e", "l", "l", "o", "w", "o", "r", "l", "d", "enter"], received: "helloworld"),
    Case(
      name: "填空：单选的 Other 行（最后一行）",
      args: ["html": .string(Forms.radio)], text: "a b",
      keys: ["down", "down", "down", "a", "space", "b", "enter"], received: "Other: a b"),
    Case(
      name: "填空：多选的 Other 行，Tab 到提交再回车",
      args: ["html": .string(Forms.multi)], text: "mango",
      keys: ["down", "down", "down", "m", "a", "n", "g", "o", "tab", "enter"], received: "Other: mango"),
    Case(
      // 源码核实（omp 在多选的 Other 行打字不取消预选的选项；单选会取消）：手机上答的是「只填了文字」，先把预选的逐个取消
      name: "填空：多选的 Other 行、第二项预选，只填文字（先取消预选）",
      args: ["html": .string(Forms.multi(preselect: "banana"))], text: "mango",
      keys: ["space", "down", "down", "m", "a", "n", "g", "o", "tab", "enter"], received: "Other: mango", fromSource: true),
    Case(
      name: "填空：多选的 Other 行、第一和第三项预选，只填文字（从上到下逐个取消）",
      args: ["html": .string(Forms.multi(preselect: "apple").replacingOccurrences(of: "value=\"cherry\"", with: "value=\"cherry\" checked"))],
      text: "kiwi",
      keys: ["space", "down", "down", "space", "down", "k", "i", "w", "i", "tab", "enter"], received: "Other: kiwi",
      fromSource: true),
    Case(
      name: "单个复选框（没有 Other 行），勾上",
      args: ["html": .string(
        "<form><label><input type=\"checkbox\" name=\"ok\" value=\"yes\"> Proceed with the migration?</label></form>")],
      labels: ["Proceed with the migration?"], keys: ["space", "tab", "enter"], received: "Proceed with the migration?"),
    Case(
      name: "多选下拉，选第二项",
      args: ["html": .string(
        "<form><label>Pick sizes:<br><select name=\"sizes\" multiple><option>A</option><option>B</option>"
          + "<option>C</option><option>D</option></select></label></form>")],
      labels: ["B"], keys: ["down", "space", "tab", "enter"], received: "B"),
    Case(
      name: "旧格式的提问列表：recommended 是预选，选上一项",
      args: ["questions": .array([
        .object([
          "id": .string("lang"), "question": .string("Which language?"),
          "options": .array([
            .object(["label": .string("Rust"), "description": .string("fast")]),
            .string("Go"), .string("Python"),
          ]),
          "recommended": .number(1),
        ]),
      ])],
      labels: ["Rust — fast"], keys: ["up", "enter"], received: "Rust — fast"),
    Case(
      name: "选项后面还有一大段文字：Tab 一步到提交",
      args: ["html": .string(
        "<form><fieldset><legend>Which fruits?</legend>"
          + "<label><input type=\"checkbox\" name=\"fruit\" value=\"apple\"> Apple</label>"
          + "<label><input type=\"checkbox\" name=\"fruit\" value=\"banana\"> Banana</label>"
          + "<label><input type=\"checkbox\" name=\"fruit\" value=\"cherry\"> Cherry</label></fieldset>"
          + (1...8).map { "<p>Trailing note \($0): read this after the options.</p>" }.joined() + "</form>")],
      labels: ["Apple"], keys: ["space", "tab", "enter"], received: "Apple"),
    Case(
      name: "预填 30 的数字框：先往后删掉预填的，再从头打",
      args: ["html": .string(
        "<form><label>Session lifetime (days) <input type=\"number\" name=\"ttl\" value=\"30\" min=\"1\"></label></form>")],
      text: "4", keys: ["delete", "delete", "4", "enter"], received: "4", fromSource: true),
  ]

  /// 手机的作答算出来的按键（各步接起来）与真 omp 上按下去的同一串，预期的答案与 omp 当时收到的一样。
  @Test(arguments: cases) func planMatchesWhatWasPressedOnRealOmp(_ c: Case) throws {
    guard case .answerable(let form) = OmpQuestion.read(args: c.args)?.form else {
      Issue.record("表单该答得了，实际：\(String(describing: OmpQuestion.read(args: c.args)?.form))")
      return
    }
    let plan = try form.field.plan(labels: c.labels, text: c.text)
    #expect(plan.steps.flatMap { $0 } == c.keys, "按键：\(plan.steps)")
    #expect(plan.expected == c.received)
  }

  /// 回车永远是最后一步、单独一步：发它之前还要核对一次提问还开着（晚到的回车会落在 omp 的输入框上）。
  @Test(arguments: cases) func enterIsAlwaysTheLastStepOnItsOwn(_ c: Case) throws {
    guard case .answerable(let form) = OmpQuestion.read(args: c.args)?.form else { return }
    let plan = try form.field.plan(labels: c.labels, text: c.text)
    #expect(plan.steps.last == ["enter"])
    #expect(!plan.steps.dropLast().contains { $0.contains("enter") })
  }

  /// omp 开着原生框时报给 hc 的提示文字 = 第一个有名字的控件的问题、收成一行（omp 的 `#showLocalFormDialog`）：bridge 靠它
  /// 核对「现在开的是不是这道题」。答得了的表单就是那道题的问题；多道题的是第一道的；卡片是另一套算法，算不出。
  @Test(arguments: cases) func theStatusMessageIsTheQuestionsTextOnOneLine(_ c: Case) {
    let question = OmpQuestion.read(args: c.args)!
    guard case .answerable(let answerable) = question.form else { return }
    #expect(question.statusMessage == HtmlLite.flatten(answerable.question), "\(c.name)：实际 \(question.statusMessage ?? "nil")")
    #expect(!question.raw.isEmpty, "\(c.name)：原文给去 Mac 的卡用，不能空")
  }

  @Test func theStatusMessageOfManyQuestionsIsTheFirstsAndACardsIsUnknown() {
    let two = OmpQuestion.read(args: ["html": .string(
      "<form><fieldset><legend>DB?</legend><label><input type=\"radio\" name=\"db\" value=\"pg\"> Postgres</label></fieldset>"
        + "<p>Why   so\nserious?</p><label><input type=\"radio\" name=\"why\" value=\"because\"> Because</label></form>")])!
    #expect(two.statusMessage == "DB?", "多道题：报的是第一道的")
    #expect(two.raw == "DB?\n○ Postgres\nWhy so serious?\n○ Because", "原文：块与块换行、选项带记号、空白收拢")
    let cards = OmpQuestion.read(args: ["html": .string(
      "<form><booldeck><card name=\"a\"><p>Fix it?</p></card></booldeck></form>")])!
    #expect(cards.statusMessage == nil, "卡片的问题是另一套算法")
  }

  /// 问题太长：omp 报给 hc 时截到 2048 字节（留 3 个给省略号），这边算出的一样，核对才对得上。
  @Test func aVeryLongQuestionIsCutTheWayOmpReportsIt() {
    let long = String(repeating: "a", count: 2100)
    let question = OmpQuestion.read(args: ["html": .string(
      "<form><p>\(long)</p><label><input type=\"radio\" name=\"x\" value=\"1\"> One</label></form>")])!
    #expect(question.statusMessage == String(repeating: "a", count: 2045) + "…", "\(question.statusMessage?.count ?? -1) 个字")
  }

  // MARK: - 手机上答不了的

  /// 真 omp 上试过的两道题表单（标题写「0 of 2 answered」，回车答了第一题还有第二题）。
  static let twoQuestions = "<form><fieldset><legend>Color?</legend>"
    + "<label><input type=\"radio\" name=\"color\" value=\"red\"> Red</label>"
    + "<label><input type=\"radio\" name=\"color\" value=\"blue\"> Blue</label>"
    + "</fieldset><fieldset><legend>Size?</legend>"
    + "<label><input type=\"radio\" name=\"size\" value=\"s\"> S</label>"
    + "<label><input type=\"radio\" name=\"size\" value=\"l\"> L</label></fieldset></form>"

  /// 一个答不了的情形：表单 + 为什么答不了。
  struct MacOnlyCase: CustomTestStringConvertible {
    let name: String
    let args: HcJSON?
    let whyContains: String?
    var rawContains: [String] = []

    var testDescription: String { name }
  }

  static let macOnlyCases: [MacOnlyCase] = [
    MacOnlyCase(name: "一次问两道题", args: ["html": .string(twoQuestions)], whyContains: "2 道题", rawContains: ["Color?", "○ Red", "Size?", "○ L"]),
    MacOnlyCase(name: "<booldeck> 卡片", args: ["html": .string("<form><booldeck><card name=\"a\"><p>Fix it?</p></card></booldeck></form>")], whyContains: "booldeck"),
    MacOnlyCase(name: "选项有置灰的", args: ["html": .string(Forms.multi.replacingOccurrences(of: "value=\"banana\"", with: "value=\"banana\" disabled"))], whyContains: "置灰"),
    MacOnlyCase(name: "两个选项文字一样", args: ["html": .string("<form><label><input type=\"radio\" name=\"a\" value=\"1\"> Same</label><label><input type=\"radio\" name=\"a\" value=\"2\"> Same</label></form>")], whyContains: "一样"),
    MacOnlyCase(name: "控件没有名字", args: ["html": .string("<form><label>City: <input type=\"text\"></label></form>")], whyContains: "没有名字"),
    MacOnlyCase(name: "表单里有名控件一个都没有、只有卡片", args: ["html": .string("<form><booldeck><card name=\"a\"><p>Fix it?</p></card></booldeck></form>")], whyContains: "booldeck"),
  ]

  /// 答不了的表单不猜：落成「去 Mac」，原文里看得到问题与选项，原因进得了日志。
  @Test(arguments: macOnlyCases) func formsThePhoneCannotAnswerGoToTheMac(_ c: MacOnlyCase) {
    let parsed = OmpQuestion.read(args: c.args)?.form
    guard case .macOnly(let macOnly) = parsed else {
      Issue.record("该是「去 Mac」，实际：\(String(describing: parsed))")
      return
    }
    if let why = c.whyContains { #expect(macOnly.why.contains(why)) }
    for part in c.rawContains { #expect(macOnly.raw.contains(part), "原文：\(macOnly.raw)") }
  }

  /// omp 压根没弹框（入参里没有表单）：不出卡。
  @Test(arguments: [
    nil, HcJSON.object([:]), .object(["html": .string("")]), .object(["html": .number(3)]), .object(["html": .null]),
    .object(["questions": .array([])]), .object(["questions": .array([.object(["id": .string("q")])])]), .bool(true),
    .object(["html": .string("<form><p>Nothing to answer here.</p></form>")]),
  ]) func noFormMeansNoCard(
    _ args: HcJSON?
  ) {
    #expect(OmpQuestion.read(args: args)?.form == nil)
  }

  /// 恰好一道题的表单外面有说明：照常答得了（omp 只读第一个 `<form>`）。
  @Test func aFormWrappedInProseStillWorks() {
    guard case .answerable(let form) = OmpQuestion.read(args: ["html": .string("<p>Before</p>" + Forms.radio + "<p>After</p>")])?.form else {
      Issue.record("该答得了")
      return
    }
    #expect(form.context == "Pick a color for the button.")
  }

  // MARK: - 对不上这道题的作答

  /// 一次不合法的作答：作答 + 该被拦下的理由里的关键词。
  struct BadCase: CustomTestStringConvertible {
    let name: String
    let args: HcJSON
    var labels: [String] = []
    var text: String = ""
    let reason: String

    var testDescription: String { name }
  }

  static let badCases: [BadCase] = [
    BadCase(name: "选了不在列表里的选项", args: ["html": .string(Forms.radio)], labels: ["Purple"], reason: "不在列表里"),
    BadCase(name: "单选给了两个", args: ["html": .string(Forms.radio)], labels: ["Red", "Blue"], reason: "单选"),
    BadCase(name: "多选一个都没选（只打了空格）", args: ["html": .string(Forms.multi)], labels: [], text: "  ", reason: "还没选"),
    BadCase(name: "又选选项又填文字", args: ["html": .string(Forms.radio)], labels: ["Red"], text: "purple", reason: "要么"),
    BadCase(name: "下拉里填文字（没有 Other 行）", args: ["html": .string(Forms.select)], text: "Huge", reason: "只能从列出的选项里选"),
    BadCase(name: "单个复选框里填文字（没有 Other 行）", args: ["html": .string("<form><label><input type=\"checkbox\" name=\"ok\" value=\"yes\"> Proceed?</label></form>")], text: "maybe", reason: "只能从列出的选项里选"),
    BadCase(name: "文本框里选选项", args: ["html": .string(Forms.text)], labels: ["Oslo"], reason: "要填文字"),
    BadCase(name: "填空里有中文", args: ["html": .string(Forms.text)], text: "北京 Oslo", reason: "「北」「京」"),
    BadCase(name: "填空里有要按 shift 的符号", args: ["html": .string(Forms.text)], text: "a_b@c.d", reason: "「_」「@」"),  // 按出现的先后报
    BadCase(name: "填空里有换行", args: ["html": .string(Forms.text)], text: "a\nb", reason: "换行"),
  ]

  /// 对不上这道题的作答在发键之前就拦下：INVALID_ARGUMENT，理由说清是哪一条；不给任何按键。
  @Test(arguments: badCases) func answersThatDoNotFitTheQuestionAreRefusedBeforeAnyKey(_ c: BadCase) {
    guard case .answerable(let form) = OmpQuestion.read(args: c.args)?.form else {
      Issue.record("表单该答得了")
      return
    }
    do {
      let plan = try form.field.plan(labels: c.labels, text: c.text)
      Issue.record("该拦下，实际算出了按键：\(plan.steps)")
    } catch let rpc as RPCError {
      #expect(rpc.code == .invalidArgument)
      #expect(rpc.message.contains(c.reason), "理由：\(rpc.message)")
    } catch {
      Issue.record("该是 RPCError，实际：\(error)")
    }
  }

  // MARK: - 卡上显示什么

  /// 问题与 omp 原生框里的同一句；表单里的说明段落跟在问题后面给手机看；选项照 omp 的行序。
  @Test func cardShowsTheQuestionTheContextAndTheOptions() {
    guard case .answerable(let form) = OmpQuestion.read(args: ["html": .string(Forms.radio)])?.form else {
      Issue.record("表单该答得了")
      return
    }
    #expect(form.question == "Which color?")
    #expect(form.context == "Pick a color for the button.")
    guard case .choice(let options, let multi, let dropdown, let other) = form.field else {
      Issue.record("该是一道单选题")
      return
    }
    #expect(options.map(\.label) == ["Red", "Green", "Blue"])
    #expect(!multi && !dropdown && other)
  }

  /// 实体的、贴着换行的、多行的选项文字：与 omp 显示的一样收成一行。
  @Test func labelsAreCollapsedLikeOmpShowsThem() {
    let html = "<form><p>Which &amp; what?</p><label><input type=\"radio\" name=\"a\" value=\"x\"> A &lt;b&gt;<br>second   line</label>"
      + "<label><input type=\"radio\" name=\"a\" value=\"y\"> B &#169;</label></form>"
    guard case .answerable(let form) = OmpQuestion.read(args: ["html": .string(html)])?.form,
      case .choice(let options, _, _, _) = form.field
    else {
      Issue.record("表单该答得了")
      return
    }
    #expect(form.question == "Which & what?")
    #expect(form.context == "")
    #expect(options.map(\.label) == ["A <b> second line", "B ©"])
  }
}
