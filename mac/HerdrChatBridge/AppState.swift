import Foundation
import Combine

/// 菜单栏显示的状态（由 BridgeProcess 的状态行驱动）。
final class AppState: ObservableObject {
    @Published var running = false          // 子进程是否被要求运行（用户意图）
    @Published var alive = false            // 子进程当前是否活着
    @Published var status: StatusLine?

    var hcLabel: String {
        guard alive else { return "未运行" }
        guard let s = status else { return "连接中…" }
        return s.hc == "up" ? "已连接 hc \(s.hcVersion)" : "hc 重连中…"
    }
}
