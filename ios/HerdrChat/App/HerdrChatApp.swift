import SwiftUI
import HerdrChatClient

@main
struct HerdrChatApp: App {
  @State private var model = AppModel()

  var body: some Scene {
    WindowGroup {
      RootView()
        .environment(model)
        .tint(Theme.tint)
        .preferredColorScheme(.dark)
    }
  }
}

/// 首启未配置 → 引导页（IA ①）；已配置 → 主界面（Inbox + 设置，IA ②⑧；
/// Spaces 砍掉待后续票）。
struct RootView: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    if model.hasConnection {
      TabView {
        InboxScreen()
          .tabItem { Label("Inbox", systemImage: "list.bullet") }
        SettingsScreen()
          .tabItem { Label("设置", systemImage: "gearshape") }
      }
    } else {
      OnboardingScreen()
    }
  }
}
