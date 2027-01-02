import Foundation

/// Claude Code 的 `PreModelSwitch` / `PostModelSwitch` 钩子报来的一次换模型（model-effort-picker 03）。
public struct ModelSwitchHook: Sendable, Equatable {
  public enum Event: String, Sendable {
    case pre = "PreModelSwitch"
    case post = "PostModelSwitch"
  }

  /// 钩子进程的 `HC_TERMINAL_ID`。
  public var terminal: String
  public var sessionId: String
  public var event: Event
  public var fromModel: String
  public var toModel: String

  public init(terminal: String, sessionId: String, event: Event, fromModel: String, toModel: String) {
    self.terminal = terminal
    self.sessionId = sessionId
    self.event = event
    self.fromModel = fromModel
    self.toModel = toModel
  }

  /// 钩子的标准输入原样 + 终端号；认不出为 nil。
  static func parse(_ body: Data, terminal: String) -> ModelSwitchHook? {
    guard !terminal.isEmpty, let json = HcJSON.parse(body),
      let event = json["hook_event_name"]?.string.flatMap(Event.init(rawValue:)),
      let sessionId = json["session_id"]?.string, let to = json["to_model"]?.string, !to.isEmpty
    else { return nil }
    return ModelSwitchHook(
      terminal: terminal, sessionId: sessionId, event: event, fromModel: json["from_model"]?.string ?? "",
      toModel: to)
  }

  /// 放行确认框的回话；别的情形一律回空（不表态，Claude 照常弹框）。
  static let allow = Data(
    #"{"hookSpecificOutput":{"hookEventName":"PreModelSwitch","permissionDecision":"allow"}}"#.utf8)
}

/// 一次切换要换的那一项。
enum SettingChange: Equatable, Sendable {
  case model(alias: String)
  case effort(level: String)
}

/// `/effort` 命令的输出行说了什么。
enum EffortOutcome: Equatable, Sendable {
  case applied
  /// 命令说没改成；带它的原话。
  case refused(String)
}

/// 正在进行的切换，按终端记：同一终端同时只有一个（换模型与换 effort 互斥）；换模型带着「这一次是手机发起的」记号——只够
/// 这一次切换用：第一次放行之后只在 `burst` 内再认同一个目标，过了这次切换的时限也作废。
actor ModelSwitches {

  /// 回复进行中发 `/model`，Claude 一次切换连问两次、相隔几十毫秒（2.1.358 实测，第二次的 from_model 还是旧的）；
  /// 第二次不放行就照样弹框。
  static let burst: Duration = .seconds(2)

  private struct Pending {
    var change: SettingChange
    var expires: ContinuousClock.Instant
    var allowedAt: ContinuousClock.Instant?
    var confirmed = false
    /// 最近一条命令行是不是本次这句 `/effort <档>`——紧跟着的输出行才算它的结果。
    var sawCommand = false
    var effort: EffortOutcome?

    var alias: String? {
      if case .model(let alias) = change { alias } else { nil }
    }
  }

  private var pending: [String: Pending] = [:]

  /// 占住这个终端；上面已经有一次在进行 → false。
  func begin(terminal: String, change: SettingChange, limit: Duration) -> Bool {
    guard pending[terminal] == nil else { return false }
    pending[terminal] = Pending(change: change, expires: .now + limit)
    return true
  }

  func end(terminal: String) {
    pending[terminal] = nil
  }

  /// 钩子问「这次放不放行」。只认换成本次要的那个系列。
  func consumeAllowance(terminal: String, toModel: String) -> Bool {
    let now = ContinuousClock.now
    guard var entry = pending[terminal], let alias = entry.alias, now < entry.expires,
      Self.matches(toModel, alias: alias)
    else { return false }
    if let first = entry.allowedAt { return now - first < Self.burst }
    entry.allowedAt = now
    pending[terminal] = entry
    return true
  }

  func confirm(terminal: String, toModel: String) {
    guard let alias = pending[terminal]?.alias, Self.matches(toModel, alias: alias) else { return }
    pending[terminal]?.confirmed = true
  }

  func isConfirmed(terminal: String) -> Bool {
    pending[terminal]?.confirmed == true
  }

  /// 主会话 command 门的一行：认出本次 `/effort` 的输出行就记下结果。
  func observeCommandRow(terminal: String, text: String) {
    guard var entry = pending[terminal], case .effort(let level) = entry.change, entry.effort == nil else { return }
    if let name = ClaudeRowDictionary.tagged("command-name", in: text) {
      entry.sawCommand = name == "/effort" && ClaudeRowDictionary.tagged("command-args", in: text) == level
    }
    if entry.sawCommand, let output = ClaudeRowDictionary.tagged("local-command-stdout", in: text) {
      // 被环境变量或组织设置锁住时，命令会说没改成（原话各不相同）
      let applied = output.hasPrefix("Set effort level to \(level)") && !output.contains("CLAUDE_CODE_EFFORT_LEVEL")
      entry.effort = applied ? .applied : .refused(output)
    }
    pending[terminal] = entry
  }

  func effortOutcome(terminal: String) -> EffortOutcome? {
    pending[terminal]?.effort
  }

  private static func matches(_ model: String, alias: String) -> Bool {
    shortModelName(model).contains(alias)
  }
}
