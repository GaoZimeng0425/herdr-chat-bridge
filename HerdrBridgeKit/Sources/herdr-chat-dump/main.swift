import Foundation
import HerdrBridgeKit
import HerdrBridgeKitProto

// 对拍/排障小工具：打印某终端会话的整串（打开会话时投影层算出的那串，手机照它画；bun bridge `--chat` 的对应物）。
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
  let source = HcChatSource(hc: hcClient)
  let agents = HcAgentSource(hc: hcClient, hasTranscript: { pid in
    resolveSession(pid: pid)?.transcriptPath != nil
  })
  await agents.start()
  trace("dump: hc 就绪")

  let pid = await pidOf(hcClient, terminal) ?? 0
  trace("dump: pid=\(pid)")
  // 会话视图里的父会话与模型短名（parity-1-discover 00 铺的两个字段）；空 = 取不到
  if let agent = await agents.snapshot().agents.first(where: { $0.terminal == terminal }) {
    print("agent | model=\(agent.model.isEmpty ? "(空)" : agent.model) parent=\(agent.parent.isEmpty ? "(无)" : agent.parent)")
    fflush(stdout)
  }
  // 走一遍打开会话的同一条路（整读会话文件 → 投影层 → 整串），打印手机会看到的那串
  let subscription: ProjectedSubscription?
  do {
    subscription = try await source.openProjected(terminal: terminal, limit: 0)
  } catch {
    // 这个 Task 没人接错：让它抛出去，进程会无声挂住
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    await agents.stop()
    exit(1)
  }
  guard let subscription else {
    FileHandle.standardError.write(Data("无此终端: \(terminal)\n".utf8))
    await agents.stop()
    exit(1)
  }
  let entries = subscription.list.entries
  trace("dump: \(entries.count) 条，适配器状态 \(subscription.list.adapterState)")
  for entry in entries {
    switch entry.kind {
    case .user(let user):
      print("user | \(user.text)\(user.images.isEmpty ? "" : " [\(user.images.count) 张图]")")
    case .assistant(let assistant):
      print("assistant | \(assistant.parts.map(describe).joined(separator: " "))")
    case .notice(let notice):
      print("notice | \(notice.kind)\(notice.text.isEmpty ? "" : " \(notice.text)")")
    case nil:
      print("? | \(entry.id)")
    }
  }
  fflush(stdout)
  await subscription.events.cancel()
  trace("dump: 打印完毕，收尾")
  await agents.stop()
  trace("dump: 收尾完成")
  exit(0)
}

func describe(_ part: Bridge_V1_Part) -> String {
  switch part.kind {
  case .text(let t): return t
  case .tool(let c): return "[\(c.name) \(c.summary)]\(c.hasResult ? " → \(c.result.preview.prefix(80))" : "")"
  case .reasoning(let th): return "[thinking] \(th.text.prefix(80))"
  case .image: return "[image]"
  case nil: return "[?]"
  }
}

func pidOf(_ hcClient: HcClient, _ terminal: String) async -> Int32? {
  await hcClient.get(terminal)?.foreground?.pid
}

dispatchMain()
