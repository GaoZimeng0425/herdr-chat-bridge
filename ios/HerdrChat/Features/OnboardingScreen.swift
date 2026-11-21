import SwiftUI
import HerdrChatClient

/// 首启引导（IA ①）：三步说明 + 地址/token + 连接。只在未配置时出现，
/// 成功后直进 Inbox。
struct OnboardingScreen: View {
  @Environment(AppModel.self) private var model
  @State private var target = ""
  @State private var token = ""

  var body: some View {
    Form {
      Section {
        Text("1. 手机装 Tailscale 并登录同账号\n2. Mac 启动菜单栏 HerdrChatBridge\n3. 粘贴地址与 token（Mac: 打开日志目录旁的设置页可见）")
          .font(.footnote)
          .foregroundStyle(Theme.textSecondary)
      }
      Section("连接") {
        TextField("host:port（如 100.119.43.15:7790）", text: $target)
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
    .onAppear {
      target = model.savedTarget
      token = model.savedToken
    }
  }
}

#Preview {
  OnboardingScreen().environment(AppModel(defaults: .standard))
}
