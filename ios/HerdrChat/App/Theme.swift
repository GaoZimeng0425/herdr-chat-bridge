import SwiftUI
import HerdrChatClient

/// 设计 token（07 票接入 DESIGN.md 的颜色/圆角层；排版刻度与组件细节留
/// UI 完整票）。改 token = 改本表 + DESIGN.md + Android Theme.kt 同一 commit。
enum Theme {
  static let bg = Color(hex: 0x00_00_00)  // 纯黑底（Grok 风，无分割线，留白分组）
  static let surfaceRow = Color(hex: 0x17_17_1B)  // 行卡片 / 工具簇 / 确认面板
  static let surfaceEmphasis = Color(hex: 0x1F_1F_24)  // 用户气泡 / 选项按钮
  static let surfaceSheet = Color(hex: 0x13_13_16)  // Composer 覆盖层
  static let tint = Color(hex: 0x7A_B6_FF)  // 唯一强调色：勾/spinner/链接
  static let stateOk = Color(hex: 0x4A_DE_80)
  static let stateWarn = Color(hex: 0xFB_BF_24)  // 待确认/连接中
  static let stateErr = Color(hex: 0xF8_71_71)  // 断开/失败

  /// 连接指示色调 → 状态点颜色（ConnIndicator 共用件）。
  static func tone(_ tone: ConnTone) -> Color {
    switch tone {
    case .ok: stateOk
    case .warn: stateWarn
    case .err: stateErr
    }
  }
  static let textPrimary = Color(hex: 0xF4_F4_F5)
  static let textSecondary = Color(hex: 0x9B_9B_A3)
  static let textTertiary = Color(hex: 0x5F_5F_66)  // 分组标题/占位
  static let buttonPrimary = Color(hex: 0xF4_F4_F5)  // 发送键 = 浅底黑字（Grok 标志）
  static let onButtonPrimary = Color.black


  static let rowCardRadius: CGFloat = 16
  static let userBubbleRadius: CGFloat = 22
  static let toolClusterRadius: CGFloat = 18
  static let confirmChoiceRadius: CGFloat = 14  // 确认卡内作答键 / 选择题选项行与文本框（DESIGN rounded.confirm-choice）
  static let tagRadius: CGFloat = 7  // 描边小签（DESIGN rounded.tag）
  static let screenScrollMax: CGFloat = 160  // 读屏兜底卡的屏幕原文限高（DESIGN spacing.screen-scroll-max）
  static let questionScrollMax: CGFloat = 380  // 选择题卡内滚上限（DESIGN spacing.question-scroll-max）
  static let chatListBottom: CGFloat = 34  // 聊天列表底部预留，末块完整露出在下缘渐隐之上（DESIGN spacing.chat-list-bottom；Android 先落地）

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
