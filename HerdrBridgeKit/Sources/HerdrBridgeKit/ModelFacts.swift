import Foundation

/// 这个终端上 Claude 此刻用的模型与 effort（model-effort-picker 01），由 Mods 的报到带来（`hello` 的 `model` / `effort`）。
/// 各自带着 Mods 看到它的时刻（epoch 毫秒），与回复记录比新旧。
public struct ModelFacts: Sendable, Equatable {
  public struct Model: Sendable, Equatable {
    /// 完整模型号，如 `claude-opus-5-6`（可能带 `[1m]` 之类的后缀）。
    public var id: String
    public var at: Int64
    /// 换之前的模型（`PostModelSwitch` 报的）：换的时候还在生成的那条回复落盘更晚、用的还是它，不能盖回去。
    public var replaced: String? = nil
  }

  public struct Effort: Sendable, Equatable {
    public var level: String
    /// 这一档是哪个模型的。
    public var model: String
    public var at: Int64
  }

  public var model: Model?
  public var effort: Effort?

  public var isEmpty: Bool { model == nil && effort == nil }

  /// 逐项取时刻更新的那个；没带的项保留手上的。返回有没有变。
  mutating func merge(_ newer: ModelFacts) -> Bool {
    let before = self
    if var next = newer.model, next.at >= (model?.at ?? .min) {
      if next.replaced == nil, next.id == model?.id { next.replaced = model?.replaced }
      model = next
    }
    if let next = newer.effort, next.at >= (effort?.at ?? .min) { effort = next }
    return self != before
  }

  /// 线上格式 `"model":{"id","at"}`、`"effort":{"level","model","at"}`；认不出的项当没带。
  static func parse(_ envelope: [String: HcJSON]) -> ModelFacts? {
    var facts = ModelFacts()
    if let id = envelope["model"]?["id"]?.string, !id.isEmpty, let at = envelope["model"]?["at"]?.int64 {
      facts.model = Model(id: id, at: at)
    }
    if let level = envelope["effort"]?["level"]?.string, !level.isEmpty,
      let model = envelope["effort"]?["model"]?.string, let at = envelope["effort"]?["at"]?.int64
    {
      facts.effort = Effort(level: level, model: model, at: at)
    }
    return facts.isEmpty ? nil : facts
  }
}

/// 卡片上的短名：去掉 `claude-` 前缀与 `[…]` 后缀。
func shortModelName(_ id: String) -> String {
  let bare = withoutSuffix(id)
  return bare.hasPrefix("claude-") ? String(bare.dropFirst("claude-".count)) : bare
}

private func withoutSuffix(_ id: String) -> String {
  String(id.prefix { $0 != "[" })
}

/// 没存过档位时 Claude 给的默认档，只列实测过的（2027-01-02，Claude Code 2.1.358）：别的模型不猜。
private let measuredDefaultEfforts = [
  "claude-sonnet-5-6": "medium", "claude-haiku-5-5": "medium", "claude-fable-5-2": "medium",
]

/// 默认设置（只读）里这个模型的档位：存过的 → 实测过的默认档 → 空。顶层 `effortLevel` 不参与（实测不跟随）。
func defaultEffort(forModel id: String, claudeDir: URL?) -> String {
  let saved = savedEffort(forModel: id, claudeDir: claudeDir)
  return saved.isEmpty ? measuredDefaultEffort(forModel: id) : saved
}

func measuredDefaultEffort(forModel id: String) -> String {
  measuredDefaultEfforts[withoutSuffix(id)] ?? ""
}

/// 默认设置里这个模型存过的档位；没存过为空。
func savedEffort(forModel id: String, claudeDir: URL?) -> String {
  let file = (claudeDir ?? defaultClaudeDir()).appendingPathComponent("settings.json")
  let saved = (try? Data(contentsOf: file)).flatMap(HcJSON.parse)?["modelSettings"]
  for key in [id, withoutSuffix(id)] {
    if let level = saved?[key]?["effortLevel"]?.string, !level.isEmpty { return level }
  }
  return ""
}

/// 把 Mods 报的当前值叠到回复记录推出的值上：按时间取新的。Mods 没报过模型（旧版、没装）就原样不动。
func applyModelFacts(_ facts: ModelFacts, to tail: TranscriptTail, claudeDir: URL?) -> TranscriptTail {
  guard let reported = facts.model else { return tail }
  var result = tail
  let takesReported = reported.at >= tail.modelAt || reported.replaced.map(shortModelName) == tail.model
  if takesReported { result.model = shortModelName(reported.id) }

  // 这个模型的几个来源里取最新的一档；换过模型后，别的模型的档位不算数
  var candidates: [(level: String, at: Int64)] = []
  if !tail.effort.isEmpty, tail.model == result.model { candidates.append((tail.effort, tail.effortAt)) }
  if let effort = facts.effort, shortModelName(effort.model) == result.model {
    candidates.append((effort.level, effort.at))
  }
  if let newest = candidates.max(by: { $0.at < $1.at }) {
    result.effort = newest.level
  } else if takesReported {
    result.effort = defaultEffort(forModel: reported.id, claudeDir: claudeDir)
  }
  result.contextWindowTokens = result.contextUsedTokens > 0 ? contextWindowTokens(forModel: result.model) : 0
  return result
}
