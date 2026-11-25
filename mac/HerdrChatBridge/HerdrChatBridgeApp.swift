#if os(macOS)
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
        // 配对二维码小窗（LSUIElement app 可开常规窗口；openWindow 前需 activate）
        Window("配对二维码", id: "pair-qr") {
            PairQrView(runtime: delegate.runtime)
                .preferredColorScheme(.dark)
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 320, height: 420)
    }
}

/// 菜单栏图标：C·herd 剪影按状态加缀（语义沿袭 BridgeProcess 时代：hc 通/未通/未运行）。
struct StatusBarIcon: View {
    @ObservedObject var runtime: BridgeRuntime

    var body: some View {
        let status: StatusBarGlyph.Status
        if !runtime.running { status = .off }
        else if runtime.hcUp == true { status = .up }
        else { status = .hcDown }
        return Label {
            Text("Herdr Chat Bridge")
        } icon: {
            Image(nsImage: StatusBarGlyph.image(status))
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let runtime = BridgeRuntime()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await runtime.start() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // 进程退出即带走服务端与 hc 连接（单进程体系，无子进程要收）；
        // 唯独 hook 套接字文件会留在磁盘上，同步删掉（残留也只是 connect 被拒，属整洁）
        try? FileManager.default.removeItem(at: runtime.hookInstaller.socketURL)
    }
}
#endif
