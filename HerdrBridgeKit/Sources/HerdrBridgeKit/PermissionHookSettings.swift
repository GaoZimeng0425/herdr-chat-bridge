import Foundation

/// Claude settings.json 里 PermissionRequest hook 的合并与撤回（09 票，纯函数）。
///
/// 三条纪律（spec「hook 端点与安装」）在这里落成可测的形状：
/// - 只认领 command 里带 `marker` 的条目，别人的 hook（NemoNotch、Orca…）原样不动；
/// - install 先撤回再追加，所以重复安装不会出现重复条目；
/// - uninstall 只拆因摘掉我们的条目而变空的容器，其余结构原样保留。
/// 文件 I/O（备份、原子写）在 `PermissionHookInstaller`。
public enum PermissionHookSettings {

  /// 认领标记：hook 脚本文件名，出现在 command 里。
  public static let marker = "herdr-chat-bridge-permission-hook"
  /// 阻塞式 hook 的超时（24 小时；2026-12-02 实测 Claude Code 2.1.333 接受 `"timeout": 86400`）。
  public static let timeoutSeconds: Int64 = 86_400

  public struct Malformed: Error, CustomStringConvertible, Sendable {
    public let description: String
  }

  public static func isInstalled(_ settings: HcJSON) -> Bool {
    let groups = settings["hooks"]?["PermissionRequest"]?.array ?? []
    return groups.contains { group in
      (group["hooks"]?.array ?? []).contains(where: isOurs)
    }
  }

  public static func install(into settings: HcJSON, command: String) throws -> HcJSON {
    let cleaned = try uninstall(from: settings)
    var root = cleaned.object ?? [:]
    var hooks = root["hooks"]?.object ?? [:]
    let groups = hooks["PermissionRequest"]?.array ?? []
    let entry: HcJSON = [
      "type": "command",
      "command": .string(command),
      "timeout": .number(Double(timeoutSeconds)),
    ]
    hooks["PermissionRequest"] = .array(groups + [["matcher": "*", "hooks": [entry]]])
    root["hooks"] = .object(hooks)
    return .object(root)
  }

  public static func uninstall(from settings: HcJSON) throws -> HcJSON {
    guard var root = settings.object else {
      throw Malformed(description: "settings.json 顶层不是对象")
    }
    guard let hooksValue = root["hooks"] else { return settings }
    guard var hooks = hooksValue.object else {
      throw Malformed(description: "settings.json 的 hooks 不是对象")
    }
    guard let groupsValue = hooks["PermissionRequest"] else { return settings }
    guard let groups = groupsValue.array else {
      throw Malformed(description: "settings.json 的 hooks.PermissionRequest 不是数组")
    }
    guard isInstalled(settings) else { return settings }

    let kept: [HcJSON] = groups.compactMap { group in
      guard let entries = group["hooks"]?.array, entries.contains(where: isOurs) else { return group }
      let others = entries.filter { !isOurs($0) }
      guard !others.isEmpty, var object = group.object else { return nil }
      object["hooks"] = .array(others)
      return .object(object)
    }
    hooks["PermissionRequest"] = kept.isEmpty ? nil : .array(kept)
    root["hooks"] = hooks.isEmpty ? nil : .object(hooks)
    return .object(root)
  }

  /// 安装前的 settings.json：原字节，或文件本来就不存在。
  public enum Pristine: Sendable, Equatable {
    case bytes(Data)
    case absent
  }

  /// 卸载后要写回的字节，nil = 删掉文件。撤回结果与安装前快照语义相等时原样还回
  /// 快照（缩进、键序、转义都是用户自己的；原本没有文件就删掉）；装上之后用户又改过
  /// 别的，就写撤回结果。
  public static func uninstalledBytes(current: Data, pristine: Pristine?) throws -> Data? {
    guard let parsed = HcJSON.parse(current) else {
      throw Malformed(description: "settings.json 不是合法 JSON")
    }
    let restored = try uninstall(from: parsed)
    switch pristine {
    case .bytes(let bytes) where HcJSON.parse(bytes) == restored: return bytes
    case .absent where restored == [:]: return nil
    default: return render(restored)
    }
  }

  /// 写回格式：两格缩进、键排序、不转义斜杠、末尾换行。
  public static func render(_ settings: HcJSON) -> Data {
    let options: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let data = (try? JSONSerialization.data(withJSONObject: settings.foundationValue, options: options)) ?? Data("{}".utf8)
    return data + Data("\n".utf8)
  }

  private static func isOurs(_ entry: HcJSON) -> Bool {
    entry["command"]?.string?.contains(marker) == true
  }
}

extension HcJSON {
  /// 转回 JSONSerialization 能吃的 Foundation 值（整值数字写成整数）。
  var foundationValue: Any {
    switch self {
    case .null: return NSNull()
    case .bool(let b): return b
    case .number(let d):
      if let i = int64 { return i }
      return d
    case .string(let s): return s
    case .array(let a): return a.map(\.foundationValue)
    case .object(let o): return o.mapValues(\.foundationValue)
    }
  }
}
