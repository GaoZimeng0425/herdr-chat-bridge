import GRPCCore

/// 读屏与按键的 seam（stateless-bridge 12：读屏兜底与 ReadScreen）。真实现是 ``HcClient``。
public protocol TerminalScreen: Sendable {
  /// 可见屏幕文字；`lines` = 屏幕之上再带几行历史（0 = 只要可见屏）。
  func readScreen(terminal: String, lines: Int) async throws -> String
  /// 按键（hc 键名：up / down / enter / esc …）。
  func pressKeys(terminal: String, keys: [String]) async throws
}

extension HcClient: TerminalScreen {
  /// hc `terminal.read`；失败 → UNAVAILABLE（前缀 `hc read`）。
  public func readScreen(terminal: String, lines: Int) async throws -> String {
    let result: HcJSON
    do {
      result = try await request(
        "terminal.read", params: ["terminal": .string(terminal), "lines": .number(Double(max(lines, 0)))]
      )
    } catch let cancelled as CancellationError {
      throw cancelled
    } catch {
      throw RPCError(code: .unavailable, message: "hc read: \(error)")
    }
    return result["text"]?.string ?? ""
  }

  /// hc `terminal.keys`（hc 先等约 3 秒无人打字再按）；失败 → UNAVAILABLE（前缀 `hc keys`）。
  public func pressKeys(terminal: String, keys: [String]) async throws {
    try await passthrough(
      "terminal.keys",
      params: ["terminal": .string(terminal), "keys": .array(keys.map { .string($0) })],
      failPrefix: "hc keys"
    )
  }
}
