import Foundation
import HerdrBridgeKit
import HerdrBridgeKitProto

/// 任务工具夹具（Tests/Fixtures/session-tasks.jsonl：真实形状、虚构内容）与它在网线上的期望形态。
/// NormalizeTests（归一化层）与 ParityFieldsLoopbackTests（回环契约层）共用：夹具改了只改一处。
enum TasksFixture {
  /// 夹具行（旧 → 新）。夹具在仓内随 commit 走：缺失 = 构建破损，大声死优于静默空数组。
  static let lines: [String] = {
    let path = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Tests/Fixtures/session-tasks.jsonl")
    guard let text = try? String(contentsOf: path, encoding: .utf8) else {
      fatalError("fixture 缺失: \(path.path)")
    }
    return text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
  }()

  /// 夹具里 6 个工具调用各自的任务变更（按出现顺序；nil = 不带）。
  /// #1 后直接 #4：编号不连续，只能从结果文本读；#9 从没创建过就被更新。
  static let expectedTasks: [Bridge_V1_ToolCall.OneOf_Task?] = [
    .taskCreated(.with { $0.id = 1; $0.title = "加深色变量"; $0.description_p = "在 theme 里补一套深色 token" }),
    .taskCreated(.with { $0.id = 4; $0.title = "换掉硬编码颜色"; $0.description_p = "把页面里的 #fff 换成 token" }),
    .taskStatus(.with { $0.id = 1; $0.status = "in_progress" }),
    .taskStatus(.with { $0.id = 9; $0.status = "completed" }),
    nil,  // 结果认不出的创建（工具报错）：不带字段
    nil,  // 普通工具，结果文本长得像任务结果也不算
  ]
}

/// 投影层夹具（Tests/Fixtures/session-projection.jsonl）：Claude Code 2.1.333 的真实行形状、虚构内容——
/// REPL 外壳与合成行、hook / 环境 / 任务通知附件、回复中途插进来的排队附件（steer）、同一 message.id 被工具结果隔开、
/// 重复写的一行、source_uuid 对上已有用户行的排队附件、打断标记。缺失 = 构建破损，大声死。
enum ProjectionFixture {
  static let lines: [String] = load("session-projection")

  /// 实时一侧的门都走一遍的夹具（message-model 03）：Code Mode 的 script 结果、撤回的插话、转成下一轮的插话、命令行。
  static let liveDoors: [String] = load("session-live-doors")

  /// 改写过的会话（message-model 06）：同一个父节点下两次提问，旧的那支（带回复与工具）被放弃；另有一句发出后马上改写的。
  static let rewind: [String] = load("session-rewind")

  /// 并行工具结果、打断（正文中途 / 工具调用中途）、API 出错（06）。
  static let notices: [String] = load("session-notices")

  /// 手动压缩（边界带 preservedSegment、摘要行、命令两行与 Compacted 回显）与自动压缩（这一轮的用户行在边界之前）（06）。
  static let compaction: [String] = load("session-compaction")

  /// 图片（message-model 08）：Code Mode 下工具看的图在 Poll 的工具结果里面一层（Read 的合成结果是空串）、你粘贴的图在用户行
  /// 顶层块（另有一条 isMeta 的 [Image: source] 行）、普通 Read 的工具结果里直接是图片块。图片数据是极小的真图。
  static let images: [String] = load("session-images")

  /// 工具调用详情（tool-detail）：Code Mode 的外壳与合成行、成功的合成结果（content 为空、真结果在 toolUseResult：
  /// Bash 的输出 / 错误输出 / 另存文件、Read 的文本与图片、Edit / Write 的改动、MCP 的对象、字符串、文字块数组）、
  /// 失败的合成结果（content 是错误全文）、非 Code Mode 的调用（content 非空）、还没有结果的调用。
  static let tools: [String] = load("session-tools")

  static func load(_ name: String) -> [String] {
    let path = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Tests/Fixtures/\(name).jsonl")
    guard let text = try? String(contentsOf: path, encoding: .utf8) else {
      fatalError("fixture 缺失: \(path.path)")
    }
    return text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
  }
}

/// omp 会话夹具（Tests/Fixtures/omp/，agent-adapters 06、07）：本机真实 omp 会话的脱敏录制（omp 19.4.1），每份怎么来的见
/// `scripts/record-omp-fixtures.py`——四份是真实会话（整份、连续的一段或两段拼成），两份由真实记录行拼装（回退与打断、`/clear`）。
/// 实时回放那一对（07）不是真实会话，是无头的 omp 接一个假模型跑出来的（正文、思考、bash、被打断的一轮、子代理、压缩之后
/// 再说一句）：`live-session` 是它的会话文件，`live-reports` 是同一次运行里仓里这份探头发出的全部上报（按先后，一行一条），
/// 两样由 `.scratch/agent-adapters/bench/record.py` 同时录下（omp 19.4.5）；omp 升级后重录一遍、跑 `OmpLiveReplayTests`
/// 就是样本回归。缺失 = 构建破损，大声死。
enum OmpFixture {
  /// /implement 调用、两次 API 401 出错、一句用户输入；树上有分支点（旁支的用量记录带 activeLeafId）。
  static let firstSteps = load("omp-session-first-steps")
  /// 子代理的评审会话：任务书是 agent 署名的 user 记录，read / grep / bash 的调用与结果，最后的正文。
  static let review = load("omp-session-review")
  /// /implement、ask、bash / read / eval 的调用与结果，中途一次压缩，压缩后接着干活。
  static let compacted = load("omp-session-compacted")
  /// 文件改动：真实会话里连续的一段——六个 edit 调用（一个失败）与结果，接着三个 edit、一个 write、一个 bash 的调用与结果。
  static let fileChanges = load("omp-session-file-changes")
  /// 回退：同一句用户输入下两支，旧的那支被放弃；被打断的一轮带着已说出的正文；末尾是旁支的用量记录（靠 activeLeafId 找叶子）。
  static let branched = load("omp-session-branched")
  /// `/clear`：重置边界之前有 /implement 与工具调用。
  static let cleared = load("omp-session-cleared")

  static func load(_ name: String) -> [String] {
    let path = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Tests/Fixtures/omp/\(name).jsonl")
    guard let text = try? String(contentsOf: path, encoding: .utf8) else {
      fatalError("fixture 缺失: \(path.path)")
    }
    return text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
  }

  /// 夹具行 → omp 的记录（标题槽与会话头也各是一条记录，词典自己丢）。
  static func records(_ lines: [String]) -> [[String: HcJSON]] {
    lines.compactMap { HcJSON.parse(Data($0.utf8))?.object }
  }

  /// 夹具里编号以 `prefix` 开头的那一条。
  static func entry(_ prefix: String, in lines: [String]) -> [String: HcJSON] {
    let hits = records(lines).filter { $0["id"]?.string?.hasPrefix(prefix) == true }
    precondition(hits.count == 1, "夹具里编号以 \(prefix) 开头的记录应当恰好一条，实际 \(hits.count) 条")
    return hits[0]
  }
}

/// opencode 会话夹具（Tests/Fixtures/opencode/，agent-adapters 11）：本机真实的 opencode 会话经它自己的本机服务取出的消息
/// （opencode 2.4.5）的脱敏录制，每份怎么来的见 `scripts/record-opencode-fixtures.py`——三份是真实会话整份，两份是真实会话里
/// 连续的一段。一行一条消息，就是接口按先后给出的那一串；opencode 升级后重录一遍、跑 `Opencode*` 测试就是样本回归。
/// 缺失 = 构建破损，大声死。
enum OpencodeFixture {
  /// 从手机发出第一句的那一轮：一句用户输入、三步调用、最后的正文、idle 标记。
  static let firstTurn = load("opencode-session-first-turn")
  /// 一句用户输入带出三十多步（read / shell / grep / subagent），其中一次 read 出错；两条子代理完成的通知。
  static let toolRun = load("opencode-session-tool-run")
  /// 四轮对话、中途三次压缩（249 条，一页 100 条时要翻三页）。
  static let compacted = load("opencode-session-compacted")
  /// 被打断的一步、outcome 是 interrupted 的 idle 标记，接着下一轮说到收尾。
  static let interrupted = load("opencode-session-interrupted")
  /// 几步 edit / shell，最后一步额度用尽出错、idle 标记带着同一条出错原文。
  static let failed = load("opencode-session-failed")

  static func load(_ name: String) -> [String] {
    let path = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Tests/Fixtures/opencode/\(name).jsonl")
    guard let text = try? String(contentsOf: path, encoding: .utf8) else {
      fatalError("fixture 缺失: \(path.path)")
    }
    return text.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
  }

  /// 夹具行 → opencode 的消息。
  static func messages(_ lines: [String]) -> [[String: HcJSON]] {
    lines.compactMap { HcJSON.parse(Data($0.utf8))?.object }
  }
}

/// 等条件成立再断言（zcode 09 票，ChatHub/HcClient 共用）：满载并行下事件/轮询
/// 任务的调度可滞后数百毫秒（协作线程池饿死，同族先例=HcConnection 的
/// FileHandle.bytes 饿死注记），固定睡 300ms 的断言是间歇红根因——事件会到、
/// 只是晚到。5s 上限防真回归挂死。
func awaitUntil(
  timeout: Duration = .seconds(5),
  _ cond: @Sendable () async -> Bool
) async -> Bool {
  let deadline = ContinuousClock.now + timeout
  while ContinuousClock.now < deadline {
    if await cond() { return true }
    try? await Task.sleep(for: .milliseconds(20))
  }
  return await cond()
}

/// 把日志行收进盒子里供断言（Mods 上报入口与实时会话台的测试共用）。日志回调可能在任意线程上调。
final class LogBox: @unchecked Sendable {
  private let lock = NSLock()
  private var stored: [String] = []

  var lines: [String] {
    lock.lock()
    defer { lock.unlock() }
    return stored
  }

  func record(_ line: String) {
    lock.lock()
    stored.append(line)
    lock.unlock()
  }
}

/// fake hc 帧闸门（09 票）：帧按「测试订阅完成之后」放行，而非按 FAKE_FRAME_GAP_MS 计时。
/// 计时放行在满载下会抢在 subscribe()/Watch 连上之前广播，订阅者漏帧、干等到心跳
/// 判死（status hc_connected=false 混入）——事件序必须由测试显式编排。
struct FrameGate: Sendable {
  let path = FileManager.default.temporaryDirectory
    .appendingPathComponent("frame-gate-\(UUID().uuidString)").path

  /// 并入 fake hc 环境：FAKE_FRAMES 等闸门文件出现才开始吐。
  func env(frames framesPath: String) -> [String: String] {
    ["FAKE_FRAMES": framesPath, "FAKE_FRAMES_WAIT_FILE": path]
  }

  /// 订阅就绪后调用：放行帧。
  func open() {
    FileManager.default.createFile(atPath: path, contents: nil)
  }
}
