import AppKit
import CoreGraphics
import Foundation

/// A bezel PNG and the transparent window inside it where the game shows.
struct BezelArtwork: Equatable, @unchecked Sendable {
    let url: URL
    let image: CGImage
    /// Image size in pixels.
    let pixelSize: CGSize
    /// The transparent window, in pixels from the image's top-left corner.
    let opening: CGRect

    var openingAspectRatio: CGFloat { opening.width / max(opening.height, 1) }

    static func == (lhs: BezelArtwork, rhs: BezelArtwork) -> Bool {
        lhs.url == rhs.url && lhs.pixelSize == rhs.pixelSize && lhs.opening == rhs.opening
    }
}

/// Bezel PNGs dropped into the Bezels folder, matched to platforms by file name or chosen per platform.
enum BezelLibrary {
    /// `Platform.bezelImage` value that turns bezels off for a platform, keeping the drawn neon frame.
    static let neonOnly = "none"
    /// Canvas for the templates: a 4K TV. Half-size (1920×1080) bezels work the same way.
    static let templateCanvas = CGSize(width: 3840, height: 2160)

    static var folder: URL { AppPaths.root.appendingPathComponent("Bezels", isDirectory: true) }
    static var templatesFolder: URL { folder.appendingPathComponent("Templates", isDirectory: true) }

    /// PNGs directly in the Bezels folder (the Templates subfolder is ignored).
    static func availableFiles() -> [URL] {
        let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return contents
            .filter { $0.pathExtension.lowercased() == "png" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    static func ensureFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    // MARK: Matching

    /// Lowercased letters and digits only, accents folded: "PlayStation 2" and "playstation-2" both become "playstation2".
    static func matchKey(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
    }

    /// Names a bezel file can use to match a platform automatically, best first.
    static func matchNames(for platform: Platform, info: PlatformInfo?) -> [String] {
        var names = [platform.name, platform.shortName]
        if let preset = platform.presetID { names.append(preset) }
        // Platform IDs look like "nds-527f33"; the preset part is a useful name too.
        if let prefix = platform.id.split(separator: "-").first { names.append(String(prefix)) }
        names += info?.names ?? []
        return names
    }

    static func automaticMatch(for platform: Platform, info: PlatformInfo?, files: [URL]) -> URL? {
        let byKey = Dictionary(files.map { (matchKey($0.deletingPathExtension().lastPathComponent), $0) }, uniquingKeysWith: { first, _ in first })
        for name in matchNames(for: platform, info: info) {
            let key = matchKey(name)
            if !key.isEmpty, let file = byKey[key] {
                return file
            }
        }
        return nil
    }

    /// The bezel file a platform uses: its chosen file, its automatic match, or nil for the neon frame.
    static func file(for platform: Platform, info: PlatformInfo?, files: [URL] = availableFiles()) -> URL? {
        switch platform.bezelImage {
        case neonOnly:
            return nil
        case let name?:
            return files.first { $0.lastPathComponent == name }
        case nil:
            return automaticMatch(for: platform, info: info, files: files)
        }
    }

    // MARK: Loading

    private static let cache = NSCache<NSURL, BezelBox>()

    private final class BezelBox {
        let artwork: BezelArtwork?
        let modified: Date?
        init(artwork: BezelArtwork?, modified: Date?) {
            self.artwork = artwork
            self.modified = modified
        }
    }

    /// Loads a bezel and finds its opening. Nil when the file can't be read or has no transparent window in the middle.
    static func load(_ url: URL) -> BezelArtwork? {
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let cached = cache.object(forKey: url as NSURL), cached.modified == modified {
            return cached.artwork
        }
        var artwork: BezelArtwork?
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
           let opening = detectOpening(in: image)
        {
            artwork = BezelArtwork(url: url, image: image, pixelSize: CGSize(width: image.width, height: image.height), opening: opening)
        }
        cache.setObject(BezelBox(artwork: artwork, modified: modified), forKey: url as NSURL)
        return artwork
    }

    /// Finds the fully transparent window around the image's centre, in pixels from the top-left.
    /// Edges are measured along several lines through the window and the tightest are kept, so rounded or bevelled
    /// corners don't matter.
    static func detectOpening(in image: CGImage, transparentAlpha: UInt8 = 8) -> CGRect? {
        let width = image.width
        let height = image.height
        guard width >= 16, height >= 16,
              let context = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            return nil
        }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }

        // Bitmap memory runs from the top row down.
        func isClear(_ x: Int, _ y: Int) -> Bool {
            data[(y * width + x) * 4 + 3] <= transparentAlpha
        }
        func horizontalRun(_ y: Int, from x: Int) -> (Int, Int) {
            var left = x, right = x
            while left > 0, isClear(left - 1, y) { left -= 1 }
            while right < width - 1, isClear(right + 1, y) { right += 1 }
            return (left, right)
        }
        func verticalRun(_ x: Int, from y: Int) -> (Int, Int) {
            var top = y, bottom = y
            while top > 0, isClear(x, top - 1) { top -= 1 }
            while bottom < height - 1, isClear(x, bottom + 1) { bottom += 1 }
            return (top, bottom)
        }

        let centerX = width / 2
        let centerY = height / 2
        guard isClear(centerX, centerY) else { return nil }

        let (roughTop, roughBottom) = verticalRun(centerX, from: centerY)
        let (roughLeft, roughRight) = horizontalRun(centerY, from: centerX)
        var left = roughLeft, right = roughRight, top = roughTop, bottom = roughBottom

        for fraction in [0.3, 0.5, 0.7] {
            let y = roughTop + Int(Double(roughBottom - roughTop) * fraction)
            if isClear(centerX, y) {
                let run = horizontalRun(y, from: centerX)
                left = max(left, run.0)
                right = min(right, run.1)
            }
            let x = roughLeft + Int(Double(roughRight - roughLeft) * fraction)
            if isClear(x, centerY) {
                let run = verticalRun(x, from: centerY)
                top = max(top, run.0)
                bottom = min(bottom, run.1)
            }
        }

        let opening = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        // A pinhole isn't a game window.
        guard opening.width >= CGFloat(width) * 0.1, opening.height >= CGFloat(height) * 0.1 else { return nil }
        return opening
    }

    /// Where the bezel image and its opening land on a screen: the image is fitted whole and centred.
    static func placement(of artwork: BezelArtwork, on screen: CGSize) -> (image: CGRect, opening: CGRect) {
        let scale = min(screen.width / artwork.pixelSize.width, screen.height / artwork.pixelSize.height)
        let size = CGSize(width: artwork.pixelSize.width * scale, height: artwork.pixelSize.height * scale)
        let origin = CGPoint(x: (screen.width - size.width) / 2, y: (screen.height - size.height) / 2)
        let opening = CGRect(
            x: origin.x + artwork.opening.minX * scale,
            y: origin.y + artwork.opening.minY * scale,
            width: artwork.opening.width * scale,
            height: artwork.opening.height * scale
        )
        return (CGRect(origin: origin, size: size), opening)
    }

    // MARK: Templates

    /// The opening a template gets for a platform: the same shape and position as the drawn neon panel, on a 4K canvas.
    static func templateOpening(for platform: Platform) -> CGRect {
        let layout = StageLayout(size: CGSize(width: templateCanvas.width / 2, height: templateCanvas.height / 2), aspectRatio: platform.panelAspectRatio)
        let panel = layout.panel
        return CGRect(x: (panel.minX * 2).rounded(), y: (panel.minY * 2).rounded(), width: (panel.width * 2).rounded(), height: (panel.height * 2).rounded())
    }

    /// Writes a guide PNG per platform into Bezels/Templates: a dark canvas with the transparent game window cut out,
    /// the logo strip marked, and the numbers a designer needs written on it.
    @discardableResult
    static func writeTemplates(for platforms: [Platform]) throws -> [URL] {
        try FileManager.default.createDirectory(at: templatesFolder, withIntermediateDirectories: true)
        var written: [URL] = []
        for platform in platforms where platform.kind != .macApps {
            guard let data = templatePNG(for: platform) else { continue }
            let url = templatesFolder.appendingPathComponent("\(platform.name) template.png")
            try data.write(to: url, options: .atomic)
            written.append(url)
        }
        return written
    }

    static func templatePNG(for platform: Platform) -> Data? {
        let width = Int(templateCanvas.width), height = Int(templateCanvas.height)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let graphics = NSGraphicsContext(bitmapImageRep: rep)
        else {
            return nil
        }
        rep.size = templateCanvas
        let opening = templateOpening(for: platform)
        let stripHeight = opening.minY
        // Drawing is bottom-left based; template numbers are top-left based.
        func flipped(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height)
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        let context = graphics.cgContext

        NSColor(white: 0.08, alpha: 1).setFill()
        CGRect(x: 0, y: 0, width: width, height: height).fill()

        // The strip where Game Browser draws the platform and game logos and the Quit Game button.
        NSColor(red: 0.2, green: 0.45, blue: 0.9, alpha: 0.18).setFill()
        flipped(CGRect(x: 0, y: 0, width: CGFloat(width), height: stripHeight)).fill()

        func text(_ string: String, size: CGFloat, at point: CGPoint, color: NSColor = .white) {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: size, weight: .semibold),
                .foregroundColor: color,
            ]
            (string as NSString).draw(at: CGPoint(x: point.x, y: CGFloat(height) - point.y - size * 1.25), withAttributes: attributes)
        }

        // Notes go in the top band, drawn before the window is cut so nothing can land inside it.
        let ratio = aspectDescription(width: opening.width, height: opening.height)
        text("\(platform.name) bezel template", size: 52, at: CGPoint(x: 60, y: 20))
        let notes = [
            "Canvas \(width) × \(height) px, PNG with transparency",
            "Game window \(Int(opening.width)) × \(Int(opening.height)) px (\(ratio)) at x \(Int(opening.minX)), y \(Int(opening.minY))",
            "Window must be fully transparent; artwork may overlap its edges",
            "Blue band: logos and Quit Game button sit here",
            "Save as \"\(platform.name).png\" in the Bezels folder",
        ]
        for (index, note) in notes.enumerated() {
            // Two columns of three keep everything inside the band.
            let column = CGFloat(index / 3), line = CGFloat(index % 3)
            text(note, size: 28, at: CGPoint(x: 60 + column * 1900, y: 100 + line * 46), color: NSColor(white: 0.85, alpha: 1))
        }

        // The game window: fully transparent, with a guide line just outside it.
        context.clear(flipped(opening))
        NSColor(red: 0.36, green: 0.8, blue: 1, alpha: 1).setStroke()
        let outline = NSBezierPath(rect: flipped(opening).insetBy(dx: -3, dy: -3))
        outline.lineWidth = 6
        outline.stroke()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    /// "4:3", "16:9", "2:3", or a decimal ratio when the numbers aren't tidy.
    static func aspectDescription(width: CGFloat, height: CGFloat) -> String {
        let ratio = width / max(height, 1)
        let known: [(String, CGFloat)] = [("4:3", 4 / 3), ("16:9", 16 / 9), ("2:3", 2 / 3), ("3:2", 3 / 2), ("10:9", 10 / 9), ("16:10", 16 / 10), ("1:1", 1)]
        if let match = known.first(where: { abs($0.1 - ratio) < 0.015 }) {
            return match.0
        }
        return String(format: "%.3f:1", ratio)
    }
}
