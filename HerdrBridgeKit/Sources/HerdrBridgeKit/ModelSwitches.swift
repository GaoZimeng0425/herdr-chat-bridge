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

/// 正在进行的切换，按终端记：同一终端同时只有一个；带着「这一次是手机发起的」记号——只够这一次切换用：第一次放行
/// 之后只在 `burst` 内再认同一个目标，过了这次切换的时限也作废。
actor ModelSwitches {

  /// 回复进行中发 `/model`，Claude 一次切换连问两次、相隔几十毫秒（2.1.358 实测，第二次的 from_model 还是旧的）；
  /// 第二次不放行就照样弹框。
  static let burst: Duration = .seconds(2)

  private struct Pending {
    var alias: String
    var expires: ContinuousClock.Instant
    var allowedAt: ContinuousClock.Instant?
    var confirmed = false
  }

  private var pending: [String: Pending] = [:]

  /// 占住这个终端；上面已经有一次在进行 → false。
  func begin(terminal: String, alias: String, limit: Duration) -> Bool {
    guard pending[terminal] == nil else { return false }
    pending[terminal] = Pending(alias: alias, expires: .now + limit)
    return true
  }

  func end(terminal: String) {
    pending[terminal] = nil
  }

  /// 钩子问「这次放不放行」。只认换成本次要的那个系列。
  func consumeAllowance(terminal: String, toModel: String) -> Bool {
    let now = ContinuousClock.now
    guard var entry = pending[terminal], now < entry.expires, Self.matches(toModel, alias: entry.alias) else { return false }
    if let first = entry.allowedAt { return now - first < Self.burst }
    entry.allowedAt = now
    pending[terminal] = entry
    return true
  }

  func confirm(terminal: String, toModel: String) {
    guard let entry = pending[terminal], Self.matches(toModel, alias: entry.alias) else { return }
    pending[terminal]?.confirmed = true
  }

  func isConfirmed(terminal: String) -> Bool {
    pending[terminal]?.confirmed == true
  }

  private static func matches(_ model: String, alias: String) -> Bool {
    shortModelName(model).contains(alias)
  }
}
