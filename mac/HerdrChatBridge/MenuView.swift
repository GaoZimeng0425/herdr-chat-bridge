#if os(macOS)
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
                Text("bridge \(runtime.bridgeVersion)").font(.caption2).foregroundStyle(.tertiary)
            } else if let error = runtime.startupError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 4)
        .onAppear {
            runtime.refreshHookInstalled()
            runtime.refreshModsStatus()
        }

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
        if runtime.hookInstalled {
            Button("卸载手机审批 hook") { runtime.uninstallHook() }
        } else {
            Button("安装手机审批 hook") { runtime.installHook() }
        }
        if let hookError = runtime.hookError {
            Text(hookError).font(.caption).foregroundStyle(.red)
        }
        // Mods（mods-live-channel 04）：装没装与版本、卸载 / 装回、失败原因。卸载之后不再自动装（装回走这里）
        Text(runtime.modsLabel).font(.caption)
        Group {
            if runtime.modsStatus.installed {
                Button("卸载 Mods") { Task { await runtime.uninstallMods() } }
            } else {
                Button("安装 Mods") { Task { await runtime.installMods() } }
            }
        }
        .disabled(runtime.modsBusy)
        if let modsError = runtime.modsError {
            Text(modsError).font(.caption).foregroundStyle(.red)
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
#endif
