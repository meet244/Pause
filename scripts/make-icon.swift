// Renders Pause's app icon into an .iconset folder: swift scripts/make-icon.swift <out.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(size) / 1024
    let tile = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let shape = NSBezierPath(roundedRect: tile, xRadius: 185 * s, yRadius: 185 * s)

    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = 24 * s
    shadow.shadowOffset = NSSize(width: 0, height: -10 * s)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor.black.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Dusk sky: deep indigo at the top, warm sunset at the horizon.
    NSGradient(colors: [
        NSColor(srgbRed: 0.98, green: 0.62, blue: 0.33, alpha: 1),
        NSColor(srgbRed: 0.93, green: 0.36, blue: 0.55, alpha: 1),
        NSColor(srgbRed: 0.42, green: 0.30, blue: 0.86, alpha: 1),
        NSColor(srgbRed: 0.16, green: 0.14, blue: 0.42, alpha: 1),
    ], atLocations: [0, 0.35, 0.72, 1], colorSpace: .sRGB)!.draw(in: shape, angle: 90)

    // Soft glow behind the symbol.
    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    let glow = NSGradient(colors: [NSColor.white.withAlphaComponent(0.28), NSColor.white.withAlphaComponent(0)])!
    glow.draw(fromCenter: NSPoint(x: 512 * s, y: 470 * s), radius: 0,
              toCenter: NSPoint(x: 512 * s, y: 470 * s), radius: 380 * s, options: [])
    NSGraphicsContext.restoreGraphicsState()

    let config = NSImage.SymbolConfiguration(pointSize: 360 * s, weight: .semibold)
        .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
    if let eye = NSImage(systemSymbolName: "eye", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
        let w = eye.size.width, h = eye.size.height
        eye.draw(in: NSRect(x: 512 * s - w / 2, y: 500 * s - h / 2, width: w, height: h))
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try! render(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
