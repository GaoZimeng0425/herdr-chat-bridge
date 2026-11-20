import Foundation

/// bridge `--status-json` 的 stdout 状态行（一行一 JSON）。
struct StatusLine: Equatable {
    var hc: String        // "up" | "down"
    var agents: Int
    var terminals: Int
    var listen: String
    var bridgeVersion: String
    var hcVersion: String

    static func parse(_ line: String) -> StatusLine? {
        guard let data = line.data(using: .utf8) else { return nil }
        let fields = try? JSONDecoder().decode(Fields.self, from: data)
        guard let f = fields else { return nil }
        return StatusLine(
            hc: f.hc, agents: f.agents, terminals: f.terminals,
            listen: f.listen, bridgeVersion: f.bridgeVersion, hcVersion: f.hcVersion
        )
    }

    private struct Fields: Decodable {
        let ev: String
        let hc: String
        let agents: Int
        let terminals: Int
        let listen: String
        let bridgeVersion: String
        let hcVersion: String
    }
}

/// 崩溃重启退避：1s 起、翻倍、封顶 30s（与 bridge 内部 hc 重连节奏一致）。
enum Backoff {
    static func next(attempt: Int, baseMs: Int = 1000, maxMs: Int = 30_000) -> Int {
        let ms = baseMs * (1 << min(attempt, 30))
        return min(ms, maxMs)
    }
}
