import SwiftUI

struct GameStageView: View {
    @EnvironmentObject private var stage: GameStage

    var body: some View {
        let layout = stage.layout
        let panel = layout.panel
        let radius = layout.cornerRadius
        let bezel = stage.bezel

        ZStack(alignment: .topLeading) {
            // Black everywhere except the panel opening.
            BlackoutWithOpening(opening: panel, cornerRadius: radius)
                .fill(Color.black, style: FillStyle(eoFill: true))
                .opacity(stage.blackout)

            // The opening stays black until the game window is in place behind it.
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.black)
                .frame(width: panel.width, height: panel.height)
                .offset(x: panel.minX, y: panel.minY)
                .opacity(stage.holeOpen ? 0 : stage.blackout)

            if stage.coinVisible {
                InsertCoin(lit: stage.coinLit, bezel: bezel, panelWidth: panel.width)
                    .frame(width: panel.width, height: panel.height)
                    .offset(x: panel.minX, y: panel.minY)
                    .transition(.opacity)
            }

            if !stage.holeOpen, stage.detailsVisible {
                LoadingPulse(bezel: bezel)
                    .frame(width: panel.width, height: panel.height)
                    .offset(x: panel.minX, y: panel.minY)
                    .transition(.opacity)
            }

            if let artwork = stage.bezelArtwork {
                // The bezel PNG replaces the drawn frame.
                Image(decorative: artwork.image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: stage.bezelFrame.width, height: stage.bezelFrame.height)
                    .offset(x: stage.bezelFrame.minX, y: stage.bezelFrame.minY)
                    .opacity(stage.bezelVisible ? 1 : 0)
            } else {
                ArcBorder(panel: panel, cornerRadius: radius, progress: stage.borderProgress, showsDetails: stage.detailsVisible, bezel: bezel)
            }

            if layout.showsStrip {
                platformLogo
                divider
                gameLogo
                statusLabel
            } else {
                // No room above the bezel's window: the game logo fades out where it started instead.
                gameLogo
                    .opacity(stage.logoInStrip ? 0 : 1)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        .ignoresSafeArea()
    }

    // MARK: Strip

    private var platformLogo: some View {
        let frame = stage.platformLogoFrame
        return Group {
            if let platform = stage.platform {
                LogoImage(url: stage.platformLogoURL, maxWidth: frame.width, maxHeight: frame.height, alignment: .leading, maxPixel: 900) {
                    Text(platform.shortName.uppercased())
                        .font(ConsoleTheme.display(frame.height * 0.8))
                        .foregroundStyle(ConsoleTheme.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.4)
                        .frame(width: frame.width, height: frame.height, alignment: .leading)
                }
                .frame(width: frame.width, height: frame.height, alignment: .leading)
            }
        }
        .offset(x: frame.minX - (stage.platformLogoVisible ? 0 : 30), y: frame.minY)
        .opacity(stage.platformLogoVisible ? 1 : 0)
    }

    /// A thin neon rule between the platform and game logos.
    private var divider: some View {
        let frame = stage.platformLogoFrame
        let height = stage.layout.stripHeight * 0.42
        return Capsule()
            .fill(stage.bezel.glow)
            .frame(width: 2, height: stage.platformLogoVisible ? height : 0)
            .shadow(color: stage.bezel.glow, radius: 6)
            .offset(x: frame.maxX + stage.layout.stripSpacing, y: (stage.layout.stripHeight - height) / 2 + 4)
            .opacity(stage.platformLogoVisible ? 0.8 : 0)
    }

    private var gameLogo: some View {
        let source = stage.logoSource
        let placement = stage.layout.stripPlacement(for: source.size, after: stage.platformLogoFrame)
        let scale = stage.logoInStrip ? placement.scale : 1
        let origin = stage.logoInStrip ? placement.origin : source.origin

        return Group {
            if let game = stage.game {
                LogoImage(url: game.logoImageURL, maxWidth: source.width, maxHeight: source.height, alignment: .leading, maxPixel: 1400) {
                    Text(game.displayTitle.uppercased())
                        .font(ConsoleTheme.display(source.height * 0.45))
                        .foregroundStyle(ConsoleTheme.text)
                        .lineLimit(2)
                        .minimumScaleFactor(0.4)
                        .frame(width: source.width, height: source.height, alignment: .leading)
                }
                .frame(width: source.width, height: source.height, alignment: .leading)
            }
        }
        .scaleEffect(scale, anchor: .topLeading)
        .offset(x: origin.x, y: origin.y)
        .opacity(stage.game == nil ? 0 : 1)
    }

    private var statusLabel: some View {
        let layout = stage.layout
        return VStack(alignment: .trailing, spacing: 6) {
            Text(stage.status.uppercased())
                .font(ConsoleTheme.label(15))
                .foregroundStyle(stage.bezel.glow)
                .shadow(color: stage.bezel.glow.opacity(0.8), radius: 8)
            if let platform = stage.platform {
                Text(platform.name.uppercased())
                    .font(ConsoleTheme.label(12, weight: .medium))
                    .foregroundStyle(ConsoleTheme.secondaryText)
            }
        }
        .frame(width: 360, height: layout.stripHeight, alignment: .trailing)
        // Leaves room for the Quit Game button at the end of the strip.
        .offset(x: layout.strip.maxX - 360 - GameStage.quitButtonSize.width - 18, y: 4)
        .opacity(stage.detailsVisible ? 1 : 0)
    }
}

/// Flashing neon INSERT COIN, like an arcade attract screen.
struct InsertCoin: View {
    let lit: Bool
    let bezel: BezelColors
    let panelWidth: CGFloat

    var body: some View {
        let size = min(max(panelWidth * 0.085, 34), 110)
        Text("INSERT COIN")
            .font(.system(size: size, weight: .black, design: .rounded))
            .tracking(size * 0.12)
            // Neon: a bright core with layered glows. Unlit, the tube stays faintly visible, like glass without gas.
            .foregroundStyle(lit ? bezel.core : bezel.glow.opacity(0.13))
            .shadow(color: bezel.glow.opacity(lit ? 1 : 0), radius: size * 0.08)
            .shadow(color: bezel.glow.opacity(lit ? 0.9 : 0), radius: size * 0.25)
            .shadow(color: bezel.glow.opacity(lit ? 0.6 : 0), radius: size * 0.6)
            .scaleEffect(lit ? 1 : 0.985)
            .animation(.easeOut(duration: 0.05), value: lit)
    }
}

/// A full-screen rectangle with a rounded opening, for even-odd filling.
struct BlackoutWithOpening: Shape {
    let opening: CGRect
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        // Oversized so no edge ever shows, even mid-animation.
        path.addRect(rect.insetBy(dx: -40, dy: -40))
        path.addRoundedRect(in: opening, cornerSize: CGSize(width: cornerRadius, height: cornerRadius), style: .continuous)
        return path
    }
}

/// The panel outline as one continuous line starting at the top-left corner, so it can draw out from the logo.
struct PanelOutline: Shape {
    let panel: CGRect
    let cornerRadius: CGFloat
    let clockwise: Bool

    func path(in _: CGRect) -> Path {
        let r = min(cornerRadius, panel.width / 2, panel.height / 2)
        let minX = panel.minX, maxX = panel.maxX, minY = panel.minY, maxY = panel.maxY
        var path = Path()
        if clockwise {
            path.move(to: CGPoint(x: minX + r, y: minY))
            path.addLine(to: CGPoint(x: maxX - r, y: minY))
            path.addArc(tangent1End: CGPoint(x: maxX, y: minY), tangent2End: CGPoint(x: maxX, y: minY + r), radius: r)
            path.addLine(to: CGPoint(x: maxX, y: maxY - r))
            path.addArc(tangent1End: CGPoint(x: maxX, y: maxY), tangent2End: CGPoint(x: maxX - r, y: maxY), radius: r)
            path.addLine(to: CGPoint(x: minX + r, y: maxY))
        } else {
            path.move(to: CGPoint(x: minX + r, y: minY))
            path.addArc(tangent1End: CGPoint(x: minX, y: minY), tangent2End: CGPoint(x: minX, y: minY + r), radius: r)
            path.addLine(to: CGPoint(x: minX, y: maxY - r))
            path.addArc(tangent1End: CGPoint(x: minX, y: maxY), tangent2End: CGPoint(x: minX + r, y: maxY), radius: r)
            path.addLine(to: CGPoint(x: maxX - r, y: maxY))
            path.addArc(tangent1End: CGPoint(x: maxX, y: maxY), tangent2End: CGPoint(x: maxX, y: maxY - r), radius: r)
            path.addLine(to: CGPoint(x: maxX, y: minY + r))
            path.addArc(tangent1End: CGPoint(x: maxX, y: minY), tangent2End: CGPoint(x: maxX - r, y: minY), radius: r)
        }
        return path
    }
}

/// The glowing bezel: a double outline drawing out from the top-left corner in both directions until the lines meet,
/// then a light that travels around it.
struct ArcBorder: View {
    let panel: CGRect
    let cornerRadius: CGFloat
    let progress: CGFloat
    let showsDetails: Bool
    let bezel: BezelColors

    /// Space between the two outlines.
    static let gap: CGFloat = 9

    private var outer: CGRect { panel.insetBy(dx: -Self.gap, dy: -Self.gap) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Wide soft bloom over both lines, a tighter glow, then the bright cores.
            lines(panel, radius: cornerRadius, width: 14, color: bezel.glow.opacity(0.2)).blur(radius: 16)
            lines(outer, radius: cornerRadius + Self.gap, width: 12, color: bezel.glow.opacity(0.12)).blur(radius: 18)
            lines(panel, radius: cornerRadius, width: 5, color: bezel.glow.opacity(0.7)).blur(radius: 4)
            lines(outer, radius: cornerRadius + Self.gap, width: 4, color: bezel.glow.opacity(0.55)).blur(radius: 3)
            lines(panel, radius: cornerRadius, width: 2, color: bezel.core)
            lines(outer, radius: cornerRadius + Self.gap, width: 1.5, color: bezel.core.opacity(0.85))

            // Bright heads on the drawing lines.
            if progress > 0, progress < 1 {
                ZStack {
                    heads(panel, radius: cornerRadius)
                    heads(outer, radius: cornerRadius + Self.gap)
                }
                .blur(radius: 1.5)
            }

            if showsDetails {
                TravellingLight(panel: panel, cornerRadius: cornerRadius, bezel: bezel)
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
    }

    private func lines(_ rect: CGRect, radius: CGFloat, width: CGFloat, color: Color) -> some View {
        ZStack {
            PanelOutline(panel: rect, cornerRadius: radius, clockwise: true)
                .trim(from: 0, to: progress)
                .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            PanelOutline(panel: rect, cornerRadius: radius, clockwise: false)
                .trim(from: 0, to: progress)
                .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
    }

    private func heads(_ rect: CGRect, radius: CGFloat) -> some View {
        let from = max(0, progress - 0.025)
        return ZStack {
            PanelOutline(panel: rect, cornerRadius: radius, clockwise: true)
                .trim(from: from, to: progress)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
            PanelOutline(panel: rect, cornerRadius: radius, clockwise: false)
                .trim(from: from, to: progress)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
        }
        .shadow(color: bezel.glow, radius: 10)
    }
}

/// A short bright segment gliding around the border while the game plays.
private struct TravellingLight: View {
    let panel: CGRect
    let cornerRadius: CGFloat
    let bezel: BezelColors
    @State private var position: CGFloat = 0

    var body: some View {
        let length: CGFloat = 0.06
        ZStack {
            segment(from: position, to: min(1, position + length))
            // The part that wraps past the start.
            if position + length > 1 {
                segment(from: 0, to: position + length - 1)
            }
        }
        .shadow(color: bezel.glow, radius: 8)
        .onAppear {
            withAnimation(.linear(duration: 7).repeatForever(autoreverses: false)) { position = 1 }
        }
    }

    private func segment(from: CGFloat, to: CGFloat) -> some View {
        Path(roundedRect: panel, cornerRadius: cornerRadius, style: .continuous)
            .trim(from: from, to: to)
            .stroke(bezel.core.opacity(0.9), style: StrokeStyle(lineWidth: 3, lineCap: .round))
    }
}

/// Shown in the panel while the game starts.
private struct LoadingPulse: View {
    let bezel: BezelColors
    @State private var bright = false

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 8) {
                ForEach(0..<3) { index in
                    Circle()
                        .fill(bezel.glow)
                        .frame(width: 8, height: 8)
                        .opacity(bright ? 1 : 0.25)
                        .animation(.easeInOut(duration: 0.6).repeatForever().delay(Double(index) * 0.2), value: bright)
                }
            }
            Text("LOADING")
                .font(ConsoleTheme.label(13))
                .tracking(4)
                .foregroundStyle(bezel.glow.opacity(0.8))
        }
        .shadow(color: bezel.glow.opacity(0.7), radius: 8)
        .onAppear { bright = true }
    }
}
