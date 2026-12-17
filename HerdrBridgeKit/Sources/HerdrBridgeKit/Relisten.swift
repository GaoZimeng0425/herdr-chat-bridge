import Foundation

/// 换个地址重听（技术方案 §7.2）：先在新地址上起一个新的、再停旧的——两个地址都活着的那一小段里
/// 新旧都能连。新的起不起来之前什么都不动（旧的接着听），错原样抛出去。
public func relisten(
  from old: BridgeServer?,
  on host: String,
  serve: @Sendable (_ host: String) async throws -> BridgeServer
) async throws -> BridgeServer {
  let next = try await serve(host)
  old?.stop()
  return next
}
