import Foundation

/// zcode 库变更批次（03 票轮询的产出，监听者各取所需）。
/// INSERT 走 rowid 游标（message/part 表 sequence/session_id 无索引，任何
/// 非 rowid 条件=全表扫）；UPDATE 不换 rowid——finish 落笔与工具结果回填靠
/// 已知 rowid 的 O(1) 复读盯梢（signals 维护 in-flight 尾行、watchParts 登记行）。
public struct ZcodeChangeBatch: Sendable {
  public var newMessages: [(rowid: Int64, row: ZcMessageRow, finish: String?)] = []
  public var newParts: [(rowid: Int64, row: ZcPartRow)] = []
  /// finish 盯梢命中的在途→收尾转移（session 维度）
  public var finishTransitions: [(session: String, role: String, finish: String?)] = []
  /// 工具结果回填（watchParts 登记行的 data 变化）
  public var updatedParts: [(rowid: Int64, row: ZcPartRow)] = []
  /// 当前 presence 全量（表极小，每拍全读，增删都可见）
  public var presence: Set<String> = []
  /// 等桌面确认的工具全集（05 票只通知信号；每拍全读，集合差分消费）
  public var pendingAsks: [ZcPendingAsk] = []
  /// 每会话最后一条消息信号（维护态，含未变会话）
  public var signals: [String: (role: String, finish: String?, lastRowid: Int64)] = [:]
}

/// 轮询监听者：Agent 源（列表/状态）与 Chat 源（打开的会话）各挂一个。
public protocol ZcodePollListener: Sendable {
  func handleZcodeChanges(_ batch: ZcodeChangeBatch) async
}

/// ZCode 会话库增量轮询器：首个监听者注册即起拍、最后一个注销即停拍
/// （空转探针 max(rowid)×2 + presence 全读，3.4GB 真库实测 ~10ms/拍）。
/// `pollOnce()` 公开给测试手动驱动；生产循环按 interval 自转。
public actor ZcodePoller {

  public let interval: Duration
  private let db: ZcodeDb
  private let log: @Sendable (String) -> Void

  private var listeners: [UUID: any ZcodePollListener] = [:]
  private var loopTask: Task<Void, Never>?

  private var primed = false
  private var messageCursor: Int64 = 0
  private var partCursor: Int64 = 0
  private var signals: [String: (role: String, finish: String?, lastRowid: Int64)] = [:]
  private var lastPresence: Set<String> = []
  /// 上拍的待确认集（瞬时读失败时保持原状——清空会让卡片闪没）；镜像不可用
  /// 后恒空（asksGone 一次性记录）
  private var lastAsks: [ZcPendingAsk] = []
  private var asksGoneLogged = false
  /// rowid → 登记它的订阅者集合（多订阅共享同一 part 时不互抢）
  private var watched: [Int64: Set<UUID>] = [:]
  private var watchedData: [Int64: String] = [:]

  public init(
    dbPath: String = ZcodeDb.defaultPath(),
    interval: Duration = .seconds(2),
    log: @escaping @Sendable (String) -> Void = { _ in }
  ) {
    self.db = ZcodeDb(path: dbPath)
    self.interval = interval
    self.log = log
  }

  /// 注册监听者；返回注销闭包（首个注册起拍，注销后归零停拍）。
  public func addListener(_ listener: any ZcodePollListener) -> @Sendable () async -> Void {
    let id = UUID()
    listeners[id] = listener
    if loopTask == nil {
      let interval = interval
      // 首拍前先睡一个 interval：注册方（如测试手动驱动）有机会先做基线拍，
      // 循环不与之赛跑；生产语义不变——起拍晚一个周期无感
      loopTask = Task { [weak self] in
        try? await Task.sleep(for: interval)
        while !Task.isCancelled {
          await self?.pollOnce()
          try? await Task.sleep(for: interval)
        }
      }
    }
    return { [weak self] in await self?.removeListener(id) }
  }

  private func removeListener(_ id: UUID) {
    listeners[id] = nil
    // watched 的清理由登记方（Chat 源 dropWatch 一锅端其 owner 集）负责——
    // 本 id 是监听者命名空间，与 watchParts 的 owner 命名空间不相交，这里不管
    if listeners.isEmpty {
      loopTask?.cancel()
      loopTask = nil
      // 订阅全走后重置游标：下次起拍重新基线，不吐积压的旧变更
      primed = false
    }
  }

  /// 立即基线（幂等；已 primed 则 no-op）。`upTo` = 调用方快照时刻的 max rowid
  /// ——游标钉在快照时刻而非当下，快照之后的插入仍会以增量送达（重叠行由
  /// 订阅端 update 幂等重推消化，评审 P1：快照↔基线间隙丢行）。
  public func primeNow(upTo baseline: (message: Int64, part: Int64)? = nil) {
    guard !primed else { return }
    do {
      let max: (message: Int64, part: Int64)
      if let baseline {
        max = baseline
      } else {
        max = try db.maxRowids()
      }
      messageCursor = max.message
      partCursor = max.part
      signals = try db.lastMessageSignals()
      for (rowid, data) in try watchedPartData() { watchedData[rowid] = data }
      primed = true
    } catch {
      log("zcode 基线拍失败(下拍重试): \(error)")
    }
  }

  /// 登记要盯梢的 part 行（工具 running 未回填时由 Chat 订阅登记；结果落定注销）。
  /// 同步补 watchedData 基线——否则登记行下一拍必报假 update（nil ≠ 现值）。
  public func watchParts(_ rowids: [Int64], owner: UUID) {
    for rowid in rowids {
      watched[rowid, default: []].insert(owner)
    }
    let missing = rowids.filter { watchedData[$0] == nil }
    guard !missing.isEmpty else { return }
    if let fresh = try? db.parts(atRowids: missing) {
      for entry in fresh { watchedData[entry.rowid] = entry.row.data }
    }
  }

  public func unwatchParts(_ rowids: [Int64], owner: UUID) {
    for rowid in rowids {
      guard var owners = watched[rowid] else { continue }
      owners.remove(owner)
      if owners.isEmpty {
        watched[rowid] = nil
        watchedData[rowid] = nil
      } else {
        watched[rowid] = owners
      }
    }
  }

  /// 一拍：探针 → 增量捞取 → UPDATE 盯梢 → 扇出。测试手动驱动；失败记日志
  /// 跳过本拍（瞬时 BUSY 容忍，持续性坏库走快照路径的禁用通知）。
  public func pollOnce() async {
    let batch: ZcodeChangeBatch
    do {
      batch = try collect()
      failureStreak = 0
    } catch {
      // 坏库时每拍都炸：只记首拍与每 50 拍（≈100s）一次，不刷屏
      failureStreak += 1
      if failureStreak == 1 || failureStreak % 50 == 0 {
        log("zcode 轮询失败(已连续 \(failureStreak) 拍，跳过本拍): \(error)")
      }
      return
    }
    guard primed else { return }  // 首拍只做基线
    for listener in listeners.values {
      await listener.handleZcodeChanges(batch)
    }
  }

  private var failureStreak = 0

  private func collect() throws -> ZcodeChangeBatch {
    var batch = ZcodeChangeBatch()
    batch.presence = try db.presenceSessionIds()
    // 只通知信号（05 票）：成功→更新保持态；瞬时失败→沿用上拍（卡片不闪）；
    // 镜像缺表→恒空 + 一次性 log（try? 隔离，不拖垮本拍的 INSERT 增量）
    do {
      lastAsks = try db.pendingAsks()
      asksGoneLogged = false
    } catch let error as ZcodeMirrorGoneError {
      lastAsks = []
      if !asksGoneLogged {
        asksGoneLogged = true
        log("zcode 待确认镜像不可用(只通知降级为无): \(error.detail)")
      }
    } catch {
      log("zcode 待确认读取失败(保持上拍): \(error)")
    }
    batch.pendingAsks = lastAsks

    if !primed {
      primeNow()
      lastPresence = batch.presence
      return batch
    }

    // 游标推进推迟到 collect 成功末尾的单一出口（评审 P2-4）：中后段抛错时
    // 本拍丢弃可重试，INSERT 批不会因游标已越过而永久丢帧
    var nextMessageCursor = messageCursor
    var nextPartCursor = partCursor

    let max = try db.maxRowids()
    if max.message > messageCursor {
      let rows = try db.messagesAfter(rowid: messageCursor)
      batch.newMessages = rows
      // 撞上限说明本拍没捞干净：游标推进到实际取到的最后一行，余量下拍续
      nextMessageCursor = rows.last?.rowid ?? max.message
      for entry in rows {
        // finish 随 SELECT 一次取齐（新消息行插入时 finish 未落——流式语义）
        signals[entry.row.sessionId] = (role: entry.row.role, finish: entry.finish, lastRowid: entry.rowid)
      }
    }
    if max.part > partCursor {
      let rows = try db.partsAfter(rowid: partCursor)
      batch.newParts = rows
      nextPartCursor = rows.last?.rowid ?? max.part
    }

    // finish 盯梢：在途会话的尾行复读（O(1)/会话，presence 会话通常个位数）。
    // try? 隔离——盯梢失败只丢本拍转移检测，不拖垮已捞到的 INSERT 批
    for (session, signal) in signals
    where zcodeTurnInFlight(lastRole: signal.role, lastFinish: signal.finish) {
      guard let fresh = try? db.messageSignal(atRowid: signal.lastRowid) else { continue }
      if fresh.finish != signal.finish || fresh.role != signal.role {
        signals[session] = (role: fresh.role, finish: fresh.finish, lastRowid: signal.lastRowid)
        batch.finishTransitions.append((session: session, role: fresh.role, finish: fresh.finish))
      }
    }

    // watched 盯梢：data 变化的行（工具 running → completed/error）；同上隔离
    if !watched.isEmpty {
      if let fresh = try? db.parts(atRowids: Array(watched.keys)) {
        for entry in fresh where entry.row.data != watchedData[entry.rowid] {
          batch.updatedParts.append(entry)
          watchedData[entry.rowid] = entry.row.data
        }
      }
    }

    messageCursor = nextMessageCursor
    partCursor = nextPartCursor
    batch.signals = signals
    lastPresence = batch.presence
    return batch
  }

  private func watchedPartData() throws -> [(Int64, String)] {
    guard !watched.isEmpty else { return [] }
    return try db.parts(atRowids: Array(watched.keys)).map { ($0.rowid, $0.row.data) }
  }
}
