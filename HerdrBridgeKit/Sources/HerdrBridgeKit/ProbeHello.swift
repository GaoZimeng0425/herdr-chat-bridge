import Foundation

/// 探头的报到（agent-adapters 05）：「这个 hc 终端里现在是哪条会话」，解析后的形态。给靠探头对号的 agent 用
/// （omp、opencode；Claude 不靠它，对号走进程文件）。
///
/// 线上格式（v1）——与 Mods 同一个上报入口、同一套口令，信封多一个 `agent`：
/// ```
/// {"v":1,"agent":"omp","ev":"hello","probe":{"name":"herdr-chat-bridge","version":"0.2.1"},"agentVersion":"19.4.4",
///  "term":"t1rk","pid":4711,"sid":"<会话号>","file":"/Users/…/….jsonl","why":"start","t":1764498300000}
/// ```
/// - `agent` 必填：hc `status.app` 的原值，上报入口按它分给对应适配器。Mods 的上报不带这个字段。
/// - `ev` 只有 `hello`：会话启动时报一次，之后是心跳（同一份报到定时重发，所以 bridge 重启后开着的会话自己重新对上），
///   换会话（`/new`、`/resume`、fork）时带着新的会话号再报。实时内容另走 `ev: live`（``OmpLiveReport``）。
/// - `sid` 必填：会话号。**空串** = 这个终端现在不在任何一条有编号的会话上（opencode 刚 `/new`、还没发过第一句——它的会话号要到
///   第一句发出时才生成，agent-adapters 10）。omp 的会话一启动就有号，omp 的适配器不认空串。
/// - `term` = 探头所在 hc 终端的终端号（探头自己进程环境里的 `HC_TERMINAL_ID`；读不到就不带——bridge
///   丢弃这种报到）。`pid` = agent 进程的进程号。`file` = 会话文件路径（opencode 的会话在它自己的服务里，没有）。
/// - `clear`（可省，省 = false）= true：这一声是因为你清了上下文（omp 的 `/clear`）——会话号没变，但手机上开着的流
///   要照样结束、重开（agent-adapters 07）。
/// - `probe`（探头的名字与版本）与 `agentVersion`（agent 自己的版本）只进日志：适配器核对过的版本之外不拦。
/// - `why`：这一声为什么报（start / switch / branch / clear / heartbeat / retry）。bridge 只认得出 `branch`：在会话树里换节点
///   （omp 的 `/tree`）不换会话号，也要结束开着的流；其余只排查用。
/// - `t` 是探头的钟（毫秒）。
public struct ProbeHello: Sendable, Equatable {

  public var agent: String
  public var sessionId: String
  public var terminal: String?
  public var pid: Int32?
  public var sessionFile: String?
  /// 「名字@版本」。
  public var probe: String?
  public var agentVersion: String?
  public var why: String?
  /// 这一声是因为清了上下文：会话号没变，开着的流也要结束。
  public var clear: Bool
  public var time: Date

  public init(
    agent: String, sessionId: String, terminal: String? = nil, pid: Int32? = nil, sessionFile: String? = nil,
    probe: String? = nil, agentVersion: String? = nil, why: String? = nil, clear: Bool = false, time: Date = Date()
  ) {
    self.agent = agent
    self.sessionId = sessionId
    self.terminal = terminal
    self.pid = pid
    self.sessionFile = sessionFile
    self.probe = probe
    self.agentVersion = agentVersion
    self.why = why
    self.clear = clear
    self.time = time
  }
}

extension ProbeHello {

  /// 信封与字段都认得才给出对象；缺必填字段、版本不对、事件不是 hello 都是 nil（调用方跳过并记形状）。
  /// 没带 `t` 的按现在算。`sid` 是空串的照收（还没有会话号的新会话，见类型注释）。
  static func parse(_ json: HcJSON) -> ProbeHello? {
    guard
      let envelope = json.object,
      envelope["v"]?.int64 == Int64(ModsReport.version),
      let agent = envelope["agent"]?.string, !agent.isEmpty,
      envelope["ev"]?.string == "hello",
      let sid = envelope["sid"]?.string
    else { return nil }
    let probe = envelope["probe"]?.object
    let name = probe?["name"]?.string
    let version = probe?["version"]?.string
    let time = envelope["t"]?.double.map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date()
    return ProbeHello(
      agent: agent,
      sessionId: sid,
      terminal: envelope["term"]?.string.flatMap { $0.isEmpty ? nil : $0 },
      pid: envelope["pid"]?.int64.flatMap { Int32(exactly: $0) },
      sessionFile: envelope["file"]?.string.flatMap { $0.isEmpty ? nil : $0 },
      probe: name.map { $0 + (version.map { "@\($0)" } ?? "") },
      agentVersion: envelope["agentVersion"]?.string.flatMap { $0.isEmpty ? nil : $0 },
      why: envelope["why"]?.string.flatMap { $0.isEmpty ? nil : $0 },
      clear: envelope["clear"]?.bool == true,
      time: time)
  }
}
