import AVFoundation
import SwiftUI
import HerdrChatClient

/// 扫码配对 sheet（DESIGN.md scan-frame 的 iOS 同款）：AVFoundation QR 识别 →
/// parsePairPayload → model.connect。手输仍是 fallback（引导页字段保留）。
struct ScanPairSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var notice: String?
  @State private var scanned = false
  @State private var cameraAvailable = false

  var body: some View {
    NavigationStack {
      ZStack {
        if cameraAvailable {
          CameraScanner(onQR: handle)
          ScanFrame(notice: notice)
        } else {
          // 相机权限被拒/不可用：空态 + 回手输
          Theme.bg
          VStack(spacing: 20) {
            Text("需要相机权限才能扫码")
              .font(.callout)
              .foregroundStyle(Theme.textSecondary)
            Button("手动输入") { dismiss() }
              .buttonStyle(.bordered)
          }
        }
      }
      .overlay(alignment: .bottom) {
        if cameraAvailable {
          Text("对准 Mac 菜单栏 → 显示配对二维码")
            .font(.subheadline)
            .foregroundStyle(Theme.textSecondary)
            .padding(.bottom, 28)
        }
      }
      .navigationTitle("扫码配对")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("关闭") { dismiss() }
        }
      }
    }
    .preferredColorScheme(.dark)
    .task { await prepareCamera() }
  }

  @MainActor
  private func handle(_ text: String) {
    guard !scanned else { return }
    switch parsePairPayload(text) {
    case .ok(let payload):
      scanned = true
      model.connect(target: "\(payload.host):\(payload.port)", token: payload.token)
      dismiss()
    case .newerVersion:
      notice = "配对码版本太新，请升级 app"
    case .notPairCode:
      notice = "不是 herdr 配对码"
    }
  }

  /// 相机可用才出取景框；不可用（权限拒绝等）走空态。
  private func prepareCamera() async {
    let status = AVCaptureDevice.authorizationStatus(for: .video)
    let granted: Bool
    switch status {
    case .notDetermined:
      granted = await AVCaptureDevice.requestAccess(for: .video)
    case .authorized:
      granted = true
    default:
      granted = false
    }
    cameraAvailable = granted
  }
}

/// 取景框（DESIGN.md scan-frame）：居中 260pt 方形 + 四角描边（臂长 14%·3pt），
/// 框下错误提示。纯覆盖层不参与命中。
private struct ScanFrame: View {
  let notice: String?

  var body: some View {
    VStack(spacing: 14) {
      Canvas { context, size in
        let side = min(size.width, size.height)
        let left = (size.width - side) / 2
        let top = (size.height - side) / 2
        let right = left + side
        let bottom = top + side
        let arm = side * 0.14
        var path = Path()
        func corner(_ x: CGFloat, _ y: CGFloat, _ dx: CGFloat, _ dy: CGFloat) {
          path.move(to: CGPoint(x: x, y: y))
          path.addLine(to: CGPoint(x: x + dx * arm, y: y))
          path.move(to: CGPoint(x: x, y: y))
          path.addLine(to: CGPoint(x: x, y: y + dy * arm))
        }
        corner(left, top, 1, 1)
        corner(right, top, -1, 1)
        corner(left, bottom, 1, -1)
        corner(right, bottom, -1, -1)
        context.stroke(path, with: .color(Theme.textPrimary), lineWidth: 3)
      }
      .frame(maxWidth: .infinity)
      .frame(height: 260)
      if let notice {
        Text(notice)
          .font(.footnote)
          .foregroundStyle(Theme.stateErr)
      }
    }
    .allowsHitTesting(false)
  }
}

/// AVFoundation QR 识别的 representable：session 生命周期跟 UIViewController。
private struct CameraScanner: UIViewControllerRepresentable {
  let onQR: @MainActor (String) -> Void

  func makeUIViewController(context: Context) -> ScannerController {
    ScannerController(onQR: onQR)
  }

  func updateUIViewController(_ uiViewController: ScannerController, context: Context) {}
}

private final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
  private let onQR: @MainActor (String) -> Void
  private let session = AVCaptureSession()
  private let previewLayer = AVCaptureVideoPreviewLayer()

  init(onQR: @escaping @MainActor (String) -> Void) {
    self.onQR = onQR
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) 不在扫码 sheet 的路径上")
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    guard
      let device = AVCaptureDevice.default(for: .video),
      let input = try? AVCaptureDeviceInput(device: device),
      session.canAddInput(input)
    else { return }
    session.addInput(input)

    let output = AVCaptureMetadataOutput()
    guard session.canAddOutput(output) else { return }
    session.addOutput(output)
    output.setMetadataObjectsDelegate(self, queue: .main)
    output.metadataObjectTypes = [.qr]

    previewLayer.session = session
    previewLayer.videoGravity = .resizeAspectFill
    view.layer.addSublayer(previewLayer)
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    previewLayer.frame = view.bounds
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    DispatchQueue.global(qos: .userInitiated).async { [session] in
      session.startRunning()
    }
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    session.stopRunning()
  }

  /// delegate 协议是非隔离的，MainActor 类直接实现会撞 Swift 6 的隔离检查；
  /// 这里只读不可变 onQR 并跳回主线程，nonisolated 是安全且被认可的写法。
  nonisolated func metadataOutput(
    _ output: AVCaptureMetadataOutput,
    didOutput objects: [AVMetadataObject],
    from connection: AVCaptureConnection
  ) {
    guard
      let code = objects.compactMap({ $0 as? AVMetadataMachineReadableCodeObject }).first,
      let text = code.stringValue
    else { return }
    Task { @MainActor in self.onQR(text) }
  }
}
