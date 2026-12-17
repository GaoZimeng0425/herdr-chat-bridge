#if os(macOS)
import HerdrBridgeKit
import SwiftUI

/// 配对二维码小窗（扫码配对 R9）：手机 app 扫码替代手抄 token。
/// 内容 = PairPayload v1 JSON；bridge 未运行时给引导文案。
struct PairQrView: View {
  @ObservedObject var runtime: BridgeRuntime

  /// 配对码里放哪个地址：飞连下隧道与局域网各一个，按手机开没开飞连选
  private enum AddressChoice: Hashable { case tunnel, lan }
  @State private var choice: AddressChoice = .tunnel

  @State private var payloadJson: String?
  @State private var tokenText: String?
  @State private var errorText: String?

  /// 配对码里放哪个地址（tailscale-feilian）：飞连下隧道与局域网各一个，按手机开没开飞连选；
  /// 局域网地址没有了（Mac 离出局域网）就落到隧道那个。isTunnel = 放的是飞连的隧道地址。
  /// 本机的地址去了还没回来时是 nil——那会儿 `listenPlan` 还是旧方案，但没有能放进码里的地址了。
  private var address: (host: String, isTunnel: Bool)? {
    guard runtime.listen != nil, let plan = runtime.listenPlan else { return nil }
    if choice == .lan, let lan = plan.lanHost { return (lan, false) }
    return (plan.host, plan.hostIsTunnel)
  }

  private var host: String? { address?.host }

  /// 二维码跟着它重建：放进码里的地址与端口，任一个变了就换码（局域网地址单独变了、隧道没变也要换）
  private struct QrTarget: Hashable {
    let host: String?
    let port: Int?
  }

  private var qrTarget: QrTarget { QrTarget(host: host, port: runtime.listenPort) }

  var body: some View {
    VStack(spacing: 16) {
      if let payloadJson {
        if runtime.listenPlan?.lanHost != nil {
          Picker("配对码里的地址", selection: $choice) {
            Text("手机开着飞连").tag(AddressChoice.tunnel)
            Text("手机没开飞连").tag(AddressChoice.lan)
          }
          .pickerStyle(.segmented)
          .labelsHidden()
        }
        qrCard(payloadJson)
        if let host, let port = runtime.listenPort {
          Text("\(host):\(port)")
            .font(.system(size: 13, design: .monospaced))
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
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
        // 说明跟着 bridge 所在的网、选中的地址走（tailscale-feilian）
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
    .task(id: qrTarget) { rebuild() }
  }

  /// 说明跟着配对码里的地址走：是飞连的隧道地址 → 手机要开飞连；是局域网的 → 同一个局域网、都不用开飞连
  private var hint: String {
    guard let plan = runtime.listenPlan else { return "" }
    guard plan.network == .feilian else {
      return plan.network == .tailscale
        ? "手机需装 Tailscale 并登录同账号，\n在 app 里选「扫码配对」"
        : "只监听本机回环，手机连不上；\n配置里 listen 只写端口就回到自动"
    }
    return address?.isTunnel == true
      ? "手机和 Mac 连同一个飞连，\n在 app 里选「扫码配对」"
      : "手机和 Mac 在同一个 Wi-Fi / 局域网里，都不用开飞连，\n在 app 里选「扫码配对」"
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
    guard let host, let port = runtime.listenPort else {
      errorText = "这台 Mac 现在没有可用于手机的地址：连上飞连或一个局域网后会自动恢复"
      return
    }
    do {
      let token = try TokenStore.ensureToken()
      let payload = PairPayload(
        host: host,
        port: port,
        token: token,
        name: Host.current().localizedName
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
