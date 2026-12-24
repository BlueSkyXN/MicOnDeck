// SPDX-License-Identifier: GPL-3.0-only
// 同一套几何路径绘制所有尺寸，坐标系原点在左下角。
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: rgb, components: [
        CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255,
        CGFloat(hex & 255) / 255, alpha
    ])!
}

func draw(_ pixels: Int, _ file: URL) {
    let c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                      space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / 1024
    let small = pixels <= 32
    c.scaleBy(x: scale, y: scale)
    c.setLineCap(.round)
    func roundRect(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
        CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
    func gradient(_ colors: [CGColor], from: CGPoint, to: CGPoint) {
        let ramp = CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil)!
        c.drawLinearGradient(ramp, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    let base = roundRect(CGRect(x: 98, y: 98, width: 828, height: 828), 187)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -13 * scale), blur: 24 * scale, color: color(0x001845, 0.38))
    c.setFillColor(color(0x1553b9)); c.addPath(base); c.fillPath()
    c.restoreGState()
    c.addPath(base); c.clip()
    gradient([color(0x252d9e), color(0x1259dd), color(0x008def), color(0x25d6df)],
             from: CGPoint(x: 270, y: 90), to: CGPoint(x: 763, y: 942))
    c.setLineWidth(10); c.setStrokeColor(color(0xffffff, 0.26)); c.addPath(base); c.strokePath()

    // 手机向左偏移，为右上角的无线信号留白。屏幕内是五节音频波形。
    let x: CGFloat = small ? 472 : 461
    let width: CGFloat = small ? 360 : 342
    let outline = roundRect(CGRect(x: x - width / 2, y: 223, width: width, height: 578), 77)
    c.saveGState()
    c.addPath(outline); c.clip()
    gradient([color(0x111b84, 0.61), color(0x0044c0, 0.26)],
             from: CGPoint(x: 512, y: 225), to: CGPoint(x: 512, y: 809))
    c.restoreGState()
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -5 * scale), blur: 13 * scale, color: color(0x002264, 0.26))
    c.setLineWidth(small ? 59 : 46)
    c.setStrokeColor(color(0xffffff)); c.addPath(outline); c.strokePath()
    c.restoreGState()
    if !small {
        c.setFillColor(color(0xf7fcff))
        c.addPath(roundRect(CGRect(x: x - 49, y: 729, width: 98, height: 23), 11.5)); c.fillPath()
        c.addPath(roundRect(CGRect(x: x - 53, y: 269, width: 106, height: 14), 7)); c.fillPath()
    }
    c.setStrokeColor(color(0x8effed))
    c.setLineWidth(small ? 44 : 31)
    let heights: [CGFloat] = small ? [68, 210, 114] : [48, 146, 239, 99, 52]
    for (n, h) in heights.enumerated() {
        let dx = CGFloat(n - heights.count / 2) * (small ? 77 : 51)
        c.move(to: CGPoint(x: x + dx, y: 503 - h / 2))
        c.addLine(to: CGPoint(x: x + dx, y: 503 + h / 2))
        c.strokePath()
    }
    c.setStrokeColor(color(0xe0fffd))
    c.setLineWidth(small ? 49 : 34)
    for radius: CGFloat in (small ? [177] : [115, 190]) {
        c.addArc(center: CGPoint(x: 627, y: 665), radius: radius,
                 startAngle: -0.16, endAngle: 0.98, clockwise: false)
        c.strokePath()
    }
    let dest = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, c.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(dest))
}

let dir = URL(fileURLWithPath: CommandLine.arguments[1])
for base in [16, 32, 128, 256, 512] {
    for multiplier in 1...2 {
        let suffix = multiplier == 1 ? "" : "@2x"
        draw(base * multiplier, dir.appendingPathComponent("icon_\(base)x\(base)\(suffix).png"))
    }
}
