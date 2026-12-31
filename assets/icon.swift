// Draws Plasma's app icon: a black rounded square with a white rounded "p" and a violet dot.
// swift assets/icon.swift out.iconset
import AppKit

let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func png(_ px: Int, _ name: String) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let box = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    let u = box.width
    let shape = NSBezierPath(roundedRect: box, xRadius: u * 0.225, yRadius: u * 0.225)
    // Body: near-black with a soft shadow, a faint top sheen and a hairline edge.
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor(white: 0, alpha: 0.35)
    shadow.shadowBlurRadius = u * 0.04
    shadow.shadowOffset = NSSize(width: 0, height: -u * 0.015)
    shadow.set()
    NSColor(white: 0.04, alpha: 1).setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: NSColor(srgbRed: 0.165, green: 0.165, blue: 0.18, alpha: 1), ending: NSColor(white: 0.04, alpha: 1))!.draw(in: shape, angle: -90)
    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    NSGradient(starting: NSColor(white: 1, alpha: 0.10), ending: NSColor(white: 1, alpha: 0))!
        .draw(in: NSRect(x: box.minX, y: box.midY, width: u, height: u / 2), angle: -90)
    NSGraphicsContext.restoreGraphicsState()
    let edge = NSBezierPath(roundedRect: box.insetBy(dx: u * 0.003, dy: u * 0.003), xRadius: u * 0.225, yRadius: u * 0.225)
    edge.lineWidth = max(1, u * 0.006)
    NSColor(white: 1, alpha: 0.12).setStroke()
    edge.stroke()
    // The mark: a rounded "p" and the one accent, a violet dot.
    let base = NSFont.systemFont(ofSize: u * 0.62, weight: .semibold)
    let font = NSFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: u * 0.62) ?? base
    let p = NSAttributedString(string: "p", attributes: [.font: font, .foregroundColor: NSColor.white])
    let size = p.size()
    p.draw(at: NSPoint(x: box.midX - size.width / 2 - u * 0.02, y: box.midY - size.height / 2 + u * 0.06))
    NSColor(srgbRed: 0.545, green: 0.361, blue: 0.965, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: box.midX + u * 0.16, y: box.midY - u * 0.22, width: u * 0.1, height: u * 0.1)).fill()
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}

for pt in [16, 32, 128, 256, 512] {
    png(pt, "icon_\(pt)x\(pt)")
    png(pt * 2, "icon_\(pt)x\(pt)@2x")
}
