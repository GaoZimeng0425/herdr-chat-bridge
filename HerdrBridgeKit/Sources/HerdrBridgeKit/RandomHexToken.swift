/// 32 字节随机数的 hex（64 个字符）：hook 密钥、Mods 口令用它生成。手机配对的令牌由 remote-link 管。
/// SystemRandomNumberGenerator 在 Apple 平台是 CSPRNG。
func randomHexToken() -> String {
  var rng = SystemRandomNumberGenerator()
  return (0..<32).map { _ in
    let byte = UInt8.random(in: 0...255, using: &rng)
    return (byte < 16 ? "0" : "") + String(byte, radix: 16)
  }.joined()
}
