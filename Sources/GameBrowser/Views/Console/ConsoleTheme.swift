import AppKit
import SwiftUI

/// Colours and type for the console (EmulationStation-style) interface.
enum ConsoleTheme {
    static let background = Color(red: 0.035, green: 0.035, blue: 0.04)
    static let panel = Color(red: 0.075, green: 0.075, blue: 0.082)
    static let rail = Color(red: 0.055, green: 0.055, blue: 0.06)
    static let divider = Color.white.opacity(0.07)
    static let selection = Color.white.opacity(0.11)
    static let accent = Color(red: 0.93, green: 0.36, blue: 0.24)
    static let text = Color.white.opacity(0.93)
    static let secondaryText = Color.white.opacity(0.56)
    static let tertiaryText = Color.white.opacity(0.32)

    /// Tall condensed display type for platform names.
    static func display(_ size: CGFloat) -> Font {
        .system(size: size, weight: .heavy).width(.compressed)
    }

    static func label(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight).width(.condensed)
    }
}

/// The row of control hints along the bottom: `⏎ SELECT  ⎋ BACK`.
struct ConsoleHintBar: View {
    struct Hint: Hashable {
        let glyph: String
        let label: String
        var action: ConsoleAction?
    }

    @EnvironmentObject private var input: ConsoleInput
    let hints: [Hint]

    var body: some View {
        HStack(spacing: 16) {
            ForEach(hints, id: \.self) { hint in
                HStack(spacing: 5) {
                    // With a controller connected, show its button (✕ ○ △ □ on a DualSense) instead of the key.
                    if let action = hint.action, let symbol = input.symbol(for: action) {
                        Image(systemName: symbol)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(ConsoleTheme.secondaryText)
                    } else {
                        Text(hint.action.flatMap { input.buttonName(for: $0) } ?? hint.glyph)
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(ConsoleTheme.background)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 16, minHeight: 14)
                            .background(ConsoleTheme.secondaryText, in: RoundedRectangle(cornerRadius: 3))
                    }
                    Text(hint.label.uppercased())
                        .font(ConsoleTheme.label(11))
                        .foregroundStyle(ConsoleTheme.secondaryText)
                }
            }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

extension ConsoleHintBar.Hint {
    static func key(_ glyph: String, _ label: String, _ action: ConsoleAction? = nil) -> Self {
        .init(glyph: glyph, label: label, action: action)
    }
}

/// Makes the window's title bar transparent so the console screens run edge to edge.
struct TransparentTitleBar: NSViewRepresentable {
    let isEnabled: Bool

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { apply(to: view.window) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { apply(to: view.window) }
    }

    private func apply(to window: NSWindow?) {
        guard let window else { return }
        window.titlebarAppearsTransparent = isEnabled
        window.titleVisibility = isEnabled ? .hidden : .visible
        if isEnabled {
            window.styleMask.insert(.fullSizeContentView)
            window.backgroundColor = NSColor(ConsoleTheme.background)
        } else {
            window.styleMask.remove(.fullSizeContentView)
            window.backgroundColor = .windowBackgroundColor
        }
    }
}
