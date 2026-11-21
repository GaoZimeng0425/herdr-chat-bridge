import Foundation

/// 客户端三态（对齐 Android BridgeState 的 UI 语义）。
public enum BridgeState: Equatable, Sendable {
  case disconnected
  case connecting
  case ready
}

/// 解析连接地址 → (host, port)。容忍旧 WS 时代的 `ws://` / `http://` 前缀与
/// `/v1` 后缀（与 Android parseTarget 同款兼容；iOS 虽无存量安装，引导页
/// 粘贴 Mac 侧文档里的 WS 格式地址也不炸）。端口必填。
public func parseTarget(_ url: String) -> (host: String, port: Int)? {
  var s = url.trimmingCharacters(in: .whitespacesAndNewlines)
  for prefix in ["ws://", "http://"] where s.hasPrefix(prefix) {
    s.removeFirst(prefix.count)
  }
  if s.hasSuffix("/v1") { s.removeLast(3) }
  if s.contains("://") { return nil }  // 其它 scheme（https 等）不认
  return splitHostPort(s)
}

private func splitHostPort(_ s: String) -> (host: String, port: Int)? {
  guard let colon = s.lastIndex(of: ":") else { return nil }
  let host = String(s[..<colon])
  let port = Int(s[s.index(after: colon)...])
  guard !host.isEmpty, let port, (1...65_535).contains(port) else { return nil }
  return (host, port)
}
