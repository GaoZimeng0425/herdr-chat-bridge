import SwiftUI
import HerdrChatClient

/// 设置（IA ⑧）：连接状态 / 地址 / token / 断开 / 关于。
struct SettingsScreen: View {
  @Environment(AppModel.self) private var model
  @State private var target = ""
  @State private var token = ""
  @State private var showScanPair = false

  var body: some View {
    Form {
      Section("连接") {
        Button("扫码重新配对") {
          showScanPair = true
        }
        let conn = connIndicator(state: model.state, status: model.store.bridgeStatus)
        HStack {
          Text("状态")
          Spacer()
          Circle()
            .fill(Theme.tone(conn.tone))
            .frame(width: 8, height: 8)
          Text(conn.label)
            .foregroundStyle(Theme.textSecondary)
        }
        HStack {
          Text("版本")
          Spacer()
          Text(versionsLine(model.store.bridgeStatus))
            .foregroundStyle(Theme.textSecondary)
        }
        TextField("host:port", text: $target)
          .keyboardType(.URL)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        SecureField("token", text: $token)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        Button("保存并重连") {
          model.connect(target: target, token: token)
        }
        .disabled(parseTarget(target) == nil || token.isEmpty)
        if let error = model.lastConnectError {
          Text(error).font(.footnote).foregroundStyle(Theme.stateErr)
        }
        Button("断开连接", role: .destructive) {
          model.disconnect()
        }
      }
      Section("关于") {
        Text("手机遥控 Mac Herdr 里的 Claude Code\n协议 bridge.v1（gRPC）· 仓库 herdr-chat-bridge")
          .font(.footnote)
          .foregroundStyle(Theme.textSecondary)
      }
    }
    .herdrDarkList()
    .navigationTitle("设置")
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
  SettingsScreen().environment(AppModel(defaults: .standard))
}
