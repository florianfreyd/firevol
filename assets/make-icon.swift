// Draws the FireVol icon (1024 px PNG). Run: swift assets/make-icon.swift
import AppKit

let S: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// macOS-style rounded square with a warm gradient
let inset: CGFloat = 100
let rect = CGRect(x: inset, y: inset, width: S - 2 * inset, height: S - 2 * inset)
let shape = CGPath(roundedRect: rect, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.35).cgColor)
ctx.addPath(shape); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(shape); ctx.clip()
let colors = [NSColor(red: 1.00, green: 0.62, blue: 0.20, alpha: 1).cgColor,
              NSColor(red: 0.93, green: 0.24, blue: 0.18, alpha: 1).cgColor,
              NSColor(red: 0.55, green: 0.08, blue: 0.20, alpha: 1).cgColor] as CFArray
let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.minY), options: [])
ctx.restoreGState()

// speaker
ctx.setFillColor(NSColor.white.cgColor)
let cy = S / 2, left: CGFloat = 270
let speaker = CGMutablePath()
speaker.move(to: CGPoint(x: left, y: cy - 75))
speaker.addLine(to: CGPoint(x: left + 110, y: cy - 75))
speaker.addLine(to: CGPoint(x: left + 250, y: cy - 205))
speaker.addLine(to: CGPoint(x: left + 250, y: cy + 205))
speaker.addLine(to: CGPoint(x: left + 110, y: cy + 75))
speaker.addLine(to: CGPoint(x: left, y: cy + 75))
speaker.closeSubpath()
let round = speaker.copy(strokingWithWidth: 36, lineCap: .round, lineJoin: .round, miterLimit: 1)
ctx.addPath(speaker); ctx.fillPath()
ctx.addPath(round); ctx.fillPath()

// three sound waves, fading
ctx.setLineCap(.round)
let cx = left + 250
for (i, r) in [CGFloat(110), 200, 290].enumerated() {
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(1 - CGFloat(i) * 0.25).cgColor)
    ctx.setLineWidth(52)
    ctx.addArc(center: CGPoint(x: cx, y: cy), radius: r, startAngle: -.pi / 3.6, endAngle: .pi / 3.6, clockwise: false)
    ctx.strokePath()
}
NSGraphicsContext.current?.flushGraphics()

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "assets/icon.png")
try! rep.representation(using: .png, properties: [:])!.write(to: out)
print("wrote \(out.path)")
