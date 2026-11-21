import SwiftUI

struct MenuView: View {
    @ObservedObject var runtime: BridgeRuntime
    @State private var loginItemOn = LoginItem.isEnabled
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(runtime.hcLabel).font(.headline)
            if runtime.running {
                Text("agent \(runtime.agentsCount) 个 · 终端 \(runtime.terminalsCount) 个")
                    .font(.caption)
                if let listen = runtime.listen {
                    Text("\(listen) (gRPC)").font(.caption).foregroundStyle(.secondary)
                }
                if let zcode = runtime.zcodeDisabled {
                    Text(zcode).font(.caption2).foregroundStyle(.orange)
                }
                if let write = runtime.zcodeWriteDisabled {
                    Text("写路径：\(write)").font(.caption2).foregroundStyle(.orange)
                }
                Text("bridge \(runtime.bridgeVersion)").font(.caption2).foregroundStyle(.tertiary)
            } else if let error = runtime.startupError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 4)

        Divider()

        Button(runtime.running ? "停止 bridge" : "启动 bridge") {
            Task {
                if runtime.running { await runtime.stop() } else { await runtime.start() }
            }
        }
        Button("显示配对二维码") {
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "pair-qr")
        }
        .disabled(runtime.listen == nil)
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
