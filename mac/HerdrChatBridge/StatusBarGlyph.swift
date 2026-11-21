import AppKit

/// 菜单栏图标：C·herd 剪影（源形 `prototype/logo/concepts/mono/c-herd-mono.svg`，108 网格），
/// 等比缩到 20×12.5pt 居中在 24×18pt 画布上，template 图（只含黑+alpha，亮暗模式系统反色）。
/// 三态加缀：素形 = 桥在且 hc 通；右上感叹号角标 = 桥在 hc 未通；斜杠 = 未运行。
enum StatusBarGlyph {
    enum Status { case up, hcDown, off }

    private static let s: CGFloat = 20.0 / 64.0   // 源形 glyph 宽 64 网格 → 20pt
    private static func px(_ x: CGFloat) -> CGFloat { 2 + (x - 22) * s }
    private static func py(_ y: CGFloat) -> CGFloat { 2.75 + (74 - y) * s }   // SVG y 向下，画布 y 向上

    static func image(_ status: Status) -> NSImage {
        let image = NSImage(size: NSSize(width: 24, height: 18), flipped: false) { _ in
            drawHerd()
            switch status {
            case .up: break
            case .hcDown: drawWarnBadge()
            case .off: drawSlash()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    /// 双柱闸门 + 三点（源形是一条并集 path，template 只看 alpha，拆多次填充等价）
    private static func drawHerd() {
        NSBezierPath(roundedRect: NSRect(x: px(36), y: py(74), width: 10 * s, height: 40 * s),
                     xRadius: 5 * s, yRadius: 5 * s).fill()
        NSBezierPath(roundedRect: NSRect(x: px(62), y: py(74), width: 10 * s, height: 40 * s),
                     xRadius: 5 * s, yRadius: 5 * s).fill()
        for cx in [27.0, 54.0, 81.0] {
            NSBezierPath(ovalIn: NSRect(x: px(cx - 5), y: py(59), width: 10 * s, height: 10 * s)).fill()
        }
    }

    /// hc 未通：右上角实心圆角标挖出感叹号（SF Symbols 角标惯例）
    private static func drawWarnBadge() {
        NSBezierPath(ovalIn: NSRect(x: 18.6, y: 12.6, width: 5.2, height: 5.2)).fill()
        NSGraphicsContext.current?.compositingOperation = .destinationOut
        NSBezierPath(roundedRect: NSRect(x: 20.78, y: 14.95, width: 0.84, height: 1.9),
                     xRadius: 0.42, yRadius: 0.42).fill()
        NSBezierPath(ovalIn: NSRect(x: 20.75, y: 13.5, width: 0.9, height: 0.9)).fill()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
    }

    /// 未运行：斜杠先擦宽带再画细线（SF Symbols slash 变体惯例：glyph 上开缺口）
    private static func drawSlash() {
        let slash = NSBezierPath()
        slash.move(to: NSPoint(x: 3.5, y: 3.8))
        slash.line(to: NSPoint(x: 20.5, y: 14.2))
        NSGraphicsContext.current?.compositingOperation = .destinationOut
        let gap = slash.copy() as! NSBezierPath
        gap.lineWidth = 4.2
        gap.stroke()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        slash.lineWidth = 1.7
        slash.lineCapStyle = .round
        slash.stroke()
    }
}
