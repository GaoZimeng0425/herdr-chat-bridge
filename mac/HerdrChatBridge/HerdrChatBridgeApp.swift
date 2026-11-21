import SwiftUI

@main
struct HerdrChatBridgeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuView(runtime: delegate.runtime)
        } label: {
            StatusBarIcon(runtime: delegate.runtime)
        }
    }
}

/// 菜单栏图标：按服务端/hc 状态换（沿袭 BridgeProcess 时代的语义）。
struct StatusBarIcon: View {
    @ObservedObject var runtime: BridgeRuntime

    var body: some View {
        let icon: String
        if !runtime.running { icon = "antenna.radiowaves.left.and.right.slash" }
        else if runtime.hcUp == true { icon = "antenna.radiowaves.left.and.right" }
        else { icon = "exclamationmark.triangle" }
        return Label("Herdr Chat Bridge", systemImage: icon)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let runtime = BridgeRuntime()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await runtime.start() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // 进程退出即带走服务端与 hc 连接（单进程体系，无子进程要收）
    }
}
