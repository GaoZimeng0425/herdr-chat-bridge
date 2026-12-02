import GRPCCore

extension HcClient {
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
}
