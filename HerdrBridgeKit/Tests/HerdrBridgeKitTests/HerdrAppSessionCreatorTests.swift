import Darwin
import Foundation
import HerdrBridgeKit
import Testing

/// HerdrAppSessionCreator 自己的单测（new-space-and-session 01）：下游换成测试用的小脚本
/// 可执行文件（把模式与记账路径写死在生成的包装脚本里，不碰环境变量），断言它收到的
/// 命令名与 JSON 对象逐字段、超时被判失败且进程被杀、可执行文件不存在、套接字探测两态。
/// 测试里不调用真的 herdr-app。
@Suite
struct HerdrAppSessionCreatorTests {

  static let fakeAppPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures/fake_herdr_app.py")
    .path

  /// 套接字探测「连不上」态用的路径（文件不存在 = 窗口进程不在）。
  /// 文件名要短：Unix 域套接字路径上限 104 字节。
  let silentSocket = FileManager.default.temporaryDirectory
    .appendingPathComponent("nsh-\(UUID().uuidString.prefix(8)).sock").path

  /// 套接字探测「连得上」态用的路径（测试自己监听）。
  func listeningPath() -> String {
    FileManager.default.temporaryDirectory
      .appendingPathComponent("hl-\(UUID().uuidString.prefix(8)).sock").path
  }

  // MARK: - 夹具

  /// 一次性 wrapper 可执行文件：记账路径与模式写死在里面（creator 只收一个可执行文件路径）。
  func makeExecutable(mode: String, argvLog: URL) throws -> URL {
    let wrapper = FileManager.default.temporaryDirectory
      .appendingPathComponent("fake-herdr-app-\(UUID().uuidString).sh")
    let script = """
      #!/bin/sh
      export FAKE_HERDR_ARGV_LOG='\(argvLog.path)'
      exec /usr/bin/python3 '\(Self.fakeAppPath)' \(mode) "$@"
      """
    try script.write(to: wrapper, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapper.path)
    return wrapper
  }

  func makeCreator(executable: URL, socketPath: String, timeout: Duration = .seconds(10)) -> HerdrAppSessionCreator {
    HerdrAppSessionCreator(executable: executable.path, socketPath: socketPath, timeout: timeout)
  }

  /// 记账文件最后一行 →（fake 收到的参数, python 进程 pid）。
  func recordedArgv(_ log: URL) throws -> ([String], pid_t) {
    let lines = try String(contentsOf: log, encoding: .utf8).split(separator: "\n")
    guard let last = lines.last else { return ([], 0) }
    let array = (try JSONSerialization.jsonObject(with: Data(last.utf8))) as? [Any] ?? []
    let pid = array.last as? Int ?? 0
    return (array.dropLast().map { "\($0)" }, pid_t(pid))
  }

  /// 记下的 JSON 对象参数 → 字典（逐字段断言用）。
  func payload(_ argv: [String]) throws -> [String: Any] {
    let text = argv.count > 2 ? argv[2] : "{}"
    return (try JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
  }

  /// 起一个 AF_UNIX 监听（探测「连得上」态）。返回关闭用的清理闭包。
  func listeningSocket(at path: String) throws -> () -> Void {
    unlink(path)
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    precondition(fd >= 0, "socket(AF_UNIX) 起不来")
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    precondition(bytes.count < MemoryLayout.size(ofValue: addr.sun_path), "套接字路径过长")
    withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: bytes) }
    let bound = withUnsafePointer(to: &addr) { ptr in
      ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
        bind(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    precondition(bound == 0, "bind \(path) 失败：errno \(errno)")
    precondition(listen(fd, 8) == 0, "listen \(path) 失败：errno \(errno)")
    return {
      close(fd)
      unlink(path)
    }
  }

  func failureOf(
    _ what: String, _ body: () async throws -> CreatedSession
  ) async -> SessionCreatorError? {
    do {
      _ = try await body()
      Issue.record("\(what) 应失败")
      return nil
    } catch let error as SessionCreatorError {
      return error
    } catch {
      Issue.record("\(what) 应抛 SessionCreatorError，实际：\(error)")
      return nil
    }
  }

  // MARK: - 请求 → 命令

  @Test func tabNewCarriesSpaceArgvTaskFocusAndReadsTheReply() async throws {
    let log = FileManager.default.temporaryDirectory
      .appendingPathComponent("herdr-argv-\(UUID().uuidString).log")
    let exe = try makeExecutable(mode: "success", argvLog: log)
    defer { try? FileManager.default.removeItem(at: exe) }
    let creator = makeCreator(executable: exe, socketPath: silentSocket)
    let created = try await creator.create(.inSpace(id: "sp9", firstMessage: "跑一下"))
    #expect(created.terminal == "t9new")
    #expect(created.space == "sp-new1")
    #expect(created.tab == "tb-new1")
    let (argv, _) = try recordedArgv(log)
    #expect(Array(argv.prefix(2)) == ["do", "tab.new"], "现有空间走 tab.new：\(argv)")
    #expect(argv.count == 3, "整个对象序列化成一个参数：\(argv)")
    let fields = try payload(argv)
    #expect(fields["space"] as? String == "sp9")
    #expect(fields["task"] as? String == "跑一下")
    #expect(fields["focus"] as? Bool == false)
    #expect(fields["argv"] as? [String] == ["claude"])
  }

  @Test func spaceNewWithoutOptionalsOmitsNameAndTask() async throws {
    let log = FileManager.default.temporaryDirectory
      .appendingPathComponent("herdr-argv-\(UUID().uuidString).log")
    let exe = try makeExecutable(mode: "success", argvLog: log)
    defer { try? FileManager.default.removeItem(at: exe) }
    let creator = makeCreator(executable: exe, socketPath: silentSocket)
    _ = try await creator.create(.newSpace(folder: "/tmp/proj", name: "", firstMessage: nil))
    let (argv, _) = try recordedArgv(log)
    #expect(Array(argv.prefix(2)) == ["do", "space.new"], "新空间走 space.new：\(argv)")
    let fields = try payload(argv)
    #expect(fields["folder"] as? String == "/tmp/proj")
    #expect(fields["focus"] as? Bool == false)
    #expect(fields["argv"] as? [String] == ["claude"])
    #expect(fields["name"] == nil, "名字空就不带这个键：\(fields)")
    #expect(fields["task"] == nil, "第一句空就不带这个键：\(fields)")
  }

  @Test func spaceNewCarriesNameAndTaskWhenGiven() async throws {
    let log = FileManager.default.temporaryDirectory
      .appendingPathComponent("herdr-argv-\(UUID().uuidString).log")
    let exe = try makeExecutable(mode: "success", argvLog: log)
    defer { try? FileManager.default.removeItem(at: exe) }
    let creator = makeCreator(executable: exe, socketPath: silentSocket)
    _ = try await creator.create(.newSpace(folder: "/tmp/proj", name: "新项目", firstMessage: "先看看"))
    let fields = try payload(try recordedArgv(log).0)
    #expect(fields["name"] as? String == "新项目")
    #expect(fields["task"] as? String == "先看看")
    #expect(fields["folder"] as? String == "/tmp/proj")
  }

  // MARK: - 失败定因

  @Test func missingExecutableIsNotInstalled() async throws {
    let creator = makeCreator(
      executable: URL(fileURLWithPath: "/nonexistent/herdr-app-for-test"),
      socketPath: silentSocket)
    guard case .notInstalled? = await failureOf("可执行文件不存在", { try await creator.create(.inSpace(id: "sp9", firstMessage: nil)) })
    else {
      Issue.record("应判 .notInstalled")
      return
    }
  }

  /// 它自己报了错（非零退出 + {"error"}），套接字有人听 = Herdr 在：判 .failed，原因带 error 文本。
  @Test func errorReplyWithSocketListeningIsFailedWithTheErrorText() async throws {
    let log = FileManager.default.temporaryDirectory
      .appendingPathComponent("herdr-argv-\(UUID().uuidString).log")
    let exe = try makeExecutable(mode: "error", argvLog: log)
    defer { try? FileManager.default.removeItem(at: exe) }
    let socket = listeningPath()
    let cleanup = try listeningSocket(at: socket)
    defer { cleanup() }
    let creator = makeCreator(executable: exe, socketPath: socket)
    guard case .failed(let detail)? = await failureOf("命令报错", { try await creator.create(.inSpace(id: "sp9", firstMessage: nil)) })
    else {
      Issue.record("应判 .failed")
      return
    }
    #expect(detail.contains("no such folder"), "原因带上命令给的 error 文本：\(detail)")
  }

  /// 非零退出且套接字没人听：判 .herdrNotRunning（不靠输出文本猜）。
  @Test func nonzeroExitWithSilentSocketIsHerdrNotRunning() async throws {
    let log = FileManager.default.temporaryDirectory
      .appendingPathComponent("herdr-argv-\(UUID().uuidString).log")
    let exe = try makeExecutable(mode: "exit1", argvLog: log)
    defer { try? FileManager.default.removeItem(at: exe) }
    let creator = makeCreator(executable: exe, socketPath: silentSocket)
    guard case .herdrNotRunning? = await failureOf("窗口进程不在", { try await creator.create(.inSpace(id: "sp9", firstMessage: nil)) })
    else {
      Issue.record("应判 .herdrNotRunning")
      return
    }
  }

  /// 退出 0 但回复缺字段也算失败，定因同样走套接字探测两态。
  @Test func replyMissingFieldsIsAFailureInBothSocketStates() async throws {
    let log = FileManager.default.temporaryDirectory
      .appendingPathComponent("herdr-argv-\(UUID().uuidString).log")
    let exe = try makeExecutable(mode: "missing_fields", argvLog: log)
    defer { try? FileManager.default.removeItem(at: exe) }
    // 套接字没人听：窗口进程不在
    let silent = makeCreator(executable: exe, socketPath: silentSocket)
    guard case .herdrNotRunning? = await failureOf("缺字段+没人听", { try await silent.create(.inSpace(id: "sp9", firstMessage: nil)) })
    else {
      Issue.record("应判 .herdrNotRunning")
      return
    }
    // 套接字有人听：Herdr 在，回复不合法算 .failed
    let socket = listeningPath()
    let cleanup = try listeningSocket(at: socket)
    defer { cleanup() }
    let listening = makeCreator(executable: exe, socketPath: socket)
    guard case .failed? = await failureOf("缺字段+有人听", { try await listening.create(.inSpace(id: "sp9", firstMessage: nil)) })
    else {
      Issue.record("应判 .failed")
      return
    }
  }

  /// stderr 有话而命令没给 error（exit1 模式）且 Herdr 在：原因带 stderr 最后一行。
  @Test func failureDetailFallsBackToTheLastStderrLine() async throws {
    let log = FileManager.default.temporaryDirectory
      .appendingPathComponent("herdr-argv-\(UUID().uuidString).log")
    let exe = try makeExecutable(mode: "exit1", argvLog: log)
    defer { try? FileManager.default.removeItem(at: exe) }
    let socket = listeningPath()
    let cleanup = try listeningSocket(at: socket)
    defer { cleanup() }
    let creator = makeCreator(executable: exe, socketPath: socket)
    guard case .failed(let detail)? = await failureOf("stderr 兜底", { try await creator.create(.inSpace(id: "sp9", firstMessage: nil)) })
    else {
      Issue.record("应判 .failed")
      return
    }
    #expect(detail.contains("simulated boom"), "原因带 stderr 最后一行：\(detail)")
  }

  // MARK: - 超时

  /// 假程序要来得及先记下自己的 pid：刚写出来的脚本头一次执行，系统会先扫一遍，机器忙时就要 0.4 秒。
  static let hangTimeout: Duration = .milliseconds(1500)

  @Test func hangIsTimedOutAndTheProcessIsKilled() async throws {
    let log = FileManager.default.temporaryDirectory
      .appendingPathComponent("herdr-argv-\(UUID().uuidString).log")
    let exe = try makeExecutable(mode: "hang", argvLog: log)
    defer { try? FileManager.default.removeItem(at: exe) }
    let creator = makeCreator(executable: exe, socketPath: silentSocket, timeout: Self.hangTimeout)
    guard case .timedOut? = await failureOf("挂起", { try await creator.create(.inSpace(id: "sp9", firstMessage: nil)) })
    else {
      Issue.record("应判 .timedOut")
      return
    }
    // 子进程已被杀掉，不留孤儿（runSync 在返回前 waitUntilExit，已 reap）
    let pid = try recordedArgv(log).1
    #expect(pid > 0, "记账里应带 pid")
    #expect(await awaitUntil { kill(pid, 0) != 0 }, "pid \(pid) 应已退出")
  }

  /// 子进程不理温和终止信号（吞了 SIGTERM）：到点照样判超时，稍后被强杀，不留孤儿。
  @Test func hangThatIgnoresTermIsStillTimedOutAndKilled() async throws {
    let log = FileManager.default.temporaryDirectory
      .appendingPathComponent("herdr-argv-\(UUID().uuidString).log")
    let exe = try makeExecutable(mode: "hang_ignore_term", argvLog: log)
    defer { try? FileManager.default.removeItem(at: exe) }
    let creator = makeCreator(executable: exe, socketPath: silentSocket, timeout: Self.hangTimeout)
    // create() 自己若挂住不返回，6 秒后判失败——不让一条用例卡住整个测试运行
    let verdict = await withTaskGroup(of: String.self) { group in
      group.addTask {
        do {
          _ = try await creator.create(.inSpace(id: "sp9", firstMessage: nil))
          return "没报错"
        } catch let error as SessionCreatorError {
          return "\(error)"
        } catch {
          return "别的错误：\(error)"
        }
      }
      group.addTask {
        try? await Task.sleep(for: .seconds(6))
        return "挂住没返回"
      }
      let first = await group.next() ?? "?"
      group.cancelAll()
      return first
    }
    #expect(verdict.contains("超时"), "吞 SIGTERM 的子进程也应判超时，实际：\(verdict)")
    let pid = try recordedArgv(log).1
    #expect(pid > 0, "记账里应带 pid")
    let gone = await awaitUntil { kill(pid, 0) != 0 }
    #expect(gone, "pid \(pid) 应已被强杀")
  }
}
