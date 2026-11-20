import SwiftUI

@main
struct HerdrChatBridgeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuView(state: delegate.state, bridge: delegate.bridge)
        } label: {
            StatusBarIcon(state: delegate.state)
        }
    }
}

/// 菜单栏图标：按 bridge/hc 状态换。
struct StatusBarIcon: View {
    @ObservedObject var state: AppState

    var body: some View {
        let icon: String
        if !state.alive { icon = "antenna.radiowaves.left.and.right.slash" }
        else if state.status?.hc == "up" { icon = "antenna.radiowaves.left.and.right" }
        else { icon = "exclamationmark.triangle" }
        return Label("Herdr Chat Bridge", systemImage: icon)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()
    lazy var bridge = BridgeProcess(state: state)

    func applicationDidFinishLaunching(_ notification: Notification) {
        bridge.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        bridge.stop() // 退出 app 带走子进程
    }
}
