import Foundation
import NIOCore
import NIOHTTP1
@testable import HerdrBridgeKit

/// opencode 本机服务的桩（agent-adapters 11 的回环缝，服务客户端与适配器的用例共用）：照真服务的样子回放——Basic 认证
/// （用户名固定 opencode）、按先后分页、游标的编码、「末页也给 next、空页算到底」，都与 opencode 2.4.5 一致
/// （`packages/server/src/handlers/message.ts`、`packages/core/src/session/store.ts` 的 `messageRows`）。
/// 记下收过的每个请求（路径、查询、认证头带得对不对）；不存认证头的值，口令不会经它进断言信息。
final class OpencodeStub: Sendable {

  struct Request: Sendable, Equatable {
    let path: String
    let query: [String: String]
    /// 带的认证头是不是对的（没带、带错都算否）。
    let authorized: Bool
  }

  enum Fail: Sendable, Equatable {
    /// 下一个请求回这个状态码。
    case status(Int)
    /// 下一个请求拖这么久再回。
    case delay(Duration)
    /// 下一个带游标的请求：回一张非空页、游标原样交回（服务端的岔子）。
    case stuckCursor
  }

  /// 桩上的状态。只经同步方法动它（异步上下文里不能直接拿锁）。
  private final class State: @unchecked Sendable {
    private let lock = NSLock()
    private var sessions: [String: (info: HcJSON?, messages: [HcJSON])] = [:]
    private var requests: [Request] = []
    /// 给下一个请求预备的回法（用过即清）。
    private var next: Fail?
    /// 从现在起每个请求都这样回，直到撤掉。
    private var always: Fail?

    func serve(_ session: String, _ info: HcJSON, _ messages: [HcJSON]) {
      lock.lock()
      sessions[session] = (info, messages)
      lock.unlock()
    }

    func session(_ id: String) -> (info: HcJSON?, messages: [HcJSON])? {
      lock.lock()
      defer { lock.unlock() }
      return sessions[id]
    }

    /// 记下这个请求；顺手取出给它预设的回法。一次性的预备（`setNext`）只管下一个请求——「游标不往前走」是给第一个带游标的
    /// 请求预备的，前面的请求不动它；没有一次性的就看「从现在起」的那个。
    func record(_ request: Request) -> Fail? {
      lock.lock()
      defer { lock.unlock() }
      requests.append(request)
      if let next {
        if next == .stuckCursor, request.query["cursor"] == nil { return always }
        self.next = nil
        return next
      }
      return always
    }

    func setNext(_ fail: Fail?) {
      lock.lock()
      next = fail
      lock.unlock()
    }

    func setAlways(_ fail: Fail?) {
      lock.lock()
      always = fail
      lock.unlock()
    }

    var recorded: [Request] {
      lock.lock()
      defer { lock.unlock() }
      return requests
    }
  }

  private final class Holder: @unchecked Sendable {
    var stub: OpencodeStub?
  }

  private let state = State()
  let server: HTTP1Server
  let password: String

  static func start(password: String) async throws -> OpencodeStub {
    let holder = Holder()
    let server = try await HTTP1Server.start(.loopback(host: "127.0.0.1", port: 0), maxBodyBytes: 1 << 20) { head, _ in
      await holder.stub?.route(head) ?? HTTP1Reply(status: 500)
    }
    let stub = OpencodeStub(server: server, password: password)
    holder.stub = stub
    return stub
  }

  private init(server: HTTP1Server, password: String) {
    self.server = server
    self.password = password
  }

  /// 登记文件里该写的服务地址。
  var url: String { "http://127.0.0.1:\(server.port ?? 0)" }

  func stop() async { await server.close() }

  /// 给一个会话配上消息（按先后）与会话信息（缺省只有编号）；没配的会话回 404。
  func serve(session: String, messages: [[String: HcJSON]], info: [String: HcJSON]? = nil) {
    state.serve(session, HcJSON.object(info ?? ["id": .string(session)]), messages.map(HcJSON.object))
  }

  /// 下一个请求的回法（出错 / 拖住）；用过即清。
  func fail(next fail: Fail?) { state.setNext(fail) }

  /// 从现在起每个请求的回法，直到撤掉（传 nil）。
  func fail(fromNowOn fail: Fail?) { state.setAlways(fail) }

  var requests: [Request] { state.recorded }

  // MARK: - 路由

  private func route(_ head: HTTPRequestHead) async -> HTTP1Reply {
    let (path, query) = Self.split(head.uri)
    let authorized = head.headers.first(name: "Authorization") == Self.basic(user: "opencode", password: password)
    let fail = state.record(Request(path: path, query: query, authorized: authorized))
    if case .delay(let duration)? = fail { try? await Task.sleep(for: duration) }
    if case .status(let status)? = fail {
      return .json(status, ["_tag": "StubError", "message": "按测试要求失败"])
    }
    if fail == .stuckCursor, let cursor = query["cursor"] {
      return .json(200, ["data": .array([["id": "msg_stuck", "type": "idle"]]), "cursor": ["next": .string(cursor)]])
    }
    guard authorized else {
      return .json(401, ["_tag": "UnauthorizedError", "message": "Authentication required"])
    }
    return respond(path: path, query: query)
  }

  /// Basic 认证头的值。
  static func basic(user: String, password: String) -> String {
    "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
  }

  private func respond(path: String, query: [String: String]) -> HTTP1Reply {
    let parts = path.split(separator: "/").map(String.init)
    let known = parts.count >= 3 ? state.session(parts[2]) : nil
    guard parts.count >= 3, parts[0] == "api", parts[1] == "session", let known else {
      return .json(404, ["_tag": "NotFoundError", "message": "没有这个路径"])
    }
    if parts.count == 4, parts[3] == "message" {
      let page = Self.page(known.messages, query: query)
      var cursor: [String: HcJSON] = [:]
      if let previous = page.previous { cursor["previous"] = previous }
      if let next = page.next { cursor["next"] = next }
      return .json(200, ["data": .array(page.data), "cursor": .object(cursor)])
    }
    if parts.count == 3, let info = known.info { return .json(200, ["data": info]) }
    return .json(404, ["_tag": "SessionNotFoundError", "sessionID": .string(parts[2]), "message": "Session not found"])
  }

  /// `路径?查询` 拆开。
  private static func split(_ uri: String) -> (String, [String: String]) {
    guard let mark = uri.firstIndex(of: "?") else { return (uri, [:]) }
    var query: [String: String] = [:]
    for pair in uri[uri.index(after: mark)...].split(separator: "&") {
      let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
      if let key = kv.first { query[key] = kv.count > 1 ? kv[1] : "" }
    }
    return (String(uri[..<mark]), query)
  }

  /// 一页消息（与真服务同一个算法）。
  private static func page(_ messages: [HcJSON], query: [String: String]) -> (data: [HcJSON], previous: HcJSON?, next: HcJSON?) {
    let cursor = query["cursor"].flatMap(decodeCursor)
    let requested = cursor?["order"]?.string ?? query["order"] ?? "desc"
    let direction = cursor?["direction"]?.string ?? "next"
    let limit = query["limit"].flatMap { Int($0) } ?? 50
    let anchor = cursor.flatMap { decoded in messages.firstIndex { $0["id"]?.string == decoded["id"]?.string } }
    if cursor != nil, anchor == nil { return ([], nil, nil) }
    let effective = direction == "previous" ? (requested == "asc" ? "desc" : "asc") : requested
    var rows = messages.enumerated().filter { index, _ in
      guard let anchor else { return true }
      return effective == "asc" ? index > anchor : index < anchor
    }.map(\.element)
    if effective == "desc" { rows.reverse() }
    let slice = Array(rows.prefix(limit))
    let data = direction == "previous" ? slice.reversed() : slice
    func encode(_ message: HcJSON?, _ direction: String) -> HcJSON? {
      guard let id = message?["id"]?.string else { return nil }
      return .string(encodeCursor(id: id, order: requested, direction: direction))
    }
    return (data, encode(slice.first, "previous"), encode(slice.last, "next"))
  }

  /// 游标：base64url 的 `{"id","order","direction"}`。
  private static func encodeCursor(id: String, order: String, direction: String) -> String {
    let json: HcJSON = ["id": .string(id), "order": .string(order), "direction": .string(direction)]
    return Data(json.encoded()).base64EncodedString().replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }

  private static func decodeCursor(_ cursor: String) -> [String: HcJSON]? {
    var base64 = cursor.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
    return Data(base64Encoded: base64).flatMap { HcJSON.parse($0)?.object }
  }
}

extension HTTP1Reply {
  static func json(_ status: Int, _ value: HcJSON) -> HTTP1Reply {
    HTTP1Reply(status: status, body: value.encoded())
  }
}
