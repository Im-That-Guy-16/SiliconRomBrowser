import SwiftUI
import UniformTypeIdentifiers

/// The game screen: a dot per game down the left edge, and the selected game filling the rest of the screen with its
/// faded fanart, logo, details, video snap and box art.
struct GameListScreen: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var launcher: GameLauncher
    @EnvironmentObject private var router: SheetRouter
    @EnvironmentObject private var input: ConsoleInput
    @EnvironmentObject private var menu: ConsoleMenuState
    let system: ConsoleSystem
    let back: () -> Void
    let switchSystem: (Int) -> Void
    let openMenu: (LibraryGame) -> Void
    @State private var isSearching = false
    @State private var isDropTargeted = false
    @State private var direction: Edge = .bottom
    @FocusState private var searchFocused: Bool

    private var games: [LibraryGame] { store.visibleGames }

    private var selectedIndex: Int? {
        games.firstIndex { $0.id == store.selectedGameID }
    }

    private var selectedGame: LibraryGame? {
        selectedIndex.map { games[$0] } ?? games.first
    }

    var body: some View {
        ZStack(alignment: .leading) {
            // The fanart runs under the dots too, so the whole screen belongs to the game.
            GeometryReader { proxy in
                if let game = selectedGame {
                    GameBackdrop(game: game, size: proxy.size)
                        .id("backdrop-\(game.id)")
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.4), value: selectedGame?.id)

            HStack(spacing: 0) {
                GameDotRail(
                    games: games,
                    selectedIndex: selectedIndex ?? 0,
                    select: { index in store.selectedGameID = games[index].id }
                )
                .frame(width: GameDotRail.width)

                GeometryReader { proxy in
                    ZStack(alignment: .topLeading) {
                        if let game = selectedGame {
                            GameShowcase(game: game, system: system, size: proxy.size, play: { store.play(game) })
                                .id("showcase-\(game.id)")
                                .transition(.push(from: direction))
                                .contextMenu { GameContextMenu(game: game) }
                        } else {
                            emptyState
                        }

                        topBar
                            .frame(width: proxy.size.width)

                        hints
                            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottomTrailing)
                    }
                    .clipped()
                    .animation(.easeInOut(duration: 0.28), value: selectedGame?.id)
                }
            }
        }
        .onChange(of: selectedIndex) { old, new in
            direction = (new ?? 0) >= (old ?? 0) ? .bottom : .top
        }
        .onReceive(input.gameListActions) { action in
            // The root screen only forwards actions when no menu or sheet is open.
            guard !searchFocused else { return }
            handle(action)
        }
        .onAppear {
            if selectedIndex == nil {
                store.selectedGameID = games.first?.id
            }
        }
        .background(
            // ⌘F searches the list.
            Button("") { startSearch() }
                .keyboardShortcut("f", modifiers: .command)
                .hidden()
        )
        // Drop game files or apps onto the screen to add them to this platform.
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard let platform = system.platform, platform.kind != .commands else { return false }
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in store.linkPaths([url], to: platform.id) }
                }
            }
            return true
        }
        .overlay {
            if isDropTargeted, let platform = system.platform, platform.kind != .commands {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(ConsoleTheme.accent, style: StrokeStyle(lineWidth: 3, dash: [10]))
                    .overlay(
                        Text("ADD TO \(platform.name.uppercased())")
                            .font(ConsoleTheme.display(34))
                            .foregroundStyle(ConsoleTheme.text)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 12)
                            .background(ConsoleTheme.panel, in: Capsule())
                    )
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Chrome

    private var topBar: some View {
        HStack(spacing: 14) {
            Button(action: back) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(ConsoleTheme.secondaryText)
            }
            .buttonStyle(.plain)
            .help("Back to platforms (Esc)")

            Text(system.name.uppercased())
                .font(ConsoleTheme.display(22))
                .foregroundStyle(ConsoleTheme.secondaryText)
                .lineLimit(1)

            if isSearching {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(ConsoleTheme.secondaryText)
                    TextField("Search", text: $store.searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(ConsoleTheme.text)
                        .frame(width: 220)
                        .focused($searchFocused)
                        .onSubmit(endSearch)
                        .onKeyPress(.escape) {
                            store.searchText = ""
                            endSearch()
                            return .handled
                        }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.45), in: Capsule())
            }

            Spacer()

            if let progress = store.scrapeProgress {
                Text("SCRAPING \(progress.completed)/\(progress.total)")
                    .font(ConsoleTheme.label(11))
                    .foregroundStyle(ConsoleTheme.secondaryText)
            }

            if !games.isEmpty {
                Text("\((selectedIndex ?? 0) + 1) / \(games.count)")
                    .font(ConsoleTheme.label(12))
                    .monospacedDigit()
                    .foregroundStyle(ConsoleTheme.tertiaryText)
            }

            Button(action: startSearch) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(ConsoleTheme.tertiaryText)
            }
            .buttonStyle(.plain)
            .help("Search (⌘F)")

            if let game = selectedGame {
                Button {
                    openMenu(game)
                } label: {
                    Image(systemName: "line.3.horizontal.circle")
                        .font(.system(size: 18))
                        .foregroundStyle(ConsoleTheme.tertiaryText)
                }
                .buttonStyle(.plain)
                .help("Menu (Tab)")
            }
        }
        .padding(.leading, 24)
        .padding(.trailing, 28)
        .padding(.top, 30)
    }

    private var hints: some View {
        ConsoleHintBar(hints: [
            .key("TAB", "Menu", .menu),
            .key("⏎", "Play", .select),
            .key("⎋", "Back", .back),
            .key("←→", "System", .up),
            .key("F", "Favorite", .favorite),
            .key("I", "Details", .details),
            .key("R", "Random", .random),
            .key("[ ]", "Letter", .previousLetter)
        ])
        .padding(.horizontal, 28)
        .padding(.bottom, 18)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(store.searchText.isEmpty ? "NO GAMES HERE YET" : "NO GAMES MATCH “\(store.searchText.uppercased())”")
                .font(ConsoleTheme.display(40))
                .foregroundStyle(ConsoleTheme.secondaryText)
            if let platform = system.platform, store.searchText.isEmpty {
                let missing = store.missingFolders[platform.id] ?? []
                if !missing.isEmpty {
                    Text("Offline: \(missing.joined(separator: ", "))")
                        .font(.callout)
                        .foregroundStyle(ConsoleTheme.accent)
                }
                HStack {
                    Button("Add Game…") { router.sheet = .addGame(platform) }
                        .buttonStyle(.borderedProminent)
                        .tint(ConsoleTheme.accent)
                    Button("Edit \(platform.name)…") { router.sheet = .editPlatform(platform) }
                        .buttonStyle(.bordered)
                }
            }
        }
        .padding(.leading, 60)
        .padding(.top, 140)
    }

    // MARK: - Input

    private func handle(_ action: ConsoleAction) {
        switch action {
        case .up: move(by: -1)
        case .down: move(by: 1)
        case .pageUp: move(by: -10)
        case .pageDown: move(by: 10)
        case .left: switchSystem(-1)
        case .right: switchSystem(1)
        case .select:
            if let game = selectedGame, !launcher.isRunning(game.id) {
                store.play(game)
            }
        case .back:
            if !store.searchText.isEmpty {
                store.searchText = ""
                isSearching = false
            } else {
                back()
            }
        case .favorite:
            if let game = selectedGame { store.toggleFavorite(game) }
        case .details:
            if let game = selectedGame { router.sheet = .gameDetails(game.id) }
        case .menu:
            if let game = selectedGame { openMenu(game) }
        case .random:
            guard !games.isEmpty else { return }
            store.selectedGameID = games.randomElement()?.id
        case .previousLetter:
            jumpLetter(forward: false)
        case .nextLetter:
            jumpLetter(forward: true)
        case .toggleFullScreen:
            break
        }
    }

    /// L2/R2 (or [ and ]) jump to the first game of the previous or next starting letter.
    private func jumpLetter(forward: Bool) {
        let titles = games.map(\.displayTitle)
        guard let index = GameListNavigation.letterJump(titles: titles, from: selectedIndex ?? 0, forward: forward) else { return }
        store.selectedGameID = games[index].id
    }

    private func move(by offset: Int) {
        guard !games.isEmpty else { return }
        let current = selectedIndex ?? 0
        let next = min(max(current + offset, 0), games.count - 1)
        // Wrap only when stepping one past either end, like a console list.
        if abs(offset) == 1, current + offset < 0 {
            store.selectedGameID = games[games.count - 1].id
        } else if abs(offset) == 1, current + offset >= games.count {
            store.selectedGameID = games[0].id
        } else {
            store.selectedGameID = games[next].id
        }
    }

    private func startSearch() {
        isSearching = true
        DispatchQueue.main.async { searchFocused = true }
    }

    private func endSearch() {
        searchFocused = false
        if store.searchText.isEmpty {
            isSearching = false
        }
        if selectedIndex == nil {
            store.selectedGameID = games.first?.id
        }
    }
}

/// One dot per game, spread down the full height. Long lists show a window of dots around the selection.
struct GameDotRail: View {
    static let width: CGFloat = 60
    static let minimumSpacing: CGFloat = 9
    static let maximumSpacing: CGFloat = 90

    let games: [LibraryGame]
    let selectedIndex: Int
    let select: (Int) -> Void

    var body: some View {
        GeometryReader { proxy in
            // Leave room for the top bar and hint bar; everything else is dots.
            let available = max(proxy.size.height - 130, 60)
            let layout = GameDotRail.layout(count: games.count, selectedIndex: selectedIndex, availableHeight: available)

            VStack(spacing: 0) {
                ForEach(layout.range, id: \.self) { index in
                    let game = games[index]
                    let isSelected = index == selectedIndex
                    // Dots near either end of a trimmed window fade out, hinting there's more.
                    let edgeFade = layout.isTrimmed ? GameDotRail.edgeOpacity(index: index, range: layout.range) : 1

                    Circle()
                        .fill(dotColor(game, isSelected: isSelected))
                        .frame(width: isSelected ? 10 : 6, height: isSelected ? 10 : 6)
                        .shadow(color: .black.opacity(0.9), radius: 3)
                        .overlay {
                            if isSelected {
                                Circle().strokeBorder(ConsoleTheme.accent, lineWidth: 2).frame(width: 18, height: 18)
                            }
                        }
                        .frame(width: GameDotRail.width, height: layout.spacing)
                        .opacity(edgeFade)
                        .contentShape(Rectangle())
                        .onTapGesture { select(index) }
                        .help(game.displayTitle)
                }
            }
            .frame(width: GameDotRail.width, height: proxy.size.height)
            .animation(.easeOut(duration: 0.18), value: selectedIndex)
        }
    }

    private func dotColor(_ game: LibraryGame, isSelected: Bool) -> Color {
        if isSelected { return .white }
        if !game.isAvailable { return .white.opacity(0.22) }
        return game.userData.isFavorite ? ConsoleTheme.accent.opacity(0.9) : .white.opacity(0.45)
    }

    struct Layout: Equatable {
        let range: Range<Int>
        let spacing: CGFloat
        let isTrimmed: Bool
    }

    /// Spreads every dot over the height when they fit; otherwise shows as many as fit, centred on the selection.
    static func layout(count: Int, selectedIndex: Int, availableHeight: CGFloat) -> Layout {
        guard count > 0 else { return Layout(range: 0..<0, spacing: minimumSpacing, isTrimmed: false) }
        let fitting = availableHeight / CGFloat(count)
        if fitting >= minimumSpacing {
            return Layout(range: 0..<count, spacing: min(fitting, maximumSpacing), isTrimmed: false)
        }
        let visible = max(Int(availableHeight / minimumSpacing), 1)
        let selected = min(max(selectedIndex, 0), count - 1)
        let start = min(max(selected - visible / 2, 0), count - visible)
        return Layout(range: start..<(start + visible), spacing: minimumSpacing, isTrimmed: true)
    }

    static func edgeOpacity(index: Int, range: Range<Int>) -> Double {
        let fromEdge = min(index - range.lowerBound, range.upperBound - 1 - index)
        return fromEdge >= 4 ? 1 : 0.25 + Double(fromEdge) * 0.19
    }
}

/// The selected game's fanart filling the screen and fading into black on the left and bottom.
private struct GameBackdrop: View {
    let game: LibraryGame
    let size: CGSize

    var body: some View {
        ArtworkImage(url: game.heroImageURL, contentMode: .fill, maxPixel: 2400) { Color.clear }
            .frame(width: size.width, height: size.height)
            .clipped()
            // Scrims rather than transparency, so even bright, pale fanart stays dark behind the text and dots.
            .overlay(
                LinearGradient(
                    stops: [
                        // Blending happens in linear light, so these need to be stronger than they look.
                        .init(color: ConsoleTheme.background.opacity(0.95), location: 0),
                        .init(color: ConsoleTheme.background.opacity(0.9), location: 0.45),
                        .init(color: ConsoleTheme.background.opacity(0.72), location: 0.8),
                        .init(color: ConsoleTheme.background.opacity(0.62), location: 1)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .overlay(
                LinearGradient(
                    stops: [
                        .init(color: ConsoleTheme.background.opacity(0.7), location: 0),
                        .init(color: .clear, location: 0.22),
                        .init(color: .clear, location: 0.7),
                        .init(color: ConsoleTheme.background.opacity(0.9), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .allowsHitTesting(false)
    }
}

/// Logo, details and actions on the left; video snap (over its screenshot) with the box art on the right.
private struct GameShowcase: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var launcher: GameLauncher
    @AppStorage("videoSnapSound") private var videoSound = false
    let game: LibraryGame
    let system: ConsoleSystem
    let size: CGSize
    let play: () -> Void
    @State private var isVideoPlaying = false

    var body: some View {
        let isWide = size.width > 1000
        let infoWidth = isWide ? min(size.width * 0.44, 600) : size.width - 80
        let mediaWidth = isWide ? size.width * 0.42 : 0
        let mediaHeight = min(size.height * 0.5, mediaWidth * 0.85)

        HStack(alignment: .center, spacing: isWide ? size.width * 0.05 : 0) {
            info
                .frame(width: infoWidth, alignment: .leading)

            if isWide {
                media(maxWidth: mediaWidth, maxHeight: mediaHeight)
                    .frame(width: mediaWidth, height: mediaHeight + mediaHeight * 0.18, alignment: .center)
            }
        }
        .padding(.leading, 48)
        .padding(.trailing, 40)
        .frame(width: size.width, height: size.height, alignment: .leading)
    }

    // MARK: Info

    private var info: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(subtitle)
                .font(ConsoleTheme.label(13, weight: .medium))
                .foregroundStyle(ConsoleTheme.secondaryText)
                .lineLimit(1)
                .padding(.bottom, 12)

            LogoImage(url: game.logoImageURL, maxWidth: 520, maxHeight: 170, alignment: .leading, maxPixel: 1200) {
                Text(game.displayTitle.uppercased())
                    .font(ConsoleTheme.display(84))
                    .foregroundStyle(ConsoleTheme.text)
                    .lineLimit(3)
                    .minimumScaleFactor(0.4)
                    .shadow(color: .black.opacity(0.6), radius: 18)
                    .frame(maxWidth: 520, maxHeight: 170, alignment: .bottomLeading)
            }
            .shadow(color: .black.opacity(0.55), radius: 20, y: 8)
            // The launch panel animates the logo from exactly where it's drawn here.
            .background(
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { GameStage.shared.reportLogoFrame(proxy.frame(in: .global), gameID: game.id) }
                        .onChange(of: proxy.frame(in: .global)) { _, frame in GameStage.shared.reportLogoFrame(frame, gameID: game.id) }
                }
            )

            if game.logoImageURL != nil {
                Text(game.displayTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(ConsoleTheme.secondaryText)
                    .lineLimit(1)
                    .padding(.top, 10)
            }

            factsLine
                .padding(.top, 14)

            Text(summary)
                .font(.system(size: 14))
                .lineSpacing(4)
                .foregroundStyle(ConsoleTheme.text.opacity(0.78))
                .lineLimit(6)
                .frame(maxWidth: 540, alignment: .leading)
                .padding(.top, 16)
                .shadow(color: .black.opacity(0.8), radius: 6)

            HStack(spacing: 12) {
                playButton
                if game.userData.isFavorite {
                    Label("FAVORITE", systemImage: "star.fill")
                        .font(ConsoleTheme.label(12))
                        .foregroundStyle(ConsoleTheme.accent)
                }
            }
            .padding(.top, 24)
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if system.platform == nil, let platform = store.platform(id: game.platformID) {
            parts.append(platform.name)
        }
        if let year = game.metadata?.releaseYear { parts.append(year) }
        if let genre = game.metadata?.genres.first { parts.append(genre) }
        return parts.joined(separator: "  ·  ")
    }

    private var factsLine: some View {
        let metadata = game.metadata
        var parts: [String] = []
        if let developer = metadata?.developers.first { parts.append(developer) }
        if let players = metadata?.players {
            // ScreenScraper gives counts ("1-2"); IGDB gives modes ("Single player, Multiplayer").
            let isCount = players.allSatisfy { $0.isNumber || $0 == "-" || $0 == "+" }
            parts.append(isCount ? "\(players) player\(players == "1" ? "" : "s")" : players)
        }
        if let score = metadata?.formattedScore { parts.append("★ \(score)") }
        if game.userData.playTimeSeconds >= 60 { parts.append("Played \(FeaturedGamePanel.formatDuration(game.userData.playTimeSeconds))") }
        if !game.isAvailable { parts.append("Offline") }

        return Text(parts.joined(separator: "   ·   ").uppercased())
            .font(ConsoleTheme.label(12))
            .foregroundStyle(game.isAvailable ? ConsoleTheme.tertiaryText : ConsoleTheme.accent)
            .lineLimit(1)
    }

    private var summary: String {
        if let text = game.metadata?.summary?.trimmed.nilIfEmpty {
            return text
        }
        switch game.lookupState {
        case .noMatch: return "No artwork or details found yet. Open the menu and choose Fix Match to search ScreenScraper or IGDB."
        case .failed: return "Fetching details failed last time. Open the menu and choose Scrape Again."
        default: return store.isScraping ? "Fetching artwork and details…" : "No details yet."
        }
    }

    @ViewBuilder
    private var playButton: some View {
        if launcher.isRunning(game.id) {
            Button {
                launcher.stop(game.id)
            } label: {
                Label("STOP", systemImage: "stop.fill")
                    .font(ConsoleTheme.label(15))
                    .padding(.horizontal, 22)
                    .padding(.vertical, 9)
                    .background(ConsoleTheme.accent.opacity(0.25), in: Capsule())
                    .overlay(Capsule().strokeBorder(ConsoleTheme.accent))
            }
            .buttonStyle(.plain)
            .foregroundStyle(ConsoleTheme.text)
        } else {
            Button(action: play) {
                Label("PLAY", systemImage: "play.fill")
                    .font(ConsoleTheme.label(15))
                    .padding(.horizontal, 26)
                    .padding(.vertical, 9)
                    .background(ConsoleTheme.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .disabled(!game.isAvailable)
        }
    }

    // MARK: Media

    private var screenshotURL: URL? {
        game.metadata?.screenshotImageURLs.first ?? game.heroImageURL
    }

    /// Video snap playing over the screenshot at the picture's own proportions, with the box art on its corner.
    private func media(maxWidth: CGFloat, maxHeight: CGFloat) -> some View {
        FittedArtwork(
            url: screenshotURL,
            maxWidth: maxWidth,
            maxHeight: maxHeight,
            reservesBox: false,
            placeholderAspect: 4 / 3,
            maxPixel: 1600,
            style: ArtworkStyle(cornerRadius: 4, borderOpacity: 0.1, shadowRadius: 30, shadowY: 14, shadowOpacity: 0.7)
        ) {
            ZStack {
                Rectangle().fill(Color.black.opacity(0.6))
                if let appURL = game.appBundleURL {
                    Image(nsImage: ArtworkCache.shared.appIcon(for: appURL))
                        .resizable()
                        .scaledToFit()
                        .padding(40)
                }
            }
        }
        .overlay {
            // Only local snaps play; the screenshot shows until the first frame is ready.
            if let video = game.metadata?.videoURL, video.isFileURL {
                VideoSnapView(url: video, isMuted: !videoSound) { playing in
                    isVideoPlaying = playing
                }
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .background(Color.black.opacity(isVideoPlaying ? 1 : 0), in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .overlay(alignment: .bottomLeading) {
            GeometryReader { frame in
                let side = min(frame.size.height * 0.62, frame.size.width * 0.4)
                GameCover(
                    game: game,
                    maxWidth: side,
                    maxHeight: side,
                    alignment: .bottomLeading,
                    style: ArtworkStyle(cornerRadius: 3, borderOpacity: 0.08, shadowRadius: 16, shadowY: 8, shadowOpacity: 0.8)
                )
                .offset(x: -side * 0.2, y: frame.size.height - side + side * 0.14)
            }
        }
        .onTapGesture(count: 2, perform: play)
    }
}

enum GameListNavigation {
    /// Groups titles by first letter (digits and symbols count as "#") and finds the start of the neighbouring group.
    static func letterJump(titles: [String], from index: Int, forward: Bool) -> Int? {
        guard !titles.isEmpty else { return nil }
        func group(_ title: String) -> String {
            let first = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).trimmed.first
            guard let first, first.isLetter else { return "#" }
            return String(first).uppercased()
        }
        let current = min(max(index, 0), titles.count - 1)
        let currentGroup = group(titles[current])

        if forward {
            return titles.indices.dropFirst(current + 1).first { group(titles[$0]) != currentGroup }
        }
        // Backwards: go to the start of the current group, or the start of the previous group when already there.
        var start = current
        while start > 0 && group(titles[start - 1]) == currentGroup { start -= 1 }
        if start < current { return start }
        guard start > 0 else { return nil }
        let previousGroup = group(titles[start - 1])
        var previousStart = start - 1
        while previousStart > 0 && group(titles[previousStart - 1]) == previousGroup { previousStart -= 1 }
        return previousStart
    }
}
