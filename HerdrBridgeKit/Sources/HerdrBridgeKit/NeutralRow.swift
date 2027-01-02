import Foundation

/// 中立行（ADR 0001；GLOSSARY「中立行」）：各 agent 的词典把自家记录翻成的统一形状，投影只吃这个、不认任何一家的原始记录。
/// 词典只管「这条记录算什么」——分类、原文、图片引用、工具摘要与任务变更；成组、去重、编号、回填、提示行排在哪，
/// 这些画法规矩只在投影里（`TranscriptProjection`）。每一行带稳定编号（这一条第一行记录的编号）与关联号（工具调用号、
/// 图片引用里的块号），使落盘的行能取代进行中的块。
struct NeutralRow: Equatable, Sendable {
  enum Kind: Equatable, Sendable {
    /// 你说的一句话（含插进这一轮的排队附件）。`spokenId` = 认「同一句只出一次」用的编号：同一句从两条路来时留在先到的位置。
    case user(text: String, images: [ImageRefValue], spokenId: String)
    /// AI 的内容块，按记录里的先后；`landedTools` = 这条记录里出现过的全部工具调用号（含不出卡的外壳工具）。
    /// `reply` = 这条是一次真正的回复时它用的模型与 effort（切换提示行只比这些；子代理、合成行、没有模型的不给）。
    case assistant(parts: [NeutralPart], landedTools: [String], reply: ReplyConfig? = nil)
    /// 工具结果（一条记录里可能有好几个），连同工具看的图。投影只回填对得上出现过的调用的结果。
    case toolResults(results: [NeutralToolResult], images: [ImageRefValue])
    /// 提示行：已压缩上下文 / 已打断 / API 出错（带原文）/ 队友消息。切换提示行不从这里来——投影比较前后两条回复得出
    case notice(ProjectedNoticeValue)
  }

  /// 这一条第一行记录的编号（稳定；同一行只认第一次）
  let id: String
  /// 第一行记录的时间戳，只用于显示
  let ts: String
  let kind: Kind
}

/// 一条回复用的模型与 effort。`modelName` = 给人看的名字（词典认，认不出的原样）；比较用 `model`。
struct ReplyConfig: Equatable, Sendable {
  let model: String
  let modelName: String
  var effort: String?
}

/// AI 的内容块。词典已经丢弃空正文、空思考与不出卡的工具。
enum NeutralPart: Equatable, Sendable {
  case text(String)
  /// 思考的原文（投影按历史上的上限截断）
  case thinking(String)
  /// 工具调用的开始：`id` = 工具调用号；摘要与任务变更由词典按自家的工具约定算好
  case tool(id: String, name: String, summary: String, task: ChatTaskChange?)
}

/// 一个工具结果：成败、预览（截 500 字的原文）与 TaskCreate 回填的编号（认不出为 nil），由词典按自家的结果格式算好。
struct NeutralToolResult: Equatable, Sendable {
  let toolUseId: String
  let ok: Bool
  let preview: String
  let createdTaskId: Int?
}

/// 词典（ADR 0001；GLOSSARY「词典」）：把一种 agent 自家的记录翻成中立行。只认自家的记录格式，不含画法规矩。
/// 新增一种 agent = 多一本词典；投影与协议不动。
protocol RowDictionary: Sendable {
  associatedtype Record

  /// 一段记录（按文件先后）→ 中立行。分支选择归词典：各家的会话树不同，投影只看到一线中立行。
  /// 不该显示的记录在这里丢弃。
  func rows(from records: [Record]) -> [NeutralRow]
}
