// SPDX-License-Identifier: GPL-3.0-only
import AppKit

/// 菜单栏和弹出面板使用同一组模板路径。只有检测到输入运行时才显示波形。
enum PhoneMark: CaseIterable, Sendable {
    case off, seeking, ready, active, retry, paused, issue

    func image(side: CGFloat = 18) -> NSImage {
        let size = NSSize(width: side, height: side)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.saveGState()
            defer { c.restoreGState() }
            c.translateBy(x: rect.minX, y: rect.minY)
            c.scaleBy(x: rect.width / 18, y: rect.height / 18)
            self.draw(in: c)
            return true
        }
        image.isTemplate = true
        return image
    }

    func draw(in c: CGContext) {
        let ink = CGColor(gray: 0, alpha: 1)
        c.setStrokeColor(ink); c.setFillColor(ink)
        c.setLineWidth(1.45); c.setLineCap(.round); c.setLineJoin(.round)
        func segment(_ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
            c.move(to: CGPoint(x: x, y: y)); c.addLine(to: CGPoint(x: x2, y: y2)); c.strokePath()
        }
        func dot(_ x: CGFloat, _ y: CGFloat) {
            c.fillEllipse(in: CGRect(x: x - 0.78, y: y - 0.78, width: 1.56, height: 1.56))
        }
        // 所有状态下手机主体锚点相同，避免状态切换时图标跳动。
        let body = CGRect(x: 2.25, y: 1.25, width: 10, height: 15.5)
        c.addPath(CGPath(roundedRect: body, cornerWidth: 2.4, cornerHeight: 2.4, transform: nil))
        c.strokePath()
        c.setLineWidth(1.25)
        segment(5.9, 3.45, 8.6, 3.45)
        switch self {
        case .off: break
        case .seeking: for x: CGFloat in [4.75, 7.25, 9.75] { dot(x, 9.5) }
        case .active:
            segment(4.85, 8.25, 4.85, 11.25)
            segment(7.25, 6.4, 7.25, 13.4)
            segment(9.65, 7.5, 9.65, 11.8)
        case .ready:
            c.move(to: CGPoint(x: 4.7, y: 9.6))
            c.addLine(to: CGPoint(x: 6.65, y: 7.7))
            c.addLine(to: CGPoint(x: 9.9, y: 11.7))
            c.strokePath()
        case .paused:
            segment(5.9, 7.45, 5.9, 12.1)
            segment(8.6, 7.45, 8.6, 12.1)
        case .issue:
            segment(7.25, 9.3, 7.25, 13.2)
            dot(7.25, 6.9)
        case .retry:
            c.addArc(center: CGPoint(x: 7.25, y: 9.7), radius: 2.55, startAngle: 0, endAngle: 0.89, clockwise: true)
            c.strokePath()
            segment(8.9, 11.65, 8.7, 13.55)
            segment(8.9, 11.65, 7.1, 11.35)
        }
        if self == .ready || self == .active || self == .seeking || self == .retry {
            c.setLineWidth(1.2)
            for r: CGFloat in [3.2, 5.55] {
                c.addArc(center: CGPoint(x: 11.3, y: 11.4), radius: r,
                         startAngle: -0.26, endAngle: 0.82, clockwise: false)
                c.strokePath()
            }
        }
    }
}
