import Foundation

/// 在监听方案的一个地址上听着的服务端。`stop` 只生效一次：重听与停机可能都要停同一个。
public final class Listener: @unchecked Sendable {
  /// 监听方案里的那个地址（配对码、菜单用它）
  public let host: String
  public let server: BridgeServer

  private let lock = NSLock()
  private var stopped = false

  public init(host: String, server: BridgeServer) {
    self.host = host
    self.server = server
  }

  public func stop() {
    lock.lock()
    let first = !stopped
    stopped = true
    lock.unlock()
    if first { server.stop() }
  }
}

/// 让监听的地址跟上 `hosts`（技术方案 §7.2）：先起缺的，再停多的——两个地址都活着的那一小段里新旧都能连。
/// 缺的有一个起不来：这一轮新起的都停掉、原来的不动，错原样抛出去。
public func relisten(
  from old: [Listener],
  on hosts: [String],
  serve: @Sendable (_ host: String) async throws -> BridgeServer
) async throws -> [Listener] {
  func binds(_ listener: Listener, to host: String) -> Bool { NetPolicy.sameAddress(listener.host, host) }
  let kept = old.filter { listener in hosts.contains { binds(listener, to: $0) } }
  var started: [Listener] = []
  for host in hosts
  where !kept.contains { binds($0, to: host) } && !started.contains { binds($0, to: host) } {
    do {
      started.append(Listener(host: host, server: try await serve(host)))
    } catch {
      started.forEach { $0.stop() }
      throw error
    }
  }
  old.filter { listener in !hosts.contains { binds(listener, to: $0) } }.forEach { $0.stop() }
  return kept + started
}
