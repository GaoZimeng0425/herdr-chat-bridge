import Foundation

/// 照 omp 的 `FormBuilder`（`tools/html-form/parse.ts`，19.4.7）读一张表单：控件按文档先后归组（同名的一组单选 / 复选是一道题）、
/// 文字收成一块块、`<fieldset>` 分出小节。只收 omp 读出来的结构，不做取舍——收不收在 ``OmpQuestionForm`` 里定。
struct Built {
  enum Kind {
    /// `select` = `<select>`；`other` = omp 自动加的「Other」行（两个及以上选项、且没有以 other 开头的选项）。
    case choice(options: [OmpQuestionField.Option], multi: Bool, select: Bool, other: Bool)
    case text(value: String, multiline: Bool)
  }

  struct Field {
    var name: String
    /// 控件自己的标签（收拢过的文字，可能带换行）；一组单选 / 复选是空串。
    var label: String
    var kind: Kind
  }

  enum Block {
    /// 一段行内文字；`heading` = 是小标题（`<h1>`–`<h6>`、`<legend>`）。
    case text(String, heading: Bool)
    /// 列表 / 代码块 / 表格收成的纯文字。
    case prose(String)
    case field(Int)
  }

  struct Section {
    var title: String
    var blocks: [Block] = []
  }

  var sections: [Section] = [Section(title: "")]
  var fields: [Field] = []
  /// 有 `<booldeck>` 卡片。
  var cards = false
  /// 表格带着控件（omp 把它当「决策矩阵」，每个控件借表头当标签）。
  var decisionMatrix = false

  /// 第 `index` 道题的问题，omp 的 `fieldQuestions`：控件自己的标签 → 紧挨在它前面的那段文字 → 这一组的小标题 →
  /// 只有一个选项时那个选项的文字 → 名字。收成一行。
  func question(ofFieldAt index: Int) -> String {
    var title = ""
    var caption = ""
    for candidate in sections {
      guard candidate.blocks.contains(where: { if case .field(index) = $0 { return true } else { return false } }) else {
        continue
      }
      title = HtmlLite.flatten(candidate.title)
      for block in candidate.blocks {
        if case .field = block { break }
        if case .text(let text, _) = block { caption = text } else { caption = "" }
      }
      break
    }
    let field = fields[index]
    var lone = ""
    if case .choice(let options, _, _, _) = field.kind, options.count == 1 { lone = HtmlLite.flatten(options[0].label) }
    return [HtmlLite.flatten(field.label), HtmlLite.flatten(caption), title, lone, field.name].first { !$0.isEmpty } ?? ""
  }

  /// 问题之外的说明：各小节的标题、各块文字、列表、代码块、表格与图片的说明文字，用空行隔开；与问题相同的那段不再出现。
  func context(excluding question: String) -> String {
    var parts: [String] = []
    for section in sections {
      let title = HtmlLite.flatten(section.title)
      if !title.isEmpty, title != question { parts.append(title) }
      for block in section.blocks {
        switch block {
        case .text(let text, _):
          let flat = HtmlLite.flatten(text)
          if !flat.isEmpty, flat != question { parts.append(flat) }
        case .prose(let text):
          if !text.isEmpty { parts.append(text) }
        case .field: break
        }
      }
    }
    return parts.joined(separator: "\n\n")
  }
}

enum FormBuilder {

  private static let skipped: Set<String> = [
    "button", "head", "iframe", "link", "meta", "noscript", "script", "style", "template", "title",
  ]
  private static let block: Set<String> = [
    "address", "article", "aside", "blockquote", "dd", "details", "div", "dl", "dt", "figure", "figcaption", "footer",
    "header", "main", "nav", "p", "section",
  ]
  private static let headings: Set<String> = ["h1", "h2", "h3", "h4", "h5", "h6"]
  private static let controls: Set<String> = ["input", "select", "textarea"]
  private static let ignoredInputs: Set<String> = ["button", "file", "image", "reset", "submit"]

  static func build(_ root: HtmlLite.Element) -> Built {
    let walker = Walker()
    // `<label for>` 指得到控件时，这个标签是那控件的文字、不算内容
    var ids: Set<String> = []
    for name in controls {
      for control in root.all(name) {
        if let id = control.attr("id"), !id.isEmpty { ids.insert(id) }
      }
    }
    for label in root.all("label") {
      if let target = label.attr("for"), ids.contains(target), walker.labelFor[target] == nil {
        walker.labelFor[target] = label
      }
    }
    walker.children(root.children)
    walker.flush(false)
    var built = walker.built
    for index in built.fields.indices {
      guard case .choice(let options, _, let select, _) = built.fields[index].kind, !select, options.count >= 2 else { continue }
      built.fields[index].kind = .choice(
        options: options, multi: isMulti(built.fields[index].kind), select: false,
        other: !options.contains { startsWithOther($0.label) })
    }
    return built
  }

  private static func isMulti(_ kind: Built.Kind) -> Bool {
    if case .choice(_, let multi, _, _) = kind { return multi }
    return false
  }

  /// omp 的 `/^\s*other\b/i`：以 other 开头、后面不是字母数字下划线。
  private static func startsWithOther(_ label: String) -> Bool {
    let lowered = label.lowercased().drop(while: { $0.isWhitespace })
    guard lowered.hasPrefix("other") else { return false }
    let rest = lowered.dropFirst(5)
    return rest.isEmpty || !(rest.first!.isLetter || rest.first!.isNumber || rest.first == "_")
  }

  private final class Walker {
    var built = Built()
    var inline = ""
    var fieldsetDepth = 0
    /// `type\0name` → 那一组在 `fields` 里的下标。
    var groups: [String: Int] = [:]
    var labelFor: [String: HtmlLite.Element] = [:]

    var section: Built.Section {
      get { built.sections[built.sections.count - 1] }
      set { built.sections[built.sections.count - 1] = newValue }
    }

    func children(_ nodes: [HtmlLite.Node]) { nodes.forEach(walk) }

    func walk(_ node: HtmlLite.Node) {
      switch node {
      case .text(let text):
        inline += text
      case .element(let element):
        let name = element.name
        if FormBuilder.skipped.contains(name) { return }
        switch name {
        case "br": inline += "\n"
        case "hr": flush(false)
        case "input", "select", "textarea": control(element, wrapping: nil)
        case "label": label(element)
        case "fieldset": fieldset(element)
        case "booldeck": built.cards = true
        case "legend":
          flush(false)
          children(element.children)
          flush(true)
        case "ul", "ol": list(element, ordered: name == "ol")
        case "pre":
          flush(false)
          append(.prose(String(dropLeadingNewline(element.textContent).reversed().drop(while: { $0.isWhitespace }).reversed())))
        case "table": table(element)
        case "img":
          if let src = element.attr("src")?.trimmingCharacters(in: .whitespacesAndNewlines), !src.isEmpty {
            flush(false)
            append(.prose((element.attr("alt") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)))
          }
        case "svg": flush(false)
        default:
          if FormBuilder.headings.contains(name) {
            flush(false)
            children(element.children)
            flush(true)
          } else if FormBuilder.block.contains(name) || name == "fieldset" {
            flush(false)
            children(element.children)
            flush(false)
          } else {
            children(element.children)
          }
        }
      }
    }

    private func append(_ block: Built.Block) {
      var current = section
      current.blocks.append(block)
      section = current
    }

    /// 把攒着的行内文字收成一块。
    func flush(_ heading: Bool) {
      let text = HtmlLite.normalizeSpans(inline)
      inline = ""
      if !text.isEmpty { append(.text(text, heading: heading)) }
    }

    /// 一个 `<label>` 里的文字（跳过里面的控件）。
    func spansOf(_ element: HtmlLite.Element) -> String {
      var out = ""
      func visit(_ node: HtmlLite.Node) {
        switch node {
        case .text(let text): out += text
        case .element(let child):
          if FormBuilder.skipped.contains(child.name) || FormBuilder.controls.contains(child.name) || child.name == "svg" {
            return
          }
          if child.name == "br" { out += "\n"; return }
          if child.name == "img" { out += child.attr("alt") ?? ""; return }
          if FormBuilder.block.contains(child.name) || FormBuilder.headings.contains(child.name) { out += " " }
          child.children.forEach(visit)
        }
      }
      element.children.forEach(visit)
      return HtmlLite.normalizeSpans(out)
    }

    private func label(_ element: HtmlLite.Element) {
      let inside = FormBuilder.controls.flatMap { element.all($0) }
      if inside.isEmpty {
        if let target = element.attr("for"), labelFor[target] != nil { return }
        children(element.children)
        return
      }
      flush(false)
      let spans = spansOf(element)
      for control in inside { self.control(control, wrapping: spans) }
    }

    private func fieldset(_ element: HtmlLite.Element) {
      flush(false)
      let legendIndex = element.children.firstIndex {
        if case .element(let child) = $0 { return child.name == "legend" }
        return false
      }
      let legend = legendIndex.flatMap { index -> HtmlLite.Element? in
        if case .element(let child) = element.children[index] { return child }
        return nil
      }
      if fieldsetDepth > 0 {
        if let legend { walk(.element(legend)) }
      } else {
        startSection(title: legend.map(spansOf) ?? "")
      }
      fieldsetDepth += 1
      for (index, child) in element.children.enumerated() where index != legendIndex { walk(child) }
      flush(false)
      fieldsetDepth -= 1
      if fieldsetDepth == 0 { startSection(title: "") }
    }

    private func startSection(title: String) {
      if section.blocks.isEmpty && section.title.isEmpty {
        section.title = title
        return
      }
      built.sections.append(Built.Section(title: title))
    }

    private func list(_ element: HtmlLite.Element, ordered: Bool) {
      flush(false)
      // 一列控件只是排版：当普通内容往下读
      if FormBuilder.controls.contains(where: { !element.all($0).isEmpty }) {
        children(element.children)
        flush(false)
        return
      }
      var items: [String] = []
      for child in element.children {
        if case .element(let li) = child, li.name == "li" {
          let spans = spansOf(li)
          if !spans.isEmpty { items.append(spans) }
        }
      }
      if !items.isEmpty {
        append(.prose(items.enumerated().map { "\(ordered ? "\($0.offset + 1)." : "-") \($0.element)" }.joined(separator: "\n")))
      }
    }

    private func table(_ element: HtmlLite.Element) {
      flush(false)
      let rows = element.all("tr")
      if !FormBuilder.controls.contains(where: { !element.all($0).isEmpty }) {
        var lines: [String] = []
        for row in rows {
          let cells: [String] = row.children.compactMap {
            if case .element(let cell) = $0, cell.name == "td" || cell.name == "th" { return spansOf(cell) }
            return nil
          }
          if cells.contains(where: { !$0.isEmpty }) { lines.append(cells.joined(separator: " | ")) }
        }
        if !lines.isEmpty { append(.prose(lines.joined(separator: "\n"))) }
        return
      }
      built.decisionMatrix = true
    }

    private func detachedLabel(_ control: HtmlLite.Element) -> String? {
      if let id = control.attr("id"), let label = labelFor[id] { return spansOf(label) }
      if let text = control.attr("aria-label") ?? control.attr("title") { return HtmlLite.normalizeSpans(text) }
      return nil
    }

    /// 名字的最后一手：`sentry_dsn` → `sentry dsn`。
    private func nameLabel(_ name: String) -> String {
      name.isEmpty ? "" : HtmlLite.flatten(name.replacingOccurrences(of: "[_-]+", with: " ", options: .regularExpression))
    }

    private func addField(_ field: Built.Field) {
      built.fields.append(field)
      append(.field(built.fields.count - 1))
    }

    private func control(_ element: HtmlLite.Element, wrapping: String?) {
      flush(false)
      // 标签收成一行（omp 显示与回报答案时都是这样收的：`flattenLine`）
      let own = HtmlLite.flatten((wrapping?.isEmpty == false) ? wrapping! : (detachedLabel(element) ?? ""))
      let name = element.attr("name") ?? ""
      let required = element.has("required")
      _ = required
      switch element.name {
      case "select":
        let multi = element.has("multiple")
        var options: [OmpQuestionField.Option] = element.all("option").map { option in
          let text = HtmlLite.flatten(option.textContent)
          return OmpQuestionField.Option(
            value: option.attr("value") ?? text, label: text, checked: option.has("selected"),
            disabled: option.has("disabled"))
        }
        // 单选下拉总有选中项：没标 selected 就是第一个没置灰的
        if !multi, !options.contains(where: \.checked), let first = options.firstIndex(where: { !$0.disabled }) {
          options[first].checked = true
        }
        addField(Built.Field(name: name, label: own, kind: .choice(options: options, multi: multi, select: true, other: false)))
      case "textarea":
        addField(
          Built.Field(
            name: name, label: own.isEmpty ? nameLabel(name) : own,
            kind: .text(value: String(dropLeadingNewline(element.textContent)), multiline: true)))
      default:
        let type = (element.attr("type") ?? "text").lowercased()
        if FormBuilder.ignoredInputs.contains(type) || type == "hidden" { return }
        let value = element.attr("value")
        if type == "radio" || type == "checkbox" {
          let rawValue = value ?? "on"
          let option = OmpQuestionField.Option(
            value: rawValue, label: own.isEmpty ? rawValue : own, checked: element.has("checked"),
            disabled: element.has("disabled"))
          let key = "\(type)\u{0}\(name)"
          if let index = groups[key], case .choice(var options, let multi, let select, let other) = built.fields[index].kind {
            options.append(option)
            built.fields[index].kind = .choice(options: options, multi: multi, select: select, other: other)
            return
          }
          groups[key] = built.fields.count
          addField(
            Built.Field(
              name: name, label: "",
              kind: .choice(options: [option], multi: type == "checkbox", select: false, other: false)))
          return
        }
        addField(
          Built.Field(
            name: name, label: own.isEmpty ? nameLabel(name) : own,
            kind: .text(value: value ?? "", multiline: false)))
      }
    }
  }

  private static func dropLeadingNewline(_ text: String) -> Substring {
    var rest = text[...]
    if rest.hasPrefix("\r\n") { rest = rest.dropFirst(2) } else if rest.hasPrefix("\n") { rest = rest.dropFirst() }
    return rest
  }
}
