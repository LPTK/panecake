// Draws Panecake's app icon and menubar icons: a stack of window panes, like a stack of pancakes.
// Usage: swift scripts/generate_icons.swift resources/icons
// Writes app/app.iconset/*.png, app/app.icns (with iconutil) and menubar/menubar-{0,1,2}@2x.png
import AppKit

let iconsDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "resources/icons")

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}

func roundedRect(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

/// draws in a 1024×1024 space, y pointing up, whatever the pixel size
func png(_ pixels: Int, _ draw: (CGContext) -> Void) -> Data {
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    draw(context)
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

struct Stack {
    let x: CGFloat, width: CGFloat, frontY: CGFloat, height: CGFloat, step: CGFloat, radius: CGFloat

    /// back to front
    var panes: [CGRect] {
        (0..<3).reversed().map { CGRect(x: x, y: frontY + CGFloat($0) * step, width: width, height: height) }
    }
}

let appStack = Stack(x: 212, width: 600, frontY: 196, height: 380, step: 84, radius: 52)
let menubarStack = Stack(x: 96, width: 832, frontY: 150, height: 470, step: 150, radius: 96)

func linearGradient(_ context: CGContext, _ path: CGPath, _ top: CGColor, _ bottom: CGColor) {
    let box = path.boundingBox
    let gradient = CGGradient(colorsSpace: nil, colors: [top, bottom] as CFArray, locations: [0, 1])!
    context.saveGState()
    context.addPath(path)
    context.clip()
    context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: box.maxY), end: CGPoint(x: 0, y: box.minY), options: [])
    context.restoreGState()
}

func titleBarDots(_ context: CGContext, _ pane: CGRect, _ barHeight: CGFloat, _ radius: CGFloat, _ fill: CGColor) {
    let y = pane.maxY - barHeight / 2
    context.setFillColor(fill)
    for i in 0..<3 {
        let cx = pane.minX + barHeight * 0.75 + CGFloat(i) * radius * 3.2
        context.fillEllipse(in: CGRect(x: cx - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }
}

func drawPane(_ context: CGContext, _ pane: CGRect, _ shades: (body: UInt32, bodyBottom: UInt32, bar: UInt32)) {
    let path = roundedRect(pane, appStack.radius)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x10204A, 0.35))
    context.addPath(path)
    context.setFillColor(color(shades.body))
    context.fillPath()
    context.restoreGState()
    linearGradient(context, path, color(shades.body), color(shades.bodyBottom))
    context.saveGState()
    context.addPath(path)
    context.clip()
    context.setFillColor(color(shades.bar))
    context.fill(CGRect(x: pane.minX, y: pane.maxY - appStack.step, width: pane.width, height: appStack.step))
    context.restoreGState()
    context.addPath(path)
    context.setStrokeColor(color(0xB0611C))
    context.setLineWidth(7)
    context.strokePath()
    titleBarDots(context, pane, appStack.step, 13, color(0xFFF4DC))
}

/// a pool of syrup along the top of the stack, with drips running down the title bars
func syrupPath(_ top: CGFloat, _ left: CGFloat, _ right: CGFloat) -> CGPath {
    let thickness = CGFloat(30)
    let drips: [(x: CGFloat, length: CGFloat, width: CGFloat)] = [(left + 50, 80, 34), (left + 215, 150, 40), (right - 60, 96, 36)]
    let path = CGMutablePath()
    path.move(to: CGPoint(x: left, y: top + 4))
    path.addLine(to: CGPoint(x: right, y: top + 4))
    path.addQuadCurve(to: CGPoint(x: right - 20, y: top - thickness), control: CGPoint(x: right + 6, y: top - thickness))
    for drip in drips.reversed() {
        let half = drip.width / 2
        path.addLine(to: CGPoint(x: drip.x + half + 14, y: top - thickness))
        path.addQuadCurve(to: CGPoint(x: drip.x + half, y: top - thickness - 22), control: CGPoint(x: drip.x + half, y: top - thickness))
        path.addLine(to: CGPoint(x: drip.x + half, y: top - thickness - drip.length))
        path.addArc(center: CGPoint(x: drip.x, y: top - thickness - drip.length), radius: half, startAngle: 0, endAngle: .pi, clockwise: true)
        path.addLine(to: CGPoint(x: drip.x - half, y: top - thickness - 22))
        path.addQuadCurve(to: CGPoint(x: drip.x - half - 14, y: top - thickness), control: CGPoint(x: drip.x - half, y: top - thickness))
    }
    path.addLine(to: CGPoint(x: left + 20, y: top - thickness))
    path.addQuadCurve(to: CGPoint(x: left, y: top + 4), control: CGPoint(x: left - 6, y: top - thickness))
    path.closeSubpath()
    return path
}

func drawSyrupAndButter(_ context: CGContext, _ top: CGFloat) {
    let syrup = syrupPath(top, appStack.x + 170, appStack.x + appStack.width - 40)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -4), blur: 6, color: color(0x3A1604, 0.35))
    context.addPath(syrup)
    context.setFillColor(color(0x7E330B))
    context.fillPath()
    context.restoreGState()
    linearGradient(context, syrup, color(0xB4561A), color(0x6E2A08))
    context.setStrokeColor(color(0xF3B074, 0.7))
    context.setLineWidth(7)
    context.setLineCap(.round)
    context.move(to: CGPoint(x: appStack.x + 200, y: top - 6))
    context.addLine(to: CGPoint(x: appStack.x + 290, y: top - 6))
    context.strokePath()
    let butter = roundedRect(CGRect(x: appStack.x + appStack.width / 2 + 10, y: top - 6, width: 140, height: 76), 18)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -5), blur: 8, color: color(0x5A2A08, 0.45))
    context.addPath(butter)
    context.setFillColor(color(0xFFE98A))
    context.fillPath()
    context.restoreGState()
    linearGradient(context, butter, color(0xFFF8CC), color(0xFFDF6E))
    context.addPath(butter)
    context.setStrokeColor(color(0xDDB23A))
    context.setLineWidth(5)
    context.strokePath()
}

func drawAppIcon(_ context: CGContext) {
    let background = roundedRect(CGRect(x: 100, y: 100, width: 824, height: 824), 185)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.3))
    context.addPath(background)
    context.setFillColor(color(0x3E6FE6))
    context.fillPath()
    context.restoreGState()
    linearGradient(context, background, color(0x8EC8FF), color(0x3B63D9))
    let shades: [(UInt32, UInt32, UInt32)] = [(0xE4A142, 0xD58F33, 0xD28128), (0xEFB352, 0xE29F40, 0xDF9236), (0xFFF6E2, 0xF6E1B8, 0xEBA342)]
    let panes = appStack.panes
    for (pane, shade) in zip(panes, shades) {
        drawPane(context, pane, shade)
    }
    drawSyrupAndButter(context, panes[0].maxY)
}

/// monochrome template: outlines (or fills) of the panes, separated by transparent gaps
func drawMenubarTemplate(_ context: CGContext, filled: Bool) {
    let lineWidth = CGFloat(76)
    let gap = CGFloat(56)
    let black = color(0x000000)
    for pane in menubarStack.panes {
        let path = roundedRect(pane, menubarStack.radius)
        context.saveGState()
        context.setBlendMode(.clear)
        context.addPath(roundedRect(pane.insetBy(dx: -gap, dy: -gap), menubarStack.radius + gap))
        context.fillPath()
        context.restoreGState()
        context.addPath(filled ? path : roundedRect(pane.insetBy(dx: lineWidth / 2, dy: lineWidth / 2), menubarStack.radius - lineWidth / 2))
        if filled {
            context.setFillColor(black)
            context.fillPath()
        } else {
            context.setStrokeColor(black)
            context.setLineWidth(lineWidth)
            context.strokePath()
        }
    }
    let front = menubarStack.panes.last!
    context.setBlendMode(filled ? .clear : .normal)
    titleBarDots(context, front.insetBy(dx: filled ? 30 : lineWidth, dy: filled ? 30 : lineWidth), 120, 34, black)
}

func write(_ data: Data, _ path: String) throws {
    let url = iconsDir.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
}

let iconset = "app/app.iconset"
try? FileManager.default.removeItem(at: iconsDir.appendingPathComponent(iconset))
for points in [16, 32, 128, 256, 512] {
    try write(png(points, drawAppIcon), "\(iconset)/icon_\(points)x\(points).png")
    try write(png(points * 2, drawAppIcon), "\(iconset)/icon_\(points)x\(points)@2x.png")
}
try write(png(44, { drawMenubarTemplate($0, filled: false) }), "menubar/menubar-0@2x.png")
try write(png(44, { drawMenubarTemplate($0, filled: true) }), "menubar/menubar-1@2x.png")
try write(png(44, drawAppIcon), "menubar/menubar-2@2x.png")
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconsDir.appendingPathComponent(iconset).path, "-o", iconsDir.appendingPathComponent("app/app.icns").path]
try iconutil.run()
iconutil.waitUntilExit()
exit(iconutil.terminationStatus)
