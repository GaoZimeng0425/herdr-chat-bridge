import Foundation

/// 很小的一份 HTML 解析（agent-adapters 09，只给 omp 提问的表单用）：标签、属性、注释、实体，按 HTML 的规矩补上省略的结束标签
/// （`<p>` 遇到块级标签就结束、`<li>` 遇到下一个 `<li>` 就结束……）。写得不合规矩的地方照浏览器那样尽量往下读，不报错——
/// omp 自己用的是完整的 HTML 解析器，这里读出来的结构要是与它不一样，后果由调用方「只收保守的一小部分」兜住。
enum HtmlLite {

  indirect enum Node {
    case text(String)
    case element(Element)
  }

  struct Element {
    /// 小写的标签名；根是空串。
    var name: String
    var attrs: [String: String]
    var children: [Node]

    init(name: String, attrs: [String: String] = [:], children: [Node] = []) {
      self.name = name
      self.attrs = attrs
      self.children = children
    }

    func attr(_ name: String) -> String? { attrs[name] }

    func has(_ name: String) -> Bool { attrs[name] != nil }

    /// 按先后找第一个这个名字的后代元素。
    func first(_ name: String) -> Element? {
      for child in children {
        if case .element(let element) = child {
          if element.name == name { return element }
          if let found = element.first(name) { return found }
        }
      }
      return nil
    }

    /// 按先后列出这个名字的全部后代元素。
    func all(_ name: String) -> [Element] {
      var out: [Element] = []
      for child in children {
        if case .element(let element) = child {
          if element.name == name { out.append(element) }
          out.append(contentsOf: element.all(name))
        }
      }
      return out
    }

    /// 任意一个后代是这几个名字之一。
    func contains(anyOf names: Set<String>) -> Bool {
      children.contains { child in
        guard case .element(let element) = child else { return false }
        return names.contains(element.name) || element.contains(anyOf: names)
      }
    }

    /// 第一个不是空白文字的孩子元素。
    var firstElement: Element? {
      for child in children {
        if case .element(let element) = child { return element }
      }
      return nil
    }

    /// 后代文字节点拼起来（实体已解），不带任何分隔。
    var textContent: String {
      var out = ""
      func walk(_ nodes: [Node]) {
        for node in nodes {
          switch node {
          case .text(let text): out += text
          case .element(let element): walk(element.children)
          }
        }
      }
      walk(children)
      return out
    }
  }

  /// 写完不用再管的空元素。
  private static let void: Set<String> = [
    "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr",
  ]
  /// 里面全是文字、不再看标签的元素。
  private static let rawText: Set<String> = ["script", "style", "textarea", "title"]
  private static let headings: Set<String> = ["h1", "h2", "h3", "h4", "h5", "h6"]
  /// 开头的这些会把没关的 `<p>` 关掉。
  private static let closesP: Set<String> = [
    "address", "article", "aside", "blockquote", "center", "details", "dialog", "dir", "div", "dl", "fieldset",
    "figcaption", "figure", "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hgroup", "hr", "li",
    "listing", "main", "menu", "nav", "ol", "p", "plaintext", "pre", "section", "summary", "table", "ul", "xmp",
  ]
  /// 找「里面开着的某个元素」时到这些为止（HTML 的 scope 边界）。
  private static let scopeBoundary: Set<String> = [
    "app", "caption", "html", "marquee", "object", "table", "td", "template", "th",
  ]

  /// 解析一份 HTML，交出根元素（名字是空串，文档里的一切都是它的后代）。
  static func parse(_ html: String) -> Element {
    let s = Array(html)
    var i = 0
    var stack = [Element(name: "")]
    var rawTextEnd: String?

    func append(_ node: Node) { stack[stack.count - 1].children.append(node) }
    func closeTop() {
      guard stack.count > 1 else { return }
      let element = stack.removeLast()
      append(.element(element))
    }
    /// 把栈里 `name` 那一层连同它里面开着的都关掉；中间隔着 scope 边界就不关。
    func closeThrough(_ name: String, boundary extra: Set<String> = []) {
      let boundaries = scopeBoundary.union(extra)
      for index in stride(from: stack.count - 1, through: 1, by: -1) {
        if boundaries.contains(stack[index].name) { return }
        if stack[index].name == name {
          while stack.count > index { closeTop() }
          return
        }
      }
    }
    func starts(with text: String, at index: Int) -> Bool {
      let t = Array(text)
      guard index + t.count <= s.count else { return false }
      return Array(s[index..<index + t.count]) == t
    }

    while i < s.count {
      if let end = rawTextEnd {
        // 原样文字：读到 `</end` 为止（文字里的实体在 textarea / title 里照解，script / style 里无所谓）
        var j = i
        while j < s.count, !(s[j] == "<" && j + 1 < s.count && s[j + 1] == "/" && starts(with: end, at: j + 2)) { j += 1 }
        let text = String(s[i..<j])
        append(.text(end == "script" || end == "style" ? text : decodeEntities(text)))
        i = j
        closeTop()
        rawTextEnd = nil
        continue
      }
      guard s[i] == "<" else {
        var j = i
        while j < s.count, s[j] != "<" { j += 1 }
        append(.text(decodeEntities(String(s[i..<j]))))
        i = j
        continue
      }
      if starts(with: "<!--", at: i) {
        i += 4
        while i < s.count, !starts(with: "-->", at: i) { i += 1 }
        i = min(i + 3, s.count)
        continue
      }
      if starts(with: "<!", at: i) || starts(with: "<?", at: i) {
        while i < s.count, s[i] != ">" { i += 1 }
        i += 1
        continue
      }
      let next = i + 1 < s.count ? s[i + 1] : " "
      if next == "/" {
        i += 2
        var name = ""
        while i < s.count, s[i] != ">" { name.append(s[i]); i += 1 }
        i += 1
        let lowered = name.trimmingCharacters(in: .whitespaces).lowercased()
        for index in stride(from: stack.count - 1, through: 1, by: -1) where stack[index].name == lowered {
          while stack.count > index { closeTop() }
          break
        }
        continue
      }
      guard next.isLetter else {
        // 孤零零的 `<`：当成文字
        append(.text("<"))
        i += 1
        continue
      }
      // 开始标签：名字、属性、可选的 `/`
      i += 1
      var name = ""
      while i < s.count, !s[i].isWhitespace, s[i] != "/", s[i] != ">" { name.append(s[i]); i += 1 }
      name = name.lowercased()
      var attrs: [String: String] = [:]
      var selfClosing = false
      while i < s.count, s[i] != ">" {
        let ch = s[i]
        if ch.isWhitespace { i += 1; continue }
        if ch == "/" {
          selfClosing = true
          i += 1
          continue
        }
        var key = ""
        while i < s.count, !s[i].isWhitespace, s[i] != "=", s[i] != "/", s[i] != ">" { key.append(s[i]); i += 1 }
        var value = ""
        var j = i
        while j < s.count, s[j].isWhitespace { j += 1 }
        if j < s.count, s[j] == "=" {
          j += 1
          while j < s.count, s[j].isWhitespace { j += 1 }
          if j < s.count, s[j] == "\"" || s[j] == "'" {
            let quote = s[j]
            j += 1
            while j < s.count, s[j] != quote { value.append(s[j]); j += 1 }
            j = min(j + 1, s.count)
          } else {
            while j < s.count, !s[j].isWhitespace, s[j] != ">" { value.append(s[j]); j += 1 }
          }
          i = j
        }
        if !key.isEmpty { attrs[key.lowercased()] = decodeEntities(value) }
      }
      i += 1

      // 省略的结束标签（照 HTML 的规矩）
      if closesP.contains(name) { closeThrough("p", boundary: ["button"]) }
      switch name {
      case "li": closeThrough("li", boundary: ["ul", "ol"])
      case "dd", "dt": closeThrough("dd", boundary: ["dl"]); closeThrough("dt", boundary: ["dl"])
      case "option": closeThrough("option", boundary: ["select", "datalist"])
      case "optgroup": closeThrough("option"); closeThrough("optgroup")
      case "tr": closeThrough("td", boundary: ["tr", "table"]); closeThrough("th", boundary: ["tr", "table"]); closeThrough("tr", boundary: ["table"])
      case "td", "th": closeThrough("td", boundary: ["tr", "table"]); closeThrough("th", boundary: ["tr", "table"])
      case "label": closeThrough("label")
      case "button": closeThrough("button")
      case "a": closeThrough("a")
      default: break
      }
      if headings.contains(name) { for heading in headings { closeThrough(heading) } }
      if void.contains(name) || selfClosing {
        append(.element(Element(name: name, attrs: attrs)))
        continue
      }
      stack.append(Element(name: name, attrs: attrs))
      if rawText.contains(name) { rawTextEnd = name }
    }
    while stack.count > 1 { closeTop() }
    return stack[0]
  }

  // MARK: - 实体

  /// 解开实体：`&amp;` 一类具名的与 `&#160;` / `&#xA0;` 数字写法的。认不出的原样留着（浏览器也这样）。
  static func decodeEntities(_ text: String) -> String {
    guard text.contains("&") else { return text }
    var out = ""
    var rest = Substring(text)
    while let amp = rest.firstIndex(of: "&") {
      out += rest[rest.startIndex..<amp]
      let after = rest.index(after: amp)
      var cursor = after
      var digits = ""
      var hex = false
      if cursor < rest.endIndex, rest[cursor] == "#" {
        cursor = rest.index(after: cursor)
        if cursor < rest.endIndex, rest[cursor] == "x" || rest[cursor] == "X" {
          hex = true
          cursor = rest.index(after: cursor)
        }
        while cursor < rest.endIndex, rest[cursor].isHexDigit, digits.count < 8 {
          digits.append(rest[cursor])
          cursor = rest.index(after: cursor)
        }
        if !digits.isEmpty, cursor < rest.endIndex, rest[cursor] == ";",
          let value = UInt32(digits, radix: hex ? 16 : 10), let scalar = Unicode.Scalar(value)
        {
          out.unicodeScalars.append(scalar)
          rest = rest[rest.index(after: cursor)...]
          continue
        }
      } else {
        var name = ""
        while cursor < rest.endIndex, rest[cursor].isLetter || rest[cursor].isNumber, name.count < 32 {
          name.append(rest[cursor])
          cursor = rest.index(after: cursor)
        }
        if !name.isEmpty, cursor < rest.endIndex, rest[cursor] == ";", let decoded = HtmlEntities.named(Substring(name)) {
          out += decoded
          rest = rest[rest.index(after: cursor)...]
          continue
        }
      }
      out += "&"
      rest = rest[after...]
    }
    out += rest
    return out
  }

  // MARK: - 文字

  /// 像 HTML 排版那样收空白：连续的空白收成一个空格，回车换行也算，两头去掉。
  static func flatten(_ text: String) -> String {
    var out = ""
    var pendingSpace = false
    for ch in text {
      if ch.isWhitespace || ch == "\u{feff}" {
        pendingSpace = !out.isEmpty
      } else {
        if pendingSpace { out.append(" ") }
        out.append(ch)
        pendingSpace = false
      }
    }
    return out
  }

  /// omp 把一段行内文字收拢的办法（`normalizeSpans`）：不成换行的空白收成空格、贴着硬换行的空白去掉、两头修齐。
  /// `br` 在收之前已经记成了 `\n`。
  static func normalizeSpans(_ text: String) -> String {
    // 不成换行的空白收成一个空格
    var collapsed = ""
    var inRun = false
    for ch in text {
      if ch == "\n" {
        collapsed.append(ch)
        inRun = false
      } else if isSpace(ch) {
        if !inRun { collapsed.append(" ") }
        inRun = true
      } else {
        collapsed.append(ch)
        inRun = false
      }
    }
    // 贴着硬换行的一个空格去掉（两边各一个）
    var out = ""
    let chars = Array(collapsed)
    var index = 0
    while index < chars.count {
      let ch = chars[index]
      if ch == "\n" {
        if out.last == " " { out.removeLast() }
        out.append("\n")
        if index + 1 < chars.count, chars[index + 1] == " " { index += 1 }
      } else {
        out.append(ch)
      }
      index += 1
    }
    // 两头修齐
    return String(out.drop(while: { isSpace($0) }).reversed().drop(while: { isSpace($0) }).reversed())
  }

  private static func isSpace(_ ch: Character) -> Bool {
    ch.isWhitespace || ch == "\u{feff}"
  }
}
