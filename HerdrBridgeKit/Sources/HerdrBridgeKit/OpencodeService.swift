import Foundation

/// opencode 本机后台服务的客户端（agent-adapters 11；opencode 适配器里跟服务说话的那一段）：bridge 是这个服务的另一个客户端，
/// 只读本机、只读会话。
///
/// - **找服务**：读 opencode 自己的登记文件——`$XDG_STATE_HOME/opencode/service.json`，没设就是 `~/.local/state/opencode/service.json`
///   （与 opencode 自己的客户端同一个位置，`packages/client/src/service-probe.ts`）：服务地址、进程号、版本与口令都在里面。
///   每次用的时候现读、不缓存：服务随时可能重起（换端口、换口令）。
/// - **认证**：Basic，用户名固定 `opencode`，口令取登记里的。口令只活在一次请求的内存里——错误、日志、描述里都不带它，
///   所以这里的错误只说情形（``Unavailable``），不转载运层的错误原文。
/// - **只走本机**：登记的地址不是回环地址就不连（口令是明文发出去的，不能出这台 Mac），按「不可用」回。
/// - **分页**：`GET /api/session/{id}/message?order=asc&limit=N`，之后跟着 `cursor.next` 走；末页也带 `next`，靠空页知道到底了。
struct OpencodeService: Sendable {
  /// 一页要几条消息（服务端缺省 50、没有上限）。本机最大的一份真实会话 687 条、11.6MB：一页 100 条时翻 7 页，
  /// 最大的一页 3.7MB。
  static let defaultPageSize = 100
  /// 一次请求最多等多久（服务卡死时不让打开会话一直挂着；这是请求自己的时限，不是常驻的定时器）。
  static let defaultTimeout: TimeInterval = 15

  let registrationFile: String
  let pageSize: Int
  let session: URLSession

  init(
    registrationFile: String = OpencodeService.defaultRegistrationFile(),
    pageSize: Int = OpencodeService.defaultPageSize,
    timeout: TimeInterval = OpencodeService.defaultTimeout,
    session: URLSession? = nil
  ) {
    self.registrationFile = registrationFile
    self.pageSize = pageSize
    self.session = session ?? OpencodeService.makeSession(timeout: timeout)
  }

  /// 登记文件的缺省位置，照 opencode 自己的客户端：`XDG_STATE_HOME` 设了（且不是空串）在它下面，否则 `~/.local/state`。
  static func defaultRegistrationFile(env: [String: String] = ProcessInfo.processInfo.environment) -> String {
    let state = env["XDG_STATE_HOME"].flatMap { $0.isEmpty ? nil : $0 }
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/state").path
    return (state as NSString).appendingPathComponent("opencode/service.json")
  }

  /// 不留缓存、不带 cookie、不走系统代理的会话：每回都是新请求，只跟本机服务说话。
  static func makeSession(timeout: TimeInterval) -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.urlCache = nil
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.connectionProxyDictionary = [:]
    configuration.timeoutIntervalForRequest = timeout
    configuration.timeoutIntervalForResource = timeout
    return URLSession(configuration: configuration)
  }

  /// 这个会话的全部消息，按先后（不是对象的那几项丢掉）。
  func messages(of sessionID: String) async throws -> [OpencodeRowDictionary.Record] {
    var query = [URLQueryItem(name: "order", value: "asc"), URLQueryItem(name: "limit", value: "\(pageSize)")]
    var messages: [OpencodeRowDictionary.Record] = []
    var followed: String?
    while true {
      let page = try await get(path: "api/session/\(sessionID)/message", query: query)
      guard let data = page["data"]?.array else { throw OpencodeServiceError.badResponse("消息页里没有 data") }
      messages += data.compactMap(\.object)
      guard !data.isEmpty, let next = page["cursor"]?["next"]?.string, !next.isEmpty else { return messages }
      // 游标交回来还是那一个（服务端的岔子）：再问下去也是原地打转
      guard next != followed else { throw OpencodeServiceError.badResponse("游标不往前走") }
      followed = next
      // limit 每页都要带：服务端不带就按它自己的缺省（50）给
      query = [URLQueryItem(name: "cursor", value: next), URLQueryItem(name: "limit", value: "\(pageSize)")]
    }
  }

  /// 这个会话的信息（`GET /api/session/{id}`）。适配器拿它当「服务在不在」的轻声探问——只问一条会话、不拉整串消息。
  func info(of sessionID: String) async throws -> [String: HcJSON] {
    guard let info = try await get(path: "api/session/\(sessionID)", query: [])["data"]?.object else {
      throw OpencodeServiceError.badResponse("会话信息里没有 data")
    }
    return info
  }

  /// 发一个带认证的 GET，交出回的 JSON。
  private func get(path: String, query: [URLQueryItem]) async throws -> HcJSON {
    let service = try registration()
    guard let base = URLComponents(url: service.url.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
      throw OpencodeServiceError.badResponse("登记里的服务地址拼不出请求")
    }
    var components = base
    components.queryItems = query
    guard let url = components.url else { throw OpencodeServiceError.badResponse("登记里的服务地址拼不出请求") }
    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    if let password = service.password {
      request.setValue("Basic " + Data("opencode:\(password)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
    }
    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch let error as URLError where error.code == .timedOut {
      throw OpencodeServiceError.unavailable(.timedOut)
    } catch let error as URLError where error.code == .cancelled {
      throw error
    } catch is URLError {
      throw OpencodeServiceError.unavailable(.unreachable)
    }
    guard let http = response as? HTTPURLResponse else { throw OpencodeServiceError.badResponse("回的不是 HTTP 响应") }
    switch http.statusCode {
    case 200: break
    case 401, 403: throw OpencodeServiceError.unavailable(.unauthorized)
    case 404: throw OpencodeServiceError.notFound
    default: throw OpencodeServiceError.badResponse("HTTP \(http.statusCode)")
    }
    guard let json = HcJSON.parse(data) else { throw OpencodeServiceError.badResponse("回的不是 JSON") }
    return json
  }

  /// 现读登记文件：服务地址与口令。文件不在、读不了、不是 JSON、没带地址 → 没登记；地址不是本机的 → 不连。
  private func registration() throws -> (url: URL, password: String?) {
    guard
      let data = try? Data(contentsOf: URL(fileURLWithPath: registrationFile)),
      let fields = HcJSON.parse(data)?.object,
      let url = fields["url"]?.string.flatMap(URL.init(string:)),
      let host = url.host?.lowercased()
    else { throw OpencodeServiceError.unavailable(.notRegistered) }
    // 回环地址（含 IPv6 的 ::1 与各种写法的 127.0.0.1）才算本机
    let loopback = host == "localhost" || host == "::1" || host.hasPrefix("127.")
    guard url.scheme?.lowercased() == "http", loopback else {
      throw OpencodeServiceError.unavailable(.notLocal)
    }
    return (url, fields["password"]?.string)
  }
}

/// 跟 opencode 本机服务打交道的出错。只说情形与状态码，不转载运层与服务的错误原文——那些里可能带着口令。
enum OpencodeServiceError: Error, Sendable, Equatable {
  /// 服务用不了：适配器状态「不可用」。
  case unavailable(Unavailable)
  /// 服务在、口令也对，但这个会话在它那里没有了。
  case notFound
  /// 服务在，但回的东西不是预期的形状（读会话失败）。
  case badResponse(String)

  enum Unavailable: Sendable, Equatable {
    /// 没有登记文件，或里面没有服务地址（共享服务没开 / 被关了）。
    case notRegistered
    /// 登记的不是本机回环地址：口令是明文发的，不连。
    case notLocal
    /// 登记的端口上没人应（服务停了、登记过期）或连接断在半路。
    case unreachable
    /// 口令不对（服务重起后换了口令、登记是旧的）。
    case unauthorized
    /// 服务应了但一直不回话。
    case timedOut

    /// 日志里的说法。
    var shown: String {
      switch self {
      case .notRegistered: "没有登记（共享服务没开）"
      case .notLocal: "登记的不是本机地址"
      case .unreachable: "连不上"
      case .unauthorized: "口令不对"
      case .timedOut: "没有应答"
      }
    }
  }
}
