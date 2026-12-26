#if os(macOS)
import HerdrBridgeKit
import RemoteLinkCore
import RemoteLinkHost
import SwiftUI

/// 配对二维码小窗（扫码配对 R9）：手机 app 扫码替代手抄 token。
/// 内容 = remote-link 的配对码；bridge 未运行时给引导文案。
/// 一张码带着这台 Mac 全部能连的地址、按优先级排（multi-network）：手机几个一起试，换网不用重新配对。
struct PairQrView: View {
  @ObservedObject var runtime: BridgeRuntime

  @State private var pairing: Pairing?
  @State private var errorText: String?

  var body: some View {
    VStack(spacing: 16) {
      if let pairing {
        qrCard(PairingCode.encode(pairing))
        // 排第一的优先；后面的（「备用」）手机连不上前面的时用得上
        VStack(alignment: .leading, spacing: 2) {
          ForEach(Array(pairing.endpoints.enumerated()), id: \.element) { index, endpoint in
            Text(verbatim: "\(index == 0 ? "" : "备用 ")\(endpoint)")
              .font(.system(size: 13, design: .monospaced))
              .foregroundStyle(index == 0 ? .secondary : .tertiary)
              .textSelection(.enabled)
          }
        }
        // 手输 fallback：等宽小字可选中拷贝
        Text(pairing.token)
          .font(.system(size: 10, design: .monospaced))
          .foregroundStyle(.tertiary)
          .lineLimit(1)
          .truncationMode(.middle)
          .textSelection(.enabled)
        // 说明跟着在哪几种网上听走（multi-network）
        Text(hint)
          .font(.caption)
          .foregroundStyle(.tertiary)
          .multilineTextAlignment(.center)
      } else if let errorText {
        Image(systemName: "exclamationmark.triangle")
          .font(.title)
          .foregroundStyle(.secondary)
        Text(errorText)
          .font(.callout)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
      } else {
        ProgressView()
      }
    }
    .padding(24)
    .frame(minWidth: 300, minHeight: 360)
    // 在听的地址变了，二维码就重建
    .task(id: runtime.link) { await rebuild() }
  }

  /// 一种网时说手机要怎么连；几种时说手机会自动试
  private var hint: String {
    let networks = runtime.link.bindings.map(\.network)
    guard let first = networks.first else { return "" }
    if networks.count == 1 { return Self.howToReach(first) }
    return "\(networks.map(\.title).joined(separator: "、"))哪个通手机就走哪个，\n换网不用重新扫码（app 要是新版本）"
  }

  private static func howToReach(_ network: NetworkID) -> String {
    switch network {
    case .tailscale: "手机需装 Tailscale 并登录同账号，\n在 app 里选「扫码配对」"
    case .tunnel: "手机和 Mac 连同一个飞连，\n在 app 里选「扫码配对」"
    case .lan: "手机和 Mac 在同一个 Wi-Fi / 局域网里，都不用开飞连，\n在 app 里选「扫码配对」"
    default: "只监听本机回环，手机连不上；\n配置里 listen 只写端口就回到自动"
    }
  }

  /// 白底卡片托 QR：静区 + 最近邻放大保持模块边缘锐利。
  private func qrCard(_ json: String) -> some View {
    Group {
      if let nsImage = Self.qrImage(for: json) {
        Image(nsImage: nsImage)
          .resizable()
          .interpolation(.none)
          .frame(width: 208, height: 208)
      } else {
        // QrCode 有 golden 往返测试兜着，走到这里是 CIContext 异常
        Text("二维码生成失败")
          .font(.callout)
          .foregroundStyle(.secondary)
      }
    }
    .padding(16)
    .background(.white)
    .clipShape(RoundedRectangle(cornerRadius: 12))
  }

  private func rebuild() async {
    pairing = nil
    errorText = nil
    do {
      pairing = try await runtime.pairing()
      if pairing == nil { errorText = runtime.linkProblem ?? "bridge 未运行，请先在菜单栏启动" }
    } catch {
      errorText = "配对信息读取失败：\(error.localizedDescription)"
    }
  }

  private static func qrImage(for json: String) -> NSImage? {
    guard let ciImage = QrCode.image(for: json) else { return nil }
    let context = CIContext()
    guard let cgImage = context.createCGImage(ciImage, from: ciImage.extent) else { return nil }
    return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
  }
}
#endif
