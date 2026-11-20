import SwiftUI

struct MenuView: View {
    @ObservedObject var state: AppState
    let bridge: BridgeProcess
    @State private var loginItemOn = LoginItem.isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(state.hcLabel).font(.headline)
            if let s = state.status {
                Text("agent \(s.agents) 个 · 终端 \(s.terminals) 个").font(.caption)
                Text("ws://\(s.listen)/v1").font(.caption).foregroundStyle(.secondary)
                Text("bridge \(s.bridgeVersion)").font(.caption2).foregroundStyle(.tertiary)
            } else if state.alive {
                Text("等待 bridge 状态…").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)

        Divider()

        Button(state.alive ? "停止 bridge" : "启动 bridge") {
            if state.alive { bridge.stop() } else { bridge.start() }
        }
        Button("打开日志") {
            let log = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Logs/herdr-chat-bridge.log")
            NSWorkspace.shared.activateFileViewerSelecting([log])
        }
        Toggle("开机自动启动", isOn: $loginItemOn)
            .toggleStyle(.checkbox)
            .onChange(of: loginItemOn) { on in LoginItem.setEnabled(on) }

        Divider()

        Button("退出") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
