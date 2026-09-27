import AppKit
import ImageIO
import SwiftUI

/// Loads local artwork off the main thread, downsampled to roughly the size it's drawn at.
final class ArtworkCache: @unchecked Sendable {
    static let shared = ArtworkCache()

    private let cache = NSCache<NSString, NSImage>()

    init() {
        cache.countLimit = 600
    }

    func cached(_ url: URL, maxPixel: Int) -> NSImage? {
        cache.object(forKey: key(url, maxPixel))
    }

    func load(_ url: URL, maxPixel: Int) async -> NSImage? {
        if let image = cached(url, maxPixel: maxPixel) {
            return image
        }
        let image = await Task.detached(priority: .userInitiated) { () -> NSImage? in
            if url.isFileURL {
                return Self.downsample(url, maxPixel: maxPixel)
            }
            guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
            return Self.downsample(data: data, maxPixel: maxPixel)
        }.value
        if let image {
            cache.setObject(image, forKey: key(url, maxPixel))
        }
        return image
    }

    func appIcon(for url: URL) -> NSImage {
        let cacheKey = "icon:\(url.path)" as NSString
        if let icon = cache.object(forKey: cacheKey) {
            return icon
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 512, height: 512)
        cache.setObject(icon, forKey: cacheKey)
        return icon
    }

    private func key(_ url: URL, _ maxPixel: Int) -> NSString {
        "\(url.absoluteString)#\(maxPixel)" as NSString
    }

    private static func downsample(_ url: URL, maxPixel: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return downsample(source: source, maxPixel: maxPixel)
    }

    private static func downsample(data: Data, maxPixel: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return downsample(source: source, maxPixel: maxPixel)
    }

    private static func downsample(source: CGImageSource, maxPixel: Int) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}

struct ArtworkImage<Placeholder: View>: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    var maxPixel: Int = 800
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var image: NSImage?
    @State private var loadedURL: URL?

    var body: some View {
        ZStack {
            if let image, loadedURL == url {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: contentMode)
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            guard let url else {
                image = nil
                loadedURL = nil
                return
            }
            if let cached = ArtworkCache.shared.cached(url, maxPixel: maxPixel) {
                image = cached
                loadedURL = url
                return
            }
            let loaded = await ArtworkCache.shared.load(url, maxPixel: maxPixel)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.15)) {
                image = loaded
                loadedURL = url
            }
        }
    }
}

enum ArtworkLayout {
    /// Typical game box (width ÷ height), used until the real image has loaded and for generated title cards.
    static let defaultCoverAspect: CGFloat = 0.71

    /// The largest size with `aspect` (width ÷ height) that fits inside the box.
    static func fit(aspect: CGFloat, maxWidth: CGFloat, maxHeight: CGFloat) -> CGSize {
        guard aspect.isFinite, aspect > 0, maxWidth > 0, maxHeight > 0 else {
            return CGSize(width: max(maxWidth, 0), height: max(maxHeight, 0))
        }
        if maxWidth / maxHeight > aspect {
            return CGSize(width: (maxHeight * aspect).rounded(), height: maxHeight)
        }
        return CGSize(width: maxWidth, height: (maxWidth / aspect).rounded())
    }

    static func aspect(of image: NSImage) -> CGFloat? {
        // Pixel dimensions, not points: a 2000×2000 cover and a 200×200 one are both square.
        let size = image.representations.first.map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) } ?? image.size
        guard size.width > 0, size.height > 0 else { return nil }
        return size.width / size.height
    }
}

/// Decoration that follows the artwork's own outline.
struct ArtworkStyle {
    var cornerRadius: CGFloat = 4
    var borderOpacity: Double = 0.12
    var borderColor: Color = .white
    var borderWidth: CGFloat = 1
    var shadowRadius: CGFloat = 10
    var shadowY: CGFloat = 5
    var shadowOpacity: Double = 0.4

    static let plain = ArtworkStyle(cornerRadius: 0, borderOpacity: 0, shadowRadius: 0, shadowY: 0, shadowOpacity: 0)

    static func selectable(isSelected: Bool, cornerRadius: CGFloat = 8) -> ArtworkStyle {
        ArtworkStyle(
            cornerRadius: cornerRadius,
            borderOpacity: isSelected ? 1 : 0.12,
            borderColor: isSelected ? .accentColor : .white,
            borderWidth: isSelected ? 3 : 1,
            shadowRadius: isSelected ? 12 : 6,
            shadowY: 4,
            shadowOpacity: isSelected ? 0.4 : 0.25
        )
    }
}

/// Artwork drawn at its real proportions inside a bounding box.
///
/// With `reservesBox` the view always takes the whole box (so grids and layouts stay stable) and places the
/// artwork using `alignment`; without it, the view is exactly the artwork's size (for shelves and rows).
struct FittedArtwork<Placeholder: View>: View {
    let url: URL?
    let maxWidth: CGFloat
    let maxHeight: CGFloat
    var alignment: Alignment = .center
    var reservesBox = true
    var placeholderAspect: CGFloat = ArtworkLayout.defaultCoverAspect
    var maxPixel: Int = 800
    var style = ArtworkStyle()
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var image: NSImage?
    @State private var loadedURL: URL?

    var body: some View {
        let loaded = loadedURL == url ? image : nil
        let aspect = loaded.flatMap(ArtworkLayout.aspect(of:)) ?? placeholderAspect
        let size = ArtworkLayout.fit(aspect: aspect, maxWidth: maxWidth, maxHeight: maxHeight)

        let art = ZStack {
            if let loaded {
                Image(nsImage: loaded)
                    .resizable()
                    .interpolation(.high)
            } else {
                placeholder()
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous))
        .overlay {
            if style.borderOpacity > 0 {
                RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
                    .strokeBorder(style.borderColor.opacity(style.borderOpacity), lineWidth: style.borderWidth)
            }
        }
        .shadow(color: .black.opacity(style.shadowOpacity), radius: style.shadowRadius, y: style.shadowY)

        Group {
            if reservesBox {
                art.frame(width: maxWidth, height: maxHeight, alignment: alignment)
            } else {
                art
            }
        }
        .animation(.easeOut(duration: 0.15), value: size)
        .task(id: TaskKey(url: url, maxPixel: maxPixel)) {
            guard let url else {
                image = nil
                loadedURL = nil
                return
            }
            if let cached = ArtworkCache.shared.cached(url, maxPixel: maxPixel) {
                image = cached
                loadedURL = url
                return
            }
            let result = await ArtworkCache.shared.load(url, maxPixel: maxPixel)
            guard !Task.isCancelled else { return }
            image = result
            loadedURL = url
        }
    }

    private struct TaskKey: Hashable {
        let url: URL?
        let maxPixel: Int
    }
}

/// A game's cover at its real proportions: scraped or custom box art, the Mac app icon on a card, or a generated title card.
struct GameCover: View {
    let game: LibraryGame
    let maxWidth: CGFloat
    let maxHeight: CGFloat
    var alignment: Alignment = .bottom
    var reservesBox = true
    var style = ArtworkStyle()

    var body: some View {
        FittedArtwork(
            url: game.coverImageURL,
            maxWidth: maxWidth,
            maxHeight: maxHeight,
            alignment: alignment,
            reservesBox: reservesBox,
            maxPixel: Int(max(maxWidth, maxHeight) * 2.2),
            style: style
        ) {
            if let appURL = game.appBundleURL {
                ZStack {
                    LinearGradient(colors: [Color(white: 0.20), Color(white: 0.08)], startPoint: .top, endPoint: .bottom)
                    Image(nsImage: ArtworkCache.shared.appIcon(for: appURL))
                        .resizable()
                        .scaledToFit()
                        .padding(maxWidth * 0.14)
                        .shadow(color: .black.opacity(0.5), radius: 12, y: 6)
                }
            } else {
                TitleCard(title: game.displayTitle, symbol: "gamecontroller.fill")
            }
        }
    }
}

struct TitleCard: View {
    let title: String
    let symbol: String

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color.gray.opacity(0.36), Color.accentColor.opacity(0.30)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: symbol)
                .font(.system(size: 48))
                .foregroundStyle(.white.opacity(0.16))
            Text(title)
                .font(.headline.bold())
                .multilineTextAlignment(.center)
                .lineLimit(4)
                .padding(14)
                .foregroundStyle(.white.opacity(0.88))
        }
    }
}

/// How a logo reads against a dark background.
struct LogoAppearance: Equatable, Sendable {
    /// Share of the visible pixels that are near-black, 0 to 1.
    let darkFraction: Double
    /// Average colourfulness of the visible pixels, 0 (grey) to 1 (fully saturated).
    let saturation: Double

    static let unknown = LogoAppearance(darkFraction: 0, saturation: 1)

    enum Treatment: Equatable {
        /// Show as-is.
        case original
        /// Mostly dark and colourless (a black wordmark): draw it white.
        case whiteSilhouette
        /// Has dark parts, like black lettering beside a colourful icon: keep the colours and add a light halo.
        case glow
    }

    var treatment: Treatment {
        if darkFraction > 0.5 && saturation < 0.25 {
            return .whiteSilhouette
        }
        return darkFraction > 0.12 ? .glow : .original
    }

    /// Measures, from a small render of the image, how much of it is dark and how colourful it is (alpha-weighted).
    static func measure(_ image: CGImage) -> LogoAppearance {
        let size = 48
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            return true
        }
        guard drawn else { return .unknown }

        var weight = 0.0, dark = 0.0, saturation = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Double(pixels[index + 3]) / 255
            guard alpha > 0.1 else { continue }
            // Un-premultiply.
            let r = Double(pixels[index]) / 255 / alpha
            let g = Double(pixels[index + 1]) / 255 / alpha
            let b = Double(pixels[index + 2]) / 255 / alpha
            let maxChannel = max(r, g, b), minChannel = min(r, g, b)
            let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
            if luminance < 0.25 {
                dark += alpha
            }
            saturation += (maxChannel > 0 ? (maxChannel - minChannel) / maxChannel : 0) * alpha
            weight += alpha
        }
        guard weight > 0 else { return .unknown }
        return LogoAppearance(darkFraction: dark / weight, saturation: saturation / weight)
    }
}

extension ArtworkCache {
    private static let appearanceCache = NSCache<NSString, NSArray>()

    func appearance(of url: URL, image: NSImage) async -> LogoAppearance {
        let key = url.absoluteString as NSString
        if let cached = Self.appearanceCache.object(forKey: key) as? [Double], cached.count == 2 {
            return LogoAppearance(darkFraction: cached[0], saturation: cached[1])
        }
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return .unknown }
        let result = await Task.detached(priority: .utility) { LogoAppearance.measure(cgImage) }.value
        Self.appearanceCache.setObject([result.darkFraction, result.saturation] as NSArray, forKey: key)
        return result
    }
}

/// A logo that stays readable on a dark background: black wordmarks turn white, dark colourful logos get a halo.
struct LogoImage<Fallback: View>: View {
    let url: URL?
    let maxWidth: CGFloat
    let maxHeight: CGFloat
    var alignment: Alignment = .center
    var maxPixel: Int = 400
    @ViewBuilder let fallback: () -> Fallback

    @State private var image: NSImage?
    @State private var appearance: LogoAppearance?
    @State private var loadedURL: URL?

    var body: some View {
        ZStack(alignment: alignment) {
            if let image, let appearance, loadedURL == url {
                let aspect = ArtworkLayout.aspect(of: image) ?? 2
                let size = ArtworkLayout.fit(aspect: aspect, maxWidth: maxWidth, maxHeight: maxHeight)
                let picture = Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size.width, height: size.height)

                switch appearance.treatment {
                case .original:
                    picture
                case .whiteSilhouette:
                    Color.white
                        .frame(width: size.width, height: size.height)
                        .mask(picture)
                case .glow:
                    picture
                        .shadow(color: .white.opacity(0.9), radius: 1)
                        .shadow(color: .white.opacity(0.6), radius: 2.5)
                        .shadow(color: .white.opacity(0.3), radius: 8)
                }
            } else if url == nil || loadedURL == url {
                fallback()
            }
        }
        .frame(width: maxWidth, height: maxHeight, alignment: alignment)
        .task(id: url) {
            guard let url else {
                image = nil
                loadedURL = nil
                return
            }
            guard let loaded = await ArtworkCache.shared.load(url, maxPixel: maxPixel) else {
                image = nil
                loadedURL = url
                return
            }
            let measured = await ArtworkCache.shared.appearance(of: url, image: loaded)
            guard !Task.isCancelled else { return }
            image = loaded
            appearance = measured
            loadedURL = url
        }
    }
}
