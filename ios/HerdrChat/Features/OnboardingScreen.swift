import SwiftUI
import HerdrChatClient

/// 首启引导（IA ①）：扫码主路径 + 手输 fallback。只在未配置时出现，
/// 成功后直进 Inbox。
struct OnboardingScreen: View {
  @Environment(AppModel.self) private var model
  @State private var target = ""
  @State private var token = ""
  @State private var showScanPair = false

  var body: some View {
    Form {
      Section {
        Text("1. 手机和 Mac 连同一个网络（Tailscale 同账号，或同一个飞连 / 局域网）\n2. Mac 菜单栏 HerdrChatBridge → 显示配对二维码\n3. 扫码即可连接（或手动输入）")
          .font(.footnote)
          .foregroundStyle(Theme.textSecondary)
      }
      Section("配对") {
        Button("扫码配对") {
          showScanPair = true
        }
      }
      Section("或手动输入") {
        TextField("host:port（Mac 菜单栏里的地址）", text: $target)
          .keyboardType(.URL)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        SecureField("token", text: $token)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
      }
      Section {
        Button("连接") { model.connect(target: target, token: token) }
          .disabled(parseTarget(target) == nil || token.isEmpty)
        if let error = model.lastConnectError {
          Text(error).font(.footnote).foregroundStyle(Theme.stateErr)
        }
      }
    }
    .herdrDarkList()
    .navigationTitle("连接你的 Mac")
    .sheet(isPresented: $showScanPair) {
      ScanPairSheet()
    }
    .onAppear {
      target = model.savedTarget
      token = model.savedToken
    }
  }
}

#Preview {
  OnboardingScreen().environment(AppModel(defaults: .standard))
}
