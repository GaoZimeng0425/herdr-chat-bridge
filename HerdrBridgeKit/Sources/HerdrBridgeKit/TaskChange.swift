import Foundation

/// 任务变更（parity-1-discover 00）：TaskCreate / TaskUpdate 两个工具调用的结构化形态，
/// 客户端据此重建任务清单（任务清单的数据源是这两个工具——TodoWrite 在本机历史会话里 0 次）。
/// 独立易碎模块：入参与结果文本都是 Claude 的内部约定，认不出的形状一律静默跳过，永不抛错。
public enum ChatTaskChange: Equatable, Sendable {
  /// TaskCreate：标题与说明取入参；编号只在工具结果文本里——结果未到 / 认不出时为 nil（不上线）。
  case created(id: Int?, title: String, description: String)
  /// TaskUpdate：编号与状态入参里就有；状态原样透传（pending / in_progress / completed）。
  case status(id: Int, status: String)
}

/// 工具入参 → 任务变更。TaskUpdate 调用一出现就齐；TaskCreate 此刻只知标题与说明，编号等
/// 结果回填（见 attachToolResult）。其余工具、入参认不出 → nil。
func taskChange(name: String, input: HcJSON?) -> ChatTaskChange? {
  switch name {
  case "TaskCreate":
    guard let title = input?["subject"]?.string else { return nil }
    return .created(id: nil, title: title, description: input?["description"]?.string ?? "")
  case "TaskUpdate":
    guard let id = input?["taskId"]?.intValue, let status = input?["status"]?.string else { return nil }
    return .status(id: id, status: status)
  default:
    return nil
  }
}

/// TaskCreate 的结果文本 `Task #4 created successfully: …` → 4。编号不连续（见过 #1 后直接 #4），
/// 只能从这里读；认不出（格式变了、报错文本、别的工具的结果）→ nil。
func createdTaskId(_ result: String) -> Int? {
  let prefix = "Task #"
  guard result.hasPrefix(prefix) else { return nil }
  let rest = result.dropFirst(prefix.count)
  let digits = rest.prefix(while: { $0.isASCII && $0.isNumber })
  guard
    !digits.isEmpty,
    let id = Int(digits),
    rest.dropFirst(digits.count).hasPrefix(" created successfully")
  else { return nil }
  return id
}
