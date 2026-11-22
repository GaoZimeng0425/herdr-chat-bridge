import Foundation
import HerdrBridgeKit

// 对拍/排障小工具：打印某终端会话的归一化消息（bun bridge `--chat` 的对应物）。
// 用法：swift run herdr-chat-dump <terminal> [hcPath]
let args = CommandLine.arguments
guard args.count >= 2 else {
  FileHandle.standardError.write(Data("用法: herdr-chat-dump <terminal> [hcPath]\n".utf8))
  exit(2)
}
let terminal = args[1]
let hcBin = args.count >= 3 ? args[2] : NSHomeDirectory() + "/.local/bin/hc"

func trace(_ s: String) {
  FileHandle.standardError.write(Data((s + "\n").utf8))
}

Task {
  trace("dump: 起 hcClient")
  let hcClient = HcClient(options: .init(command: [hcBin, "connect"]))
  let hub = ChatHub(options: .init())
  let source = HcChatSource(hc: hcClient, hub: hub)
  let agents = HcAgentSource(hc: hcClient, hasTranscript: { pid in
    resolveSession(pid: pid)?.transcriptPath != nil
  })
  await agents.start()
  trace("dump: hc 就绪")

  let pid = await pidOf(hcClient, terminal) ?? 0
  trace("dump: pid=\(pid)")
  guard let page = await hub.open(terminal: terminal, pid: pid, limit: 0) else {
    FileHandle.standardError.write(Data("无会话（终端不是 agent 或 jsonl 未落盘）: \(terminal)\n".utf8))
    await agents.stop()
      exit(1)
  }
  trace("dump: \(page.messages.count) 条消息")
  fflush(stdout)
  for m in page.messages {
    let head = m.role == .user ? "user" : "assistant"
    var parts: [String] = []
    for part in m.parts {
      switch part {
      case .text(let t): parts.append(t)
      case .tool(let c): parts.append("[\(c.name) \(c.summary)]\(c.result.map { " → \($0.preview.prefix(80))" } ?? "")")
      case .reasoning(let th): parts.append("[thinking\(th.durationMs.map { " \($0/1000)s" } ?? "")] \(th.text.prefix(80))")
      }
    }
    print("\(head) | \(parts.joined(separator: " "))")
  }
  // 附：完整 ChatSubscription 快照走一遍 gRPC 形状（校验 toProto 映射）
  if let subscription = try? await source.open(terminal: terminal, limit: 0) {
    print("---- proto 快照 \(subscription.snapshot.messages.count) 条，more=\(subscription.snapshot.more)")
    fflush(stdout)
    await subscription.events.cancel()
  }
  trace("dump: 打印完毕，收尾")
  await agents.stop()
  await hub.stop()
  trace("dump: 收尾完成")
  exit(0)
}

func pidOf(_ hcClient: HcClient, _ terminal: String) async -> Int32? {
  await hcClient.get(terminal)?.foreground?.pid
}

dispatchMain()
