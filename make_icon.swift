import AppKit

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size))

image.lockFocus()
guard let ctx = NSGraphicsContext.current?.cgContext else {
    fatalError("No graphics context")
}

ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)

// Outer macOS icon padding & squircle
let pad: CGFloat = 88
let rect = CGRect(x: pad, y: pad, width: size - pad * 2, height: size - pad * 2)
let radius: CGFloat = rect.width * 0.225
let bgPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

// Drop shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: NSColor.black.withAlphaComponent(0.45).cgColor)
ctx.addPath(bgPath)
ctx.setFillColor(NSColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 1.0).cgColor)
ctx.fillPath()
ctx.restoreGState()

// Clip to squircle for gradient background
ctx.saveGState()
ctx.addPath(bgPath)
ctx.clip()

let colorSpace = CGColorSpaceCreateDeviceRGB()
let bgColors = [
    NSColor(red: 0.15, green: 0.19, blue: 0.27, alpha: 1.0).cgColor,
    NSColor(red: 0.07, green: 0.09, blue: 0.13, alpha: 1.0).cgColor
] as CFArray
let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0])!
ctx.drawLinearGradient(bgGrad, start: CGPoint(x: size / 2, y: rect.maxY), end: CGPoint(x: size / 2, y: rect.minY), options: [])

// Subtle top highlight glow
let glowColors = [
    NSColor(red: 0.35, green: 0.58, blue: 1.0, alpha: 0.20).cgColor,
    NSColor.clear.cgColor
] as CFArray
let glowGrad = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0])!
ctx.drawRadialGradient(
    glowGrad,
    startCenter: CGPoint(x: size / 2, y: rect.maxY - 120),
    startRadius: 20,
    endCenter: CGPoint(x: size / 2, y: rect.maxY - 120),
    endRadius: 420,
    options: []
)

// Center of dual gauge arcs
let center = CGPoint(x: size / 2, y: size / 2 - 20)
let startDeg: CGFloat = 215
let endDeg: CGFloat = -35

func drawArc(radius r: CGFloat, lineWidth lw: CGFloat, from a1: CGFloat, to a2: CGFloat, color: NSColor) {
    let p = CGMutablePath()
    p.addArc(center: center, radius: r, startAngle: a1 * .pi / 180, endAngle: a2 * .pi / 180, clockwise: true)
    ctx.setLineWidth(lw)
    ctx.setLineCap(.round)
    ctx.setStrokeColor(color.cgColor)
    ctx.addPath(p)
    ctx.strokePath()
}

// Outer track + Codex emerald arc (left-to-right ~75%)
drawArc(radius: 265, lineWidth: 52, from: startDeg, to: endDeg, color: NSColor.white.withAlphaComponent(0.10))
drawArc(radius: 265, lineWidth: 52, from: startDeg, to: 18, color: NSColor(red: 0.20, green: 0.85, blue: 0.58, alpha: 1.0))

// Inner track + Antigravity blue arc (~68%)
drawArc(radius: 178, lineWidth: 52, from: startDeg, to: endDeg, color: NSColor.white.withAlphaComponent(0.10))
drawArc(radius: 178, lineWidth: 52, from: startDeg, to: 38, color: NSColor(red: 0.36, green: 0.60, blue: 1.0, alpha: 1.0))

// Subtle center dot & crisp needle
ctx.saveGState()
ctx.translateBy(x: center.x, y: center.y)
ctx.rotate(by: -38 * .pi / 180)
let needlePath = CGMutablePath()
needlePath.move(to: CGPoint(x: -14, y: 0))
needlePath.addLine(to: CGPoint(x: 0, y: 125))
needlePath.addLine(to: CGPoint(x: 14, y: 0))
needlePath.closeSubpath()
ctx.addPath(needlePath)
ctx.setFillColor(NSColor.white.withAlphaComponent(0.95).cgColor)
ctx.fillPath()
ctx.restoreGState()

let dotRect = CGRect(x: center.x - 36, y: center.y - 36, width: 72, height: 72)
ctx.setFillColor(NSColor.white.cgColor)
ctx.fillEllipse(in: dotRect)
let innerDotRect = CGRect(x: center.x - 16, y: center.y - 16, width: 32, height: 32)
ctx.setFillColor(NSColor(red: 0.12, green: 0.15, blue: 0.22, alpha: 1.0).cgColor)
ctx.fillEllipse(in: innerDotRect)

ctx.restoreGState()

// Crisp subtle inner border
ctx.addPath(bgPath)
ctx.setLineWidth(4)
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.14).cgColor)
ctx.strokePath()

image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    fatalError("Failed to encode PNG")
}

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
try png.write(to: URL(fileURLWithPath: outPath))
print("Wrote icon: \(outPath)")
