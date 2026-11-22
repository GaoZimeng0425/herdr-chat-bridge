import Darwin
import Foundation
import GRPCCore

// command-palette 01：ZCode 清单源 = spawn `zcode skills list --json`（spike 08
// 实测的官方清单接口，JSON 形状 {cwd, diagnostics, skills:[{name, description,
// scope: "project"|"user"|"system", source, path, …}]}）。复用 04 写路径的基建：
// 四 env 配方（ZcodeTurnEnvFactory，可与 writer 共享同一实例——转译缓存共享）、
// readabilityHandler 排干（FileHandle.bytes 会被 actor 睡眠饿死，02 票结论）、
// stdout/stderr 排干 + 收尸三条件齐才 finalize。deadline 快败：超时 SIGKILL——
// 失败如实抛错给上层显示重试，绝不吞成空清单（工单验收）。

public actor ZcodeSkillLister {

  public struct Config: Sendable {
    /// CLI 命令前缀（[node, zcode.cjs]；测试换成假 CLI 解释器脚本）。
    public var command: [String]
    public var envFactory: ZcodeTurnEnvFactory?
    /// 整个清单 run 的上限（spawn 到收尸）；超时 SIGKILL + DEADLINE_EXCEEDED。
    public var timeout: Duration
    /// 叠加 env（测试编排假 CLI 用）。
    public var extraEnv: [String: String]
    public var log: @Sendable (String) -> Void

    public init(
      command: [String],
      envFactory: ZcodeTurnEnvFactory? = nil,
      timeout: Duration = .seconds(10),
      extraEnv: [String: String] = [:],
      log: @escaping @Sendable (String) -> Void = { _ in }
    ) {
      precondition(!command.isEmpty, "command 不能为空（[node, zcode.cjs]）")
      self.command = command
      self.envFactory = envFactory
      self.timeout = timeout
      self.extraEnv = extraEnv
      self.log = log
    }
  }

  /// 一次清单 run 的簿记（writer Turn 的同款三条件收尾）。
  private struct Run {
    let process: Process
    let prepared: ZcodeTurnEnvFactory.Prepared
    let cont: CheckedContinuation<[CatalogCommand], any Error>
    var stdout = Data()
    var stderrTail: [String] = []
    var drained = false
    var stderrDrained = false
    var reaped = false
    var timedOut = false
    var exitCode: Int32 = 0
    var timeoutTask: Task<Void, Never>?
  }

  private let config: Config
  private var runs: [UUID: Run] = [:]

  public init(config: Config) {
    self.config = config
  }

  /// 拉一次清单：spawn → 排干 → 收尸 → 解析；任何一步失败抛错（不吞空清单）。
  public func list(workspace: String) async throws -> [CatalogCommand] {
    guard let envFactory = config.envFactory else {
      throw RPCError(code: .unavailable, message: "zcode 清单源未配置（凭据工厂缺位）")
    }
    let prepared: ZcodeTurnEnvFactory.Prepared
    do {
      prepared = try await envFactory.prepare()
    } catch {
      throw RPCError(code: .unavailable, message: "zcode 清单环境装配失败: \(error)")
    }

    // workspace 不存在 = 错数据而非可降级（skill 发现按 cwd：静默落 bridge 进程
    // cwd 会拉到不相干的 project 清单）。与「缺 workspace」同口径报 INVALID_ARGUMENT。
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: workspace, isDirectory: &isDir),
      isDir.boolValue
    else {
      throw RPCError(code: .invalidArgument, message: "zcode 清单的 workspace 不存在: \(workspace)")
    }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: config.command[0])
    process.arguments = Array(config.command.dropFirst()) + ["skills", "list", "--json"]
    process.currentDirectoryURL = URL(fileURLWithPath: workspace, isDirectory: true)
    process.environment = ProcessInfo.processInfo.environment
      .merging(prepared.env) { _, new in new }
      .merging(config.extraEnv) { _, new in new }
    let stdoutPipe = Pipe()
    let stderrPipe = Pipe()
    process.standardOutput = stdoutPipe
    process.standardError = stderrPipe

    let id = UUID()
    // continuation 注册、spawn、子任务起拍都在 actor 隔离内同步完成——
    // 完成回调（Task 跳回 actor）不可能插进 body 之前把 continuation resume 掉
    return try await withCheckedThrowingContinuation { cont in
      runs[id] = Run(process: process, prepared: prepared, cont: cont)
      process.terminationHandler = { [weak self] proc in
        let code = proc.terminationReason == .exit ? proc.terminationStatus : -1
        Task { await self?.runReaped(id, code: code) }
      }
      do {
        try process.run()
      } catch {
        finalize(id, error: RPCError(
          code: .unavailable, message: "zcode CLI 拉起失败: \(config.command.first ?? "") \(error)"
        ))
        return
      }
      if var run = runs[id] {
        run.timeoutTask = Task { [weak self] in
          try? await Task.sleep(for: self?.config.timeout ?? .seconds(10))
          await self?.runTimedOut(id)
        }
        runs[id] = run
      }
      Task { await self.drainStdout(id, source: chunks(of: stdoutPipe.fileHandleForReading)) }
      Task { await self.drainStderr(id, source: chunks(of: stderrPipe.fileHandleForReading)) }
    }
  }

  // MARK: - 内部：排干与收尸（writer 同款形状）

  /// chunk 源（readabilityHandler 版：FileHandle.bytes 会被 actor 睡眠任务饿死，
  /// 02 票 HcConnection 的排障结论，照搬）。
  private nonisolated func chunks(of handle: FileHandle) -> AsyncStream<Data> {
    AsyncStream { continuation in
      handle.readabilityHandler = { handle in
        let chunk = handle.availableData
        if chunk.isEmpty {
          handle.readabilityHandler = nil
          continuation.finish()
        } else {
          continuation.yield(chunk)
        }
      }
    }
  }

  private func drainStdout(_ id: UUID, source: AsyncStream<Data>) async {
    for await chunk in source {
      guard var run = runs[id] else { return }
      run.stdout.append(chunk)
      runs[id] = run
    }
    if var run = runs[id] {
      run.drained = true
      runs[id] = run
      tryFinalize(id)
    }
  }

  private func drainStderr(_ id: UUID, source: AsyncStream<Data>) async {
    for await chunk in source {
      guard var run = runs[id] else { return }
      if let text = String(data: chunk, encoding: .utf8) {
        run.stderrTail.append(text)
        if run.stderrTail.count > 20 { run.stderrTail.removeFirst(run.stderrTail.count - 20) }
      }
      runs[id] = run
    }
    if var run = runs[id] {
      run.stderrDrained = true
      runs[id] = run
      tryFinalize(id)
    }
  }

  private func runReaped(_ id: UUID, code: Int32) {
    guard var run = runs[id] else { return }
    run.reaped = true
    run.exitCode = code
    runs[id] = run
    tryFinalize(id)
  }

  /// stdout/stderr 排干 + 进程收尸都齐 → 收尾（只跑一次）：exit 0 解析 stdout，
  /// 其余按失败定性（超时 = DEADLINE_EXCEEDED，我方 SIGKILL 的信号死 ≠ 非零退出）。
  private func tryFinalize(_ id: UUID) {
    guard var run = runs[id], run.drained, run.stderrDrained, run.reaped else { return }
    runs[id] = nil
    run.timeoutTask?.cancel()
    run.prepared.cleanup()
    if run.timedOut {
      run.cont.resume(throwing: RPCError(
        code: .deadlineExceeded,
        message: "zcode skills list 超时（\(config.timeout) 无结果，已终止）"
      ))
    } else if run.exitCode != 0 {
      run.cont.resume(throwing: RPCError(
        code: .unavailable,
        message: "zcode skills list 失败 (exit \(run.exitCode)): \(run.stderrTail.first ?? "")"
      ))
    } else {
      do {
        run.cont.resume(returning: try Self.parse(stdout: run.stdout))
      } catch {
        run.cont.resume(throwing: RPCError(
          code: .unavailable, message: "zcode skills list 解析失败: \(error)"
        ))
      }
    }
  }

  /// spawn 失败等不需要等收尸的直接善后（进程没起，无需 kill）。
  private func finalize(_ id: UUID, error: RPCError) {
    guard var run = runs[id] else { return }
    runs[id] = nil
    run.timeoutTask?.cancel()
    run.prepared.cleanup()
    run.cont.resume(throwing: error)
  }

  private func runTimedOut(_ id: UUID) {
    guard var run = runs[id], !run.reaped else { return }
    run.timedOut = true
    runs[id] = run
    let pid = run.process.processIdentifier
    if pid != 0 { kill(pid, SIGKILL) }
    config.log("zcode 清单超时: SIGKILL (pid \(pid))")
  }

  // MARK: - 解析

  struct ParseError: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
  }

  /// 清单 JSON → 条目。缺 name 的条目跳过（易碎纪律：CLI 加新字段不炸）；
  /// 同名去重 project > user > system（深路径优先，与 Claude 扫描器同口径）+ name 排序。
  public static func parse(stdout: Data) throws -> [CatalogCommand] {
    guard let json = HcJSON.parse(stdout), let skills = json["skills"]?.array else {
      throw ParseError(message: "顶层形状不认识（要 skills 数组）")
    }
    let rank = ["project": 0, "user": 1, "system": 2]
    var best: [String: (command: CatalogCommand, rank: Int)] = [:]
    for skill in skills {
      guard let name = skill["name"]?.string, !name.isEmpty else { continue }
      let command = CatalogCommand(
        name: name,
        description: skill["description"]?.string ?? "",
        scope: skill["scope"]?.string
      )
      let r = rank[command.scope ?? ""] ?? 3
      if let existing = best[name] {
        if r < existing.rank { best[name] = (command, r) }
      } else {
        best[name] = (command, r)
      }
    }
    return best.values.map(\.command).sorted { $0.name < $1.name }
  }
}
