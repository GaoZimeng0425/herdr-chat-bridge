import Foundation
import HerdrBridgeKit
import HerdrBridgeKitProto
import Testing

/// zcode 读路径真库冒烟（票 02 验收项）——默认跳过，
/// `ZCODE_LIVE=1 swift test --filter ZcodeLiveTests` 才跑：对 3.4GB 真库
/// （Desktop 在跑、WAL 活跃写入中）只读快照 + 打开真实会话出全量消息。
/// 跑完在工单记录证据。
@Suite(.enabled(if: ProcessInfo.processInfo.environment["ZCODE_LIVE"] == "1"))
struct ZcodeLiveTests {

  @Test func realDbSnapshotAndChatOpen() async throws {
    let dbPath = ZcodeDb.defaultPath()
    #expect(FileManager.default.fileExists(atPath: dbPath), "真库不存在：ZCode 装了吗？")

    // 快照：真库只读、活跃会话入列、状态派生不炸
    let agents = ZcodeAgentSource(dbPath: dbPath)
    let view = await agents.snapshot()
    let reason = await agents.disabledReason
    #expect(reason == nil, "守卫误伤真库: \(reason ?? "")")
    #expect(!view.agents.isEmpty, "活跃会话列表为空（本会话自身就该在跑）")
    #expect(view.agents.allSatisfy { $0.source == .zcode })
    #expect(view.agents.allSatisfy { $0.state != .unspecified })
    print("zcode 真库快照：\(view.agents.count) 个会话，空间 \(view.spaces.map(\.name))")

    // 打开一个真会话：优先 spike 遗留（/tmp/zcode-spike），否则最新 interactive
    let db = ZcodeDb(path: dbPath)
    let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
    let sessions = try db.activeSessions(nowMs: nowMs)
    let target = sessions.first { $0.directory.contains("zcode-spike") }
      ?? sessions.first { $0.id.hasPrefix("sess_") }
    let session = try #require(target, "无 interactive 会话可开")

    let chat = ZcodeChatSource(dbPath: dbPath)
    let opened = try await chat.open(terminal: session.id, limit: 20)
    let snapshot = try #require(opened).snapshot
    print("zcode 真会话 \(session.id)（\(session.directory)）：快照 \(snapshot.messages.count) 条 more=\(snapshot.more)")
    #expect(!snapshot.messages.isEmpty, "真实会话快照为空")
    #expect(snapshot.messages.allSatisfy { $0.source == .zcode })
    // 未知 part 类型静默跳过的实证：不抛错即过；消息形状抽查
    if let first = snapshot.messages.first {
      #expect(!first.id.isEmpty)
      #expect(first.ts.hasPrefix("20"))
    }

    // Desktop 无扰动：读完后 presence 集合原样（只读声明的行为背书）
    let presence = try db.presenceSessionIds()
    #expect(!presence.isEmpty, "Desktop 在跑却查不到 presence（WAL 只读坏了吗）")
  }
}
