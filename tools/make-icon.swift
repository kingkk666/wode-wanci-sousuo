import AppKit
import CoreGraphics

let size = 1024
let cs = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                          bytesPerRow: 0, space: cs,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
ctx.setAllowsAntialiasing(true)
ctx.interpolationQuality = .high

let S = CGFloat(size)
// macOS 图标留白：四周各 10%
let inset: CGFloat = S * 0.085
let rect = CGRect(x: inset, y: inset, width: S - inset*2, height: S - inset*2)
let radius: CGFloat = rect.width * 0.2237   // 官方圆角比例

let squircle = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

// —— 外阴影
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -S*0.012), blur: S*0.035,
              color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.35))
ctx.addPath(squircle)
ctx.setFillColor(CGColor(red: 1, green: 0.84, blue: 0, alpha: 1))
ctx.fillPath()
ctx.restoreGState()

// —— 金色渐变背景
ctx.saveGState()
ctx.addPath(squircle)
ctx.clip()
let gold = CGGradient(colorsSpace: cs, colors: [
    CGColor(red: 1.00, green: 0.88, blue: 0.42, alpha: 1),   // 亮金 #FFE06B
    CGColor(red: 1.00, green: 0.78, blue: 0.12, alpha: 1),   // 金 #FFC71F
    CGColor(red: 0.85, green: 0.60, blue: 0.05, alpha: 1)    // 暗金 #D9990D
] as CFArray, locations: [0.0, 0.55, 1.0])!
ctx.drawLinearGradient(gold, start: CGPoint(x: 0, y: S), end: CGPoint(x: S, y: 0), options: [])
// 顶部高光
let gloss = CGGradient(colorsSpace: cs, colors: [
    CGColor(red: 1, green: 1, blue: 1, alpha: 0.28),
    CGColor(red: 1, green: 1, blue: 1, alpha: 0.0)
] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(gloss, start: CGPoint(x: 0, y: S*0.95), end: CGPoint(x: 0, y: S*0.55), options: [])
ctx.restoreGState()

// —— 中间「万」字（蓝绿色 #00BCD4）
let char = "万"
let font = NSFont(name: "PingFangSC-Semibold", size: S * 0.52)
        ?? NSFont(name: "STHeitiSC-Medium", size: S * 0.52)
        ?? NSFont.boldSystemFont(ofSize: S * 0.52)

let teal = NSColor(srgbRed: 0.0, green: 0.74, blue: 0.83, alpha: 1)    // #00BCD4 蓝绿

let attr = NSMutableAttributedString(string: char, attributes: [
    .font: font,
    .foregroundColor: teal
])
let textSize = attr.size()
// 垂直居中微调
let drawRect = CGRect(x: (S - textSize.width)/2,
                      y: (S - textSize.height)/2 - S*0.01,
                      width: textSize.width, height: textSize.height)

let nsctx = NSGraphicsContext(cgContext: ctx, flipped: false)
NSGraphicsContext.current = nsctx
// 字的投影，让它在金底上更立体
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -S*0.008), blur: S*0.02,
              color: CGColor(red: 0.45, green: 0.30, blue: 0.0, alpha: 0.45))
attr.draw(in: drawRect)
ctx.restoreGState()

NSGraphicsContext.current = nil

guard let img = ctx.makeImage() else { exit(1) }
let rep = NSBitmapImageRep(cgImage: img)
guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
print("图标已生成: \(CommandLine.arguments[1])")
