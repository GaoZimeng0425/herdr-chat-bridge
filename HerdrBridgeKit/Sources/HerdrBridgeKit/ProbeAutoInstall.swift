import Foundation

/// 「启动时自动装」的开关：没设过 = 开；用户在菜单里卸载过就关掉，否则下一次启动又给装回去——「卸掉」就成了空话。
/// 装回去走菜单，同时重新打开。按 agent 种类各记一个：Mods（claude-code）沿用 mods-live-channel 04 起一直在用的键，
/// 老的设置不丢；omp 的探头是 agent-adapters 05 加的。
public enum ProbeAutoInstall {

  /// Mods 的那一个一直叫这个键。
  static let modsKey = "modsAutoInstall"

  static func key(for kind: String) -> String {
    kind == "claude-code" ? modsKey : "\(kind)ProbeAutoInstall"
  }

  public static func isEnabled(_ kind: String, defaults: UserDefaults = .standard) -> Bool {
    defaults.object(forKey: key(for: kind)) as? Bool ?? true
  }

  public static func setEnabled(_ enabled: Bool, for kind: String, defaults: UserDefaults = .standard) {
    defaults.set(enabled, forKey: key(for: kind))
  }
}
