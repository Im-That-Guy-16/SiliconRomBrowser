import AppKit
import SwiftUI

/// The platform chooser: logo rail on the left; the platform's logo, facts, description and games; hardware and artwork on the right.
struct SystemCarouselView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var input: ConsoleInput
    let systems: [ConsoleSystem]
    let index: Int
    let select: (Int) -> Void
    let enter: () -> Void
    let openMenu: () -> Void
    @State private var scrollMonitor: Any?
    @State private var direction: Edge = .bottom

    private final class ScrollAccumulator {
        var value: CGFloat = 0
    }

    private var system: ConsoleSystem { systems[index] }

    var body: some View {
        HStack(spacing: 0) {
            rail

            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    SystemArtwork(system: system, size: proxy.size)
                        .id("art-\(system.id)")
                        .transition(.opacity)

                    SystemHardware(system: system, size: proxy.size)
                        .id("hardware-\(system.id)")
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))

                    let leading = max(40, proxy.size.width * 0.06)
                    let columnWidth = max(280, min(640, proxy.size.width * 0.5 - leading))
                    SystemDetails(system: system, width: columnWidth, enter: enter, openMenu: openMenu)
                        .id("details-\(system.id)")
                        .transition(.push(from: direction))
                        .padding(.leading, leading)
                        .frame(width: leading + columnWidth, alignment: .leading)
                        .frame(maxHeight: .infinity, alignment: .leading)

                    statusCorner
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.top, 20)
                        .padding(.trailing, 28)
                }
                .clipped()
                .contentShape(Rectangle())
                .onTapGesture(count: 2, perform: enter)
            }
        }
        .onChange(of: index) { old, new in
            direction = new > old ? .bottom : .top
        }
        .onAppear(perform: installScrollMonitor)
        .onDisappear(perform: removeScrollMonitor)
    }

    private var rail: some View {
        VStack(spacing: 0) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(ConsoleTheme.secondaryText)
                .padding(.top, 44)

            Spacer(minLength: 20)

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 2) {
                        ForEach(Array(systems.enumerated()), id: \.element.id) { offset, item in
                            RailEntry(system: item, isSelected: offset == index)
                                .contentShape(Rectangle())
                                .id(offset)
                                .onTapGesture { select(offset) }
                                .help(item.name)
                        }
                    }
                    .padding(.vertical, 8)
                }
                .onChange(of: index) { _, value in
                    withAnimation { proxy.scrollTo(value, anchor: .center) }
                }
                .onAppear {
                    proxy.scrollTo(index, anchor: .center)
                }
            }

            Spacer(minLength: 20)

            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.system(size: 13))
                    .foregroundStyle(ConsoleTheme.tertiaryText)
            }
            .buttonStyle(.plain)
            .help("Settings")
            .padding(.bottom, 22)
        }
        .frame(width: RailEntry.width)
    }

    @ViewBuilder
    private var statusCorner: some View {
        if let progress = store.scrapeProgress {
            Text("SCRAPING \(progress.completed)/\(progress.total)")
                .font(ConsoleTheme.label(11))
                .foregroundStyle(ConsoleTheme.secondaryText)
        } else if store.isScanning {
            Text("SCANNING…")
                .font(ConsoleTheme.label(11))
                .foregroundStyle(ConsoleTheme.secondaryText)
        } else if let last = store.games.filter({ $0.userData.lastPlayed != nil }).max(by: { ($0.userData.lastPlayed ?? .distantPast) < ($1.userData.lastPlayed ?? .distantPast) }) {
            Text(last.displayTitle)
                .font(ConsoleTheme.label(11))
                .foregroundStyle(ConsoleTheme.tertiaryText)
                .lineLimit(1)
                .help("Last played")
        }
    }

    /// Two-finger scrolling steps through platforms. Goes through ConsoleInput so it always acts on the current platform.
    private func installScrollMonitor() {
        removeScrollMonitor()
        let input = input
        let accumulator = ScrollAccumulator()
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard event.window?.attachedSheet == nil else { return event }
            if event.momentumPhase != [] {
                return event
            }
            accumulator.value += event.scrollingDeltaY
            let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 40 : 1
            if abs(accumulator.value) >= threshold {
                input.send(accumulator.value > 0 ? .up : .down)
                accumulator.value = 0
            }
            if event.phase == .ended {
                accumulator.value = 0
            }
            return event
        }
    }

    private func removeScrollMonitor() {
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
        }
        scrollMonitor = nil
    }
}

/// One platform in the rail: its logo (custom, ScreenScraper monochrome, or colour wheel), else its short name.
private struct RailEntry: View {
    static let width: CGFloat = 124

    @EnvironmentObject private var store: LibraryStore
    let system: ConsoleSystem
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(isSelected ? ConsoleTheme.accent : .clear)
                .frame(width: 3, height: 30)

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Unselected logos stay in colour, just quieter.
                .opacity(isSelected ? 1 : 0.62)
                .scaleEffect(isSelected ? 1.1 : 1)
        }
        .frame(width: Self.width, height: 50)
        .animation(.easeOut(duration: 0.18), value: isSelected)
    }

    @ViewBuilder
    private var content: some View {
        if let platform = system.platform {
            LogoImage(url: store.platformLogo(for: platform)?.url, maxWidth: 92, maxHeight: 34, maxPixel: 320) {
                Text(platform.shortName.uppercased())
                    .font(ConsoleTheme.display(20))
                    .foregroundStyle(ConsoleTheme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, 12)
            }
        } else {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                Text(system.name.uppercased())
                    .font(ConsoleTheme.label(9.5))
                    .lineLimit(1)
            }
            .foregroundStyle(ConsoleTheme.text)
        }
    }

    private var symbol: String {
        switch system.kind {
        case .favorites: "star.fill"
        case .recentlyPlayed: "clock.fill"
        default: "square.grid.2x2.fill"
        }
    }
}

/// Left column: platform logo, facts, description, a shelf of its games and the controls.
private struct SystemDetails: View {
    @EnvironmentObject private var store: LibraryStore
    let system: ConsoleSystem
    let width: CGFloat
    let enter: () -> Void
    let openMenu: () -> Void

    var body: some View {
        let info = system.platform.flatMap { store.platformInfo[$0.id] }
        let games = SystemGames.games(in: system, store: store)

        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 40)

            Text(subtitle(info).uppercased())
                .font(ConsoleTheme.label(13, weight: .medium))
                .foregroundStyle(ConsoleTheme.secondaryText)
                .lineLimit(1)
                .padding(.bottom, 14)

            title
                .onTapGesture(perform: enter)

            countLine(games)
                .padding(.top, 18)

            facts(info, games: games)
                .padding(.top, 22)

            Text(description(info))
                .font(.system(size: 13))
                .lineSpacing(3)
                .foregroundStyle(ConsoleTheme.secondaryText)
                .lineLimit(4)
                .frame(maxWidth: 520, alignment: .leading)
                .padding(.top, 22)

            GameShelf(games: SystemGames.shelf(from: games, system: system), width: width, open: { game in
                store.selectedGameID = game.id
                enter()
            })
            .padding(.top, 28)

            ConsoleHintBar(hints: [.key("TAB", "Menu", .menu), .key("⏎", "Select", .select), .key("R", "Random", .random), .key("↑↓", "Choose", .up)])
                .padding(.top, 26)

            Spacer(minLength: 40)
        }
        .frame(maxHeight: .infinity, alignment: .leading)
        .task(id: system.id) {
            // Fetch platform info the first time a platform is shown.
            guard let platform = system.platform, store.platformInfo[platform.id]?.isOutdated ?? true else { return }
            if store.hasScreenScraperAccount || platform.wikipediaTitle != nil {
                store.fetchPlatformInfo(platform)
            }
        }
    }

    /// The platform's own logo, big; collections and platforms without one get the name in display type.
    @ViewBuilder
    private var title: some View {
        let fallback = Text(system.name.uppercased())
            .font(ConsoleTheme.display(96))
            .foregroundStyle(ConsoleTheme.text)
            .lineLimit(2)
            .minimumScaleFactor(0.45)
            .shadow(color: .black.opacity(0.6), radius: 18)

        if let platform = system.platform, let logo = store.platformLogo(for: platform)?.url {
            LogoImage(url: logo, maxWidth: min(width, 560), maxHeight: 150, alignment: .leading, maxPixel: 1400) {
                fallback
            }
            .shadow(color: .black.opacity(0.5), radius: 24, y: 10)
        } else {
            fallback
        }
    }

    private func countLine(_ games: [LibraryGame]) -> some View {
        let favorites = games.filter(\.userData.isFavorite).count
        var parts = ["\(games.count) GAME\(games.count == 1 ? "" : "S")"]
        if favorites > 0 { parts.append("\(favorites) FAVORITE\(favorites == 1 ? "" : "S")") }
        if system.platform == nil {
            let platforms = Set(games.map(\.platformID)).count
            if platforms > 1 { parts.append("\(platforms) PLATFORMS") }
        }
        return Text(parts.joined(separator: "  ·  "))
            .font(ConsoleTheme.label(19))
            .foregroundStyle(ConsoleTheme.accent)
    }

    /// Hardware facts from ScreenScraper plus what you've done with it.
    private func facts(_ info: PlatformInfo?, games: [LibraryGame]) -> some View {
        var items: [(String, String)] = []
        if let company = info?.company?.trimmed.nilIfEmpty { items.append(("MAKER", company)) }
        if let years = info?.yearsText { items.append(("YEARS", years)) }
        if let media = info?.mediaType?.trimmed.nilIfEmpty { items.append(("MEDIA", media)) }
        let playTime = games.reduce(0) { $0 + $1.userData.playTimeSeconds }
        if playTime >= 60 { items.append(("PLAYED", FeaturedGamePanel.formatDuration(playTime))) }
        if let last = games.filter({ $0.userData.lastPlayed != nil }).max(by: { ($0.userData.lastPlayed ?? .distantPast) < ($1.userData.lastPlayed ?? .distantPast) }) {
            items.append(("LAST PLAYED", last.displayTitle))
        }
        if items.isEmpty, let platform = system.platform {
            let missing = store.missingFolders[platform.id] ?? []
            items.append(("FOLDERS", missing.isEmpty ? "\(platform.folders.count)" : "\(missing.count) offline"))
        }

        return HStack(alignment: .top, spacing: 30) {
            ForEach(items.prefix(5), id: \.0) { label, value in
                VStack(alignment: .leading, spacing: 5) {
                    Text(label)
                        .font(ConsoleTheme.label(10))
                        .foregroundStyle(ConsoleTheme.tertiaryText)
                    Text(value)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(ConsoleTheme.text)
                        .lineLimit(1)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: width, alignment: .leading)
    }

    private func subtitle(_ info: PlatformInfo?) -> String {
        switch system.kind {
        case let .platform(platform):
            let parts = [info?.startYear, info?.type ?? kindLabel(platform)].compactMap { $0?.trimmed.nilIfEmpty }
            return parts.joined(separator: "  ·  ")
        case .allGames, .favorites, .recentlyPlayed: return "Collection"
        }
    }

    private func kindLabel(_ platform: Platform) -> String {
        switch platform.kind {
        case .emulated: "Emulated"
        case .macApps: "Computer"
        case .commands: "Game Collection"
        }
    }

    private func description(_ info: PlatformInfo?) -> String {
        switch system.kind {
        case .platform:
            return info?.summary ?? "Press Tab for the menu to edit this platform or fetch its info."
        case .allGames:
            return "Every game from every platform in one list."
        case .favorites:
            return "The games you've starred. Press F on any game to add it here."
        case .recentlyPlayed:
            return "Pick up where you left off."
        }
    }
}

enum SystemGames {
    @MainActor
    static func games(in system: ConsoleSystem, store: LibraryStore) -> [LibraryGame] {
        switch system.kind {
        case let .platform(platform): store.games.filter { $0.platformID == platform.id }
        case .allGames: store.games
        case .favorites: store.games.filter(\.userData.isFavorite)
        case .recentlyPlayed: store.games.filter { $0.userData.lastPlayed != nil }
        }
    }

    /// Recently played first, then favorites, then the rest in a stable per-platform shuffle. Only games with a cover.
    static func shelf(from games: [LibraryGame], system: ConsoleSystem, limit: Int = 12) -> [LibraryGame] {
        let withCovers = games.filter { $0.coverImageURL != nil }
        let played = withCovers.filter { $0.userData.lastPlayed != nil }
            .sorted { ($0.userData.lastPlayed ?? .distantPast) > ($1.userData.lastPlayed ?? .distantPast) }
        let favorites = withCovers.filter { $0.userData.isFavorite && $0.userData.lastPlayed == nil }
        let seed = system.id.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        let rest = withCovers.filter { !$0.userData.isFavorite && $0.userData.lastPlayed == nil }
            .sorted { stableHash($0.id, seed) < stableHash($1.id, seed) }
        return Array((played + favorites + rest).prefix(limit))
    }

    private static func stableHash(_ text: String, _ seed: Int) -> Int {
        text.unicodeScalars.reduce(seed) { ($0 &* 31 &+ Int($1.value)) & 0x7FFF_FFFF }
    }
}

/// A row of box art on a shared baseline; as many as fit the column.
private struct GameShelf: View {
    let games: [LibraryGame]
    let width: CGFloat
    let open: (LibraryGame) -> Void
    @State private var hovered: String?

    var body: some View {
        if !games.isEmpty {
            let height: CGFloat = 132
            let spacing: CGFloat = 12
            // Covers are at most 0.9 × height wide, so this many always fit.
            let count = max(1, min(games.count, Int((width + spacing) / (height * 0.9 + spacing))))

            HStack(alignment: .bottom, spacing: spacing) {
                ForEach(games.prefix(count)) { game in
                    GameCover(
                        game: game,
                        maxWidth: height * 0.9,
                        maxHeight: height,
                        alignment: .bottom,
                        reservesBox: false,
                        style: ArtworkStyle(cornerRadius: 3, borderOpacity: hovered == game.id ? 0.9 : 0.1, shadowRadius: 12, shadowY: 6, shadowOpacity: 0.6)
                    )
                    .scaleEffect(hovered == game.id ? 1.05 : 1, anchor: .bottom)
                    .onHover { hovered = $0 ? game.id : (hovered == game.id ? nil : hovered) }
                    .onTapGesture { open(game) }
                    .help(game.displayTitle)
                }
            }
            .frame(width: width, height: height, alignment: .bottomLeading)
            .clipped()
            .animation(.easeOut(duration: 0.15), value: hovered)
        }
    }
}

/// The console itself, big on the right over the fanart. Platforms without a photo show a fan of their box art.
private struct SystemHardware: View {
    @EnvironmentObject private var store: LibraryStore
    let system: ConsoleSystem
    let size: CGSize

    var body: some View {
        let info = system.platform.flatMap { store.platformInfo[$0.id] }
        let side = min(size.width * 0.34, size.height * 0.52)

        Group {
            if let photo = info?.photoURL ?? info?.illustrationURL {
                ArtworkImage(url: photo, contentMode: .fit, maxPixel: 1400) { EmptyView() }
                    .frame(width: side, height: side)
                    .shadow(color: .black.opacity(0.75), radius: 40, y: 24)
                    .overlay(alignment: .bottomTrailing) {
                        if let controller = info?.controllerURL, info?.photoURL != nil {
                            ArtworkImage(url: controller, contentMode: .fit, maxPixel: 700) { EmptyView() }
                                .frame(width: side * 0.42, height: side * 0.42)
                                .shadow(color: .black.opacity(0.8), radius: 20, y: 10)
                                .offset(x: side * 0.04, y: side * 0.2)
                        }
                    }
            } else {
                coverFan(side: side)
            }
        }
        .frame(width: size.width * 0.42, height: size.height, alignment: .center)
        .padding(.trailing, size.width * 0.03)
        .frame(width: size.width, height: size.height, alignment: .trailing)
        .allowsHitTesting(false)
    }

    private func coverFan(side: CGFloat) -> some View {
        let covers = Array(SystemGames.shelf(from: SystemGames.games(in: system, store: store), system: system, limit: 3))
        let angles: [Double] = covers.count == 3 ? [-9, 0, 9] : covers.count == 2 ? [-6, 6] : [0]
        return ZStack {
            ForEach(Array(covers.enumerated()), id: \.element.id) { offset, game in
                let middle = Double(covers.count - 1) / 2
                GameCover(
                    game: game,
                    maxWidth: side * 0.55,
                    maxHeight: side * 0.72,
                    alignment: .bottom,
                    reservesBox: false,
                    style: ArtworkStyle(cornerRadius: 4, borderOpacity: 0.1, shadowRadius: 30, shadowY: 16, shadowOpacity: 0.8)
                )
                .rotationEffect(.degrees(angles[offset]), anchor: .bottom)
                .offset(x: CGFloat(Double(offset) - middle) * side * 0.26, y: abs(Double(offset) - middle) * side * 0.04)
                .zIndex(offset == covers.count / 2 ? 1 : 0)
            }
        }
    }
}

/// Big artwork on the right that fades into the black background.
private struct SystemArtwork: View {
    @EnvironmentObject private var store: LibraryStore
    let system: ConsoleSystem
    let size: CGSize

    var body: some View {
        ArtworkImage(url: artworkURL, contentMode: .fill, maxPixel: 2400) { Color.clear }
            .frame(width: size.width * 0.72, height: size.height)
            .clipped()
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.55), location: 0.35),
                        .init(color: .black, location: 0.7)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            // Darken as well as fade: pale artwork would otherwise glare next to the text. Blending is in linear light, hence the strong values.
            .overlay(ConsoleTheme.background.opacity(0.55))
            .overlay(
                LinearGradient(colors: [.clear, ConsoleTheme.background.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            )
            .frame(width: size.width, height: size.height, alignment: .trailing)
            .allowsHitTesting(false)
    }

    /// Platform fanart first, then the background of a game in the collection so every screen has art.
    private var artworkURL: URL? {
        if let platform = system.platform, let art = store.platformBackgroundURL(for: platform) {
            return art
        }
        let games: [LibraryGame]
        switch system.kind {
        case let .platform(platform): games = store.games.filter { $0.platformID == platform.id }
        case .allGames: games = store.games
        case .favorites: games = store.games.filter(\.userData.isFavorite)
        case .recentlyPlayed: games = store.games.filter { $0.userData.lastPlayed != nil }.sorted { ($0.userData.lastPlayed ?? .distantPast) > ($1.userData.lastPlayed ?? .distantPast) }
        }
        // Stable per system, so the art doesn't change every redraw.
        let withArt = games.filter { $0.heroImageURL != nil }
        guard !withArt.isEmpty else { return nil }
        let seed = system.id.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        let pick = system.kind == .recentlyPlayed ? 0 : seed % withArt.count
        return withArt[pick].heroImageURL
    }
}
