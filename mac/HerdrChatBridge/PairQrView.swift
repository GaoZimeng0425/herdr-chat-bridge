#if os(macOS)
import HerdrBridgeKit
import SwiftUI

/// 配对二维码小窗（扫码配对 R9）：手机 app 扫码替代手抄 token。
/// 内容 = PairPayload v1 JSON；bridge 未运行时给引导文案。
/// 一张码带着这台 Mac 全部能连的地址、按优先级排（multi-network）：手机照着挨个试，换网不用重新配对。
struct PairQrView: View {
  @ObservedObject var runtime: BridgeRuntime

  @State private var payloadJson: String?
  @State private var tokenText: String?
  @State private var errorText: String?

  /// 码里的地址（按优先级）与端口。本机的地址去了还没回来时是 nil——那会儿 `listenPlan` 还是旧方案，
  /// 但没有能放进码里的地址了。
  private struct QrTarget: Hashable {
    let hosts: [String]
    let port: Int
  }

  private var qrTarget: QrTarget? {
    guard runtime.listen != nil, let plan = runtime.listenPlan, let port = runtime.listenPort else { return nil }
    return QrTarget(hosts: plan.hosts, port: port)
  }

  var body: some View {
    VStack(spacing: 16) {
      if let payloadJson {
        qrCard(payloadJson)
        if let target = qrTarget {
          // 排第一的优先；后面的（「备用」）手机连不上前面的时才会去试
          VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(target.hosts.enumerated()), id: \.element) { index, host in
              Text("\(index == 0 ? "" : "备用 ")\(host):\(target.port)")
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(index == 0 ? .secondary : .tertiary)
                .textSelection(.enabled)
            }
          }
        }
        if let tokenText {
          // 手输 fallback：等宽小字可选中拷贝
          Text(tokenText)
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
        }
        // 说明跟着方案里有哪几种网走（multi-network）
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
    // 码里的地址或端口任一个变了，二维码就重建
    .task(id: qrTarget) { rebuild() }
  }

  /// 说明跟着方案里有哪几种网走：一种时说手机要怎么连；几种时说手机会按顺序自动试
  private var hint: String {
    guard let plan = runtime.listenPlan else { return "" }
    if plan.bindings.count == 1 {
      return Self.howToReach(plan.bindings[0].kind)
    }
    return "手机会按 \(plan.bindings.map { $0.kind.title }.joined(separator: " → ")) 的顺序自动试，\n换网不用重新扫码（app 要是新版本）"
  }

  private static func howToReach(_ kind: ListenBinding.Kind) -> String {
    switch kind {
    case .tailscale: "手机需装 Tailscale 并登录同账号，\n在 app 里选「扫码配对」"
    case .tunnel: "手机和 Mac 连同一个飞连，\n在 app 里选「扫码配对」"
    case .lan: "手机和 Mac 在同一个 Wi-Fi / 局域网里，都不用开飞连，\n在 app 里选「扫码配对」"
    case .loopback: "只监听本机回环，手机连不上；\n配置里 listen 只写端口就回到自动"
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

  private func rebuild() {
    payloadJson = nil
    tokenText = nil
    errorText = nil
    guard runtime.running else {
      errorText = "bridge 未运行，请先在菜单栏启动"
      return
    }
    guard let target = qrTarget else {
      errorText = "这台 Mac 现在没有可用于手机的地址：连上飞连或一个局域网后会自动恢复"
      return
    }
    do {
      let token = try TokenStore.ensureToken()
      let payload = PairPayload(
        host: target.hosts[0],
        port: target.port,
        token: token,
        name: Host.current().localizedName,
        // 旧 app 只认 host:port，所以第一个地址在 hosts 里原样再带一份
        hosts: target.hosts.map { "\($0):\(target.port)" }
      )
      payloadJson = try payload.jsonString()
      tokenText = token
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
