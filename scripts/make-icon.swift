// Renders the app icon into App/Assets.xcassets (Xcode) and Resources/AppIcon.icns (build-app.sh).
// Run from the repo root:
//   swift scripts/make-icon.swift
//   rm -rf /tmp/AppIcon.iconset && cp -R App/Assets.xcassets/AppIcon.appiconset /tmp/AppIcon.iconset \
//     && rm /tmp/AppIcon.iconset/Contents.json && iconutil -c icns /tmp/AppIcon.iconset -o Resources/AppIcon.icns
import AppKit

/// Draws into a bitmap of exactly `size` pixels (lockFocus would double it on a Retina display).
func render(size: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    rep.size = NSSize(width: size, height: size)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    // macOS app icon grid: the tile fills ~80% of the canvas, leaving room for its shadow.
    let inset = size * 0.1
    let rect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let radius = rect.width * 0.225
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    NSGraphicsContext.current?.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
    shadow.shadowBlurRadius = size * 0.03
    shadow.shadowOffset = NSSize(width: 0, height: -size * 0.012)
    shadow.set()
    // Dark grey at the top fading to near black at the bottom.
    NSGradient(colors: [
        NSColor(calibratedWhite: 0.25, alpha: 1),
        NSColor(calibratedWhite: 0.11, alpha: 1),
        NSColor(calibratedWhite: 0.03, alpha: 1)
    ], atLocations: [0, 0.55, 1], colorSpace: .deviceRGB)!.draw(in: path, angle: -90)
    NSGraphicsContext.current?.restoreGraphicsState()

    // A soft sheen across the top half and a hairline edge, so the tile reads on a dark Dock.
    NSGraphicsContext.current?.saveGraphicsState()
    path.addClip()
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.10), NSColor.white.withAlphaComponent(0)])!
        .draw(in: NSRect(x: rect.minX, y: rect.midY, width: rect.width, height: rect.height / 2), angle: -90)
    NSGraphicsContext.current?.restoreGraphicsState()
    NSColor.white.withAlphaComponent(0.14).setStroke()
    let edge = NSBezierPath(roundedRect: rect.insetBy(dx: size * 0.003, dy: size * 0.003), xRadius: radius, yRadius: radius)
    edge.lineWidth = max(1, size * 0.004)
    edge.stroke()

    // The white gamepad, centred, with a gentle drop shadow.
    let configuration = NSImage.SymbolConfiguration(pointSize: size * 0.40, weight: .regular)
        .applying(.init(paletteColors: [.white]))
    if let symbol = NSImage(systemSymbolName: "gamecontroller.fill", accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
        let symbolSize = symbol.size
        NSGraphicsContext.current?.saveGraphicsState()
        let glyphShadow = NSShadow()
        glyphShadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
        glyphShadow.shadowBlurRadius = size * 0.02
        glyphShadow.shadowOffset = NSSize(width: 0, height: -size * 0.008)
        glyphShadow.set()
        symbol.draw(in: NSRect(
            x: rect.midX - symbolSize.width / 2,
            y: rect.midY - symbolSize.height / 2,
            width: symbolSize.width,
            height: symbolSize.height
        ))
        NSGraphicsContext.current?.restoreGraphicsState()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let iconset = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "App/Assets.xcassets/AppIcon.appiconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
var entries: [String] = []
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = CGFloat(base * scale)
        let rep = render(size: pixels)
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try rep.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
        entries.append(#"    { "filename" : "\#(name)", "idiom" : "mac", "scale" : "\#(scale)x", "size" : "\#(base)x\#(base)" }"#)
    }
}
// The same folder works as an Xcode app icon set and as input for iconutil.
let contents = "{\n  \"images\" : [\n" + entries.joined(separator: ",\n") + "\n  ],\n  \"info\" : { \"author\" : \"xcode\", \"version\" : 1 }\n}\n"
try contents.write(to: iconset.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
let catalog = iconset.deletingLastPathComponent().appendingPathComponent("Contents.json")
try #"{ "info" : { "author" : "xcode", "version" : 1 } }"#.write(to: catalog, atomically: true, encoding: .utf8)
