#if os(macOS)
import HerdrBridgeKit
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
                if let plan = runtime.listenPlan, let listen = runtime.listen {
                    let network = plan.bindings[0].network.map { " · \($0.title)" } ?? ""
                    Text("\(listen) (gRPC\(network))").font(.caption).foregroundStyle(.secondary)
                    // 其余几种网也一并监听着（multi-network）：配对码按优先级带着全部地址，手机连不上前面的再试这些
                    ForEach(plan.bindings.dropFirst(), id: \.host) { binding in
                        if let port = runtime.listenPort {
                            Text("\(binding.kind.title)也听着：\(binding.host):\(port)")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                } else {
                    // 本机的地址去了还没回来（tailscale-feilian）：旧地址连不上，等它回来或换到新地址
                    Text("本机没有可监听的地址 · 连上飞连或局域网后自动恢复")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("bridge \(runtime.bridgeVersion)").font(.caption2).foregroundStyle(.tertiary)
            } else if let error = runtime.startupError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 4)
        .onAppear {
            runtime.refreshHookInstalled()
            runtime.refreshProbeStatuses()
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
        // 探头（Mods 自 mods-live-channel 04，omp 探头自 agent-adapters 05）：装没装与版本、卸载 / 装回、失败原因。
        // 卸载之后不再自动装（装回走这里）
        ForEach(runtime.probes) { probe in
            Text(probe.busy ? "\(probe.kind.title) 处理中…" : probe.label).font(.caption)
            Group {
                if probe.installed {
                    Button("卸载 \(probe.kind.title)") { Task { await runtime.uninstallProbe(probe.kind) } }
                } else {
                    Button("安装 \(probe.kind.title)") { Task { await runtime.installProbe(probe.kind) } }
                }
            }
            .disabled(probe.busy)
            if let error = probe.error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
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
