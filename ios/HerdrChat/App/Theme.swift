import SwiftUI
import HerdrChatClient

/// 设计 token（07 票接入 DESIGN.md 的颜色/圆角层；排版刻度与组件细节留
/// UI 完整票）。改 token = 改本表 + DESIGN.md + Android Theme.kt 同一 commit。
enum Theme {
  static let bg = Color(hex: 0x00_00_00)  // 纯黑底（Grok 风，无分割线，留白分组）
  static let surfaceRow = Color(hex: 0x17_17_1B)  // 行卡片 / 工具簇 / 确认面板
  static let surfaceEmphasis = Color(hex: 0x1F_1F_24)  // 用户气泡 / 选项按钮
  static let surfaceSheet = Color(hex: 0x13_13_16)  // Composer 覆盖层
  static let tint = Color(hex: 0x7A_B6_FF)  // 唯一强调色：光标/勾/spinner
  static let stateOk = Color(hex: 0x4A_DE_80)
  static let stateWarn = Color(hex: 0xFB_BF_24)  // 待确认/连接中
  static let stateErr = Color(hex: 0xF8_71_71)  // 断开/失败
  static let textPrimary = Color(hex: 0xF4_F4_F5)
  static let textSecondary = Color(hex: 0x9B_9B_A3)
  static let textTertiary = Color(hex: 0x5F_5F_66)  // 分组标题/占位
  static let buttonPrimary = Color(hex: 0xF4_F4_F5)  // 发送键 = 浅底黑字（Grok 标志）
  static let onButtonPrimary = Color.black

  // source-identity 身份色（07 票；token 族已在 DESIGN.md/Android Theme.kt，
  // iOS 侧消费同一组值——身份色=识别实体的稳定色，非状态色，总规矩 6）
  static let claudeBadge = Color(hex: 0xD9_77_57)  // Anthropic 赤陶橙
  static let onClaudeBadge = Color(hex: 0x1F_1A_17)
  static let zcodeBadge = Color(hex: 0x2A_2A_2F)  // ZCode 图标深灰（黑底上的抬升面）
  static let onZcodeBadge = Color(hex: 0xF4_F4_F5)

  static let rowCardRadius: CGFloat = 16
  static let userBubbleRadius: CGFloat = 22
  static let toolClusterRadius: CGFloat = 18

  /// agent 状态 → 状态点色，映射与 Android Common.kt 逐条对齐：
  /// done 绿 / working tint 蓝 / blocked 与 error warn 黄 / 无状态灰。
  static func stateColor(_ state: AgentState?) -> Color {
    switch state {
    case .done: stateOk
    case .working: tint
    case .blocked, .error: stateWarn
    case .idle, nil: Color(hex: 0x5F_5F_66)
    }
  }
}

extension Color {
  init(hex: UInt32) {
    self.init(
      .sRGB,
      red: Double((hex >> 16) & 0xFF) / 255,
      green: Double((hex >> 8) & 0xFF) / 255,
      blue: Double(hex & 0xFF) / 255
    )
  }
}

/// List/Form 的黑底适配（隐藏系统底色，铺 token bg）。
struct DarkListBackground: ViewModifier {
  func body(content: Content) -> some View {
    content
      .scrollContentBackground(.hidden)
      .background(Theme.bg)
      .preferredColorScheme(.dark)
  }
}

extension View {
  func herdrDarkList() -> some View { modifier(DarkListBackground()) }
}
