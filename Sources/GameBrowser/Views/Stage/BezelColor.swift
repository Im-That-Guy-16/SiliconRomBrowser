import AppKit
import SwiftUI

/// The glow colours for a platform's big screen bezel and its neon text.
struct BezelColors: Equatable {
    /// Arc-reactor blue, used when a platform hasn't picked a colour.
    static let defaultHex = "#5CCCFF"

    let glow: Color
    /// A near-white tint of the glow for the bright centre of lines and lettering.
    let core: Color

    init(hex: String?) {
        let base = NSColor(hex: hex ?? Self.defaultHex) ?? NSColor(hex: Self.defaultHex)!
        glow = Color(nsColor: base)
        core = Color(nsColor: base.blended(withFraction: 0.72, of: .white) ?? base)
    }

    /// Quick picks in the platform editor.
    static let presets: [(name: String, hex: String)] = [
        ("Arc Blue", "#5CCCFF"),
        ("Neon Pink", "#FF4FD8"),
        ("Arcade Red", "#FF3B3B"),
        ("Toxic Green", "#4DFF7A"),
        ("Amber", "#FFB23F"),
        ("Violet", "#9D6BFF"),
        ("Ice White", "#E8F4FF"),
    ]
}

extension NSColor {
    /// `#RRGGBB` or `RRGGBB`.
    convenience init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }

    var hexString: String? {
        guard let rgb = usingColorSpace(.sRGB) else { return nil }
        func channel(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", channel(rgb.redComponent), channel(rgb.greenComponent), channel(rgb.blueComponent))
    }
}
