// Draws the app icon (indigo→blue squircle, white microphone, sound arcs) at every macOS size into an .iconset.
// Usage: swiftc -O scripts/make-icon.swift -o /tmp/mkicon && /tmp/mkicon /tmp/AppIcon.iconset && iconutil -c icns /tmp/AppIcon.iconset -o Resources/AppIcon.icns
import AppKit
func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px), pad = s * 0.055, r = NSRect(x: pad, y: pad, width: s - 2 * pad, height: s - 2 * pad)
    let body = NSBezierPath(roundedRect: r, xRadius: r.width * 0.2237, yRadius: r.width * 0.2237)
    NSGraphicsContext.current?.cgContext.saveGState()
    let sh = NSShadow(); sh.shadowColor = NSColor.black.withAlphaComponent(0.35); sh.shadowBlurRadius = s * 0.02; sh.shadowOffset = NSSize(width: 0, height: -s * 0.012); sh.set()
    NSColor(calibratedRed: 0.25, green: 0.2, blue: 0.75, alpha: 1).setFill(); body.fill()
    NSGraphicsContext.current?.cgContext.restoreGState()
    NSGradient(colors: [NSColor(calibratedRed: 0.45, green: 0.35, blue: 0.98, alpha: 1), NSColor(calibratedRed: 0.1, green: 0.45, blue: 0.95, alpha: 1)])!.draw(in: body, angle: -60)
    // soft top highlight
    NSGraphicsContext.current?.cgContext.saveGState(); body.addClip()
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.22), NSColor.white.withAlphaComponent(0)])!.draw(in: NSRect(x: r.minX, y: r.midY, width: r.width, height: r.height / 2), angle: -90)
    NSGraphicsContext.current?.cgContext.restoreGState()
    // microphone
    let cfg = NSImage.SymbolConfiguration(pointSize: s * 0.5, weight: .semibold)
    if let sym = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
        let w = sym.size.width, h = sym.size.height
        let tinted = NSImage(size: sym.size); tinted.lockFocus(); sym.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1); NSColor.white.set(); NSRect(origin: .zero, size: sym.size).fill(using: .sourceAtop); tinted.unlockFocus()
        NSGraphicsContext.current?.cgContext.saveGState()
        let sh2 = NSShadow(); sh2.shadowColor = NSColor.black.withAlphaComponent(0.25); sh2.shadowBlurRadius = s * 0.02; sh2.shadowOffset = NSSize(width: 0, height: -s * 0.01); sh2.set()
        tinted.draw(in: NSRect(x: (s - w) / 2, y: (s - h) / 2, width: w, height: h)); NSGraphicsContext.current?.cgContext.restoreGState()
    }
    // sound arcs either side
    NSColor.white.withAlphaComponent(0.55).setStroke()
    for (i, rad) in [0.30, 0.37].enumerated() {
        for side in [-1.0, 1.0] {
            let p = NSBezierPath(); p.lineWidth = s * 0.028; p.lineCapStyle = .round
            let c = NSPoint(x: s / 2, y: s / 2), rr = s * CGFloat(rad)
            let a0: CGFloat = side < 0 ? 150 : -30, a1: CGFloat = side < 0 ? 210 : 30
            p.appendArc(withCenter: c, radius: rr, startAngle: a0, endAngle: a1); p.stroke(); _ = i
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for (n, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! draw(px).write(to: URL(fileURLWithPath: "\(out)/icon_\(n).png"))
}
