import Foundation

/// 管理内嵌的 bridge 二进制（bun compile 产物）：
/// 启动（--status-json）、stdout 状态行解析、stderr 落日志、崩溃退避重启、优雅停止。
final class BridgeProcess {
    private var process: Process?
    private var restartTimer: Timer?
    private var crashCount = 0
    private var wantRunning = false
    private let state: AppState
    private let logHandle: FileHandle?

    init(state: AppState) {
        self.state = state
        let logURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/herdr-chat-bridge.log")
        try? FileManager.default.createDirectory(
            at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
        }
        logHandle = FileHandle(forWritingAtPath: logURL.path)
    }

    var isRunning: Bool { process?.isRunning == true }

    func start() {
        wantRunning = true
        crashCount = 0
        spawn()
    }

    func stop() {
        wantRunning = false
        restartTimer?.invalidate()
        restartTimer = nil
        guard let p = process, p.isRunning else { return }
        p.interrupt() // SIGINT：bridge 优雅退出（实测 <100ms）
        let deadline = Date().addingTimeInterval(3)
        while p.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if p.isRunning { p.terminate() }
    }

    private func spawn() {
        guard let bin = Bundle.main.url(forResource: "bridge-bin", withExtension: nil)?.path else {
            NSLog("[HerdrChatBridge] 找不到内嵌 bridge-bin（先跑 mac/build.sh）")
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["--status-json"]
        // GUI app 的 PATH 很短：手动补上 hc（~/.local/bin）与 tailscale（/usr/local/bin）
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extra = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin"
        env["PATH"] = "\(extra):\(env["PATH"] ?? "/usr/bin:/bin")"
        p.environment = env

        let out = Pipe()
        p.standardOutput = out
        p.standardError = errPipe()
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let self else {
                if data.isEmpty { handle.readabilityHandler = nil }
                return
            }
            guard let text = String(data: data, encoding: .utf8) else { return }
            for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
                if let status = StatusLine.parse(String(line)) {
                    DispatchQueue.main.async { self.state.status = status }
                }
            }
        }
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.handleExit() }
        }
        do {
            try p.run()
            DispatchQueue.main.async {
                self.state.alive = true
                self.state.status = nil
            }
        } catch {
            NSLog("[HerdrChatBridge] 启动失败: \(error)")
            scheduleRestart()
        }
        process = p
    }

    private func handleExit() {
        state.alive = false
        process = nil
        guard wantRunning else { return }
        scheduleRestart()
    }

    private func scheduleRestart() {
        let delay = Double(Backoff.next(attempt: crashCount)) / 1000
        crashCount += 1
        NSLog("[HerdrChatBridge] bridge 退出，%.1fs 后重启（第 %d 次）", delay, crashCount)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.restartTimer?.invalidate()
            self.restartTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                self?.spawn()
            }
        }
    }

    /// stderr 追加写到 ~/Library/Logs/herdr-chat-bridge.log（技术方案 §7）。
    private func errPipe() -> Pipe {
        let pipe = Pipe()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            guard let self else { return }
            let stamp = ISO8601DateFormatter().string(from: Date())
            let text = String(data: data, encoding: .utf8) ?? ""
            self.logHandle?.seekToEndOfFile()
            self.logHandle?.write(Data("[\(stamp)] ".utf8))
            self.logHandle?.write(Data(text.utf8))
        }
        return pipe
    }
}
