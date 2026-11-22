import SwiftUI
import HerdrChatClient

/// 来源品牌胶囊（07 票）：几何与色值逐项照 Android Common.kt 的
/// SourceBadge/HarnessMark 复刻（两端一致是 DESIGN.md source-identity token
/// 的立约点）；harness 标记的分发单点=``HarnessMark``——新来源只在那里加
/// 分支，调用方不写 if/else。
struct SourceBadge: View {
  let source: Source

  private var isZcode: Bool { source == .zcode }

  var body: some View {
    HStack(spacing: 3) {
      HarnessMark(source: source)
      Text(isZcode ? "ZCode" : "Claude")
        .font(.system(size: 9.5, weight: .medium))
        .foregroundStyle(isZcode ? Theme.onZcodeBadge : Theme.onClaudeBadge)
    }
    .padding(.horizontal, 6)
    .padding(.vertical, 2)
    .background(isZcode ? Theme.zcodeBadge : Theme.claudeBadge, in: Capsule())
  }
}

/// harness 标记的分发单点。
struct HarnessMark: View {
  let source: Source

  var body: some View {
    switch source {
    case .zcode: ZcodeMark()
    case .claude: ClaudeMark()
    }
  }
}

/// ZCode 品牌标：白 Z（直边倒角风格，照 app 图标矢量复刻）。
private struct ZcodeMark: View {
  var body: some View {
    Canvas { context, canvasSize in
      let w = min(canvasSize.width, canvasSize.height)
      var path = Path()
      path.move(to: CGPoint(x: 0.12 * w, y: 0.15 * w))
      path.addLine(to: CGPoint(x: 0.88 * w, y: 0.15 * w))
      path.addLine(to: CGPoint(x: 0.88 * w, y: 0.32 * w))
      path.addLine(to: CGPoint(x: 0.46 * w, y: 0.68 * w))
      path.addLine(to: CGPoint(x: 0.88 * w, y: 0.68 * w))
      path.addLine(to: CGPoint(x: 0.88 * w, y: 0.85 * w))
      path.addLine(to: CGPoint(x: 0.12 * w, y: 0.85 * w))
      path.addLine(to: CGPoint(x: 0.12 * w, y: 0.68 * w))
      path.addLine(to: CGPoint(x: 0.54 * w, y: 0.32 * w))
      path.addLine(to: CGPoint(x: 0.12 * w, y: 0.32 * w))
      path.closeSubpath()
      context.fill(path, with: .color(Theme.onZcodeBadge))
    }
    .frame(width: 10, height: 10)
  }
}

/// Claude 品牌标：Anthropic 星芒（12 辐条长短相间）。
private struct ClaudeMark: View {
  var body: some View {
    Canvas { context, canvasSize in
      let side = min(canvasSize.width, canvasSize.height)
      let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
      var path = Path()
      for i in 0..<12 {
        let radius = i % 2 == 0 ? side * 0.36 : side * 0.5
        let angle = Double(i) * 30 * .pi / 180
        path.move(to: center)
        path.addLine(
          to: CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
        )
      }
      context.stroke(
        path,
        with: .color(Theme.onClaudeBadge),
        style: StrokeStyle(lineWidth: 1.1, lineCap: .round)
      )
    }
    .frame(width: 10, height: 10)
  }
}

#Preview("来源徽章") {
  VStack(spacing: 12) {
    SourceBadge(source: .claude)
    SourceBadge(source: .zcode)
  }
  .padding(16)
  .background(Theme.bg)
}
