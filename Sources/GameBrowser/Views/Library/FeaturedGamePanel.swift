import SwiftUI

/// The big game view, ported from SwitchLoader's library panel and reworked for launching.
struct FeaturedGamePanel: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var launcher: GameLauncher
    @EnvironmentObject private var router: SheetRouter
    let game: LibraryGame
    let index: Int
    let count: Int
    let previous: () -> Void
    let next: () -> Void
    @State private var activeMediaIndex: Int?

    private var platform: Platform? {
        store.platform(id: game.platformID)
    }

    private var summary: String {
        if let text = game.metadata?.summary?.trimmed.nilIfEmpty {
            return text
        }
        switch game.lookupState {
        case .noMatch: return "ScreenScraper didn't find this game automatically. Use Fix Match to search for it."
        case .failed: return "The last scrape failed. Try Scrape again, or Fix Match to search by hand."
        default: return "No details yet. Scrape to fetch artwork, a synopsis and more from ScreenScraper."
        }
    }

    private var badgeValues: [String] {
        let metadata = game.metadata
        return [
            platform?.name,
            metadata?.releaseYear,
            metadata?.genres.prefix(2).joined(separator: ", "),
            metadata?.ageRating
        ].compactMap { $0?.trimmed.nilIfEmpty }
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size

            ZStack(alignment: .topTrailing) {
                backdrop(size: size)

                LinearGradient(colors: [.black.opacity(0.78), .black.opacity(0.46), .black.opacity(0.18)], startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [.black.opacity(0.04), .black.opacity(0.18), .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)

                content(size: size)
                    .frame(width: size.width, height: size.height, alignment: .leading)

                navigation
                    .padding(.top, 18)
                    .padding(.horizontal, 24)

                mediaOverlay(size: size)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .background(Color.black)
        .environment(\.colorScheme, .dark)
    }

    private func content(size: CGSize) -> some View {
        let isCompact = size.width < 900
        let hasSideDetails = size.width >= 1150
        let isWide = size.width >= 1400
        let posterWidth = isCompact ? 160.0 : (isWide ? 250.0 : 215.0)

        return ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: isCompact ? 18 : 30) {
                    VStack(alignment: .leading, spacing: 14) {
                        GameCover(
                            game: game,
                            maxWidth: posterWidth,
                            maxHeight: posterWidth * 1.4,
                            alignment: .top,
                            reservesBox: false,
                            style: ArtworkStyle(cornerRadius: 8, borderOpacity: 0.18, shadowRadius: 24, shadowY: 12, shadowOpacity: 0.5)
                        )
                        .onTapGesture(count: 2) { store.play(game) }

                        if !isCompact {
                            playStats
                                .frame(width: posterWidth)
                        }
                    }

                    VStack(alignment: .leading, spacing: isCompact ? 11 : 15) {
                        titleArtwork

                        HStack(alignment: .top, spacing: 14) {
                            Text(game.displayTitle)
                                .font(.system(size: isCompact ? 28 : 38, weight: .heavy, design: .rounded))
                                .lineLimit(2)
                                .minimumScaleFactor(0.6)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            HStack(spacing: 8) {
                                videoButton
                                sourceLinks
                            }
                        }

                        badgeRow

                        Text(summary)
                            .font(isCompact ? .caption : .callout)
                            .lineSpacing(4)
                            .foregroundStyle(.white.opacity(0.86))
                            .lineLimit(isCompact ? 5 : 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)

                        actionRow
                            .padding(.top, 2)

                        detailGrid(columns: isWide ? 4 : (hasSideDetails ? 3 : 2))
                            .padding(.top, 4)

                        if !hasSideDetails {
                            localFiles
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if hasSideDetails {
                        VStack(alignment: .leading, spacing: 12) {
                            creditsPanel
                            localFiles
                        }
                        .frame(width: isWide ? 340 : 290, alignment: .topLeading)
                    }
                }

                mediaStrip
            }
            .padding(.top, isCompact ? 58 : 70)
            .padding(.horizontal, isCompact ? 24 : (isWide ? 48 : 36))
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, minHeight: size.height, alignment: .topLeading)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private var navigation: some View {
        HStack(spacing: 12) {
            Text("\(index + 1) / \(count)")
                .font(.caption.bold())
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.72))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.black.opacity(0.34), in: Capsule())

            circleButton("chevron.left", help: "Previous game (←)", action: previous)
            circleButton("chevron.right", help: "Next game (→)", action: next)
        }
    }

    private func circleButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 30, height: 30)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.white)
        .background(.black.opacity(0.42), in: Circle())
        .help(help)
    }

    private var badgeRow: some View {
        HStack(spacing: 8) {
            ForEach(badgeValues, id: \.self) { value in
                Text(value)
                    .font(.caption.bold())
                    .lineLimit(1)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(.white.opacity(0.14), in: Capsule())
                    .foregroundStyle(.white.opacity(0.88))
            }
            if !game.isAvailable {
                Label("Offline", systemImage: "externaldrive.badge.xmark")
                    .font(.caption.bold())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(.orange.opacity(0.4), in: Capsule())
            }
        }
    }

    @ViewBuilder
    private func backdrop(size: CGSize) -> some View {
        ArtworkImage(url: game.heroImageURL, contentMode: .fill, maxPixel: 2200) {
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.05, green: 0.06, blue: 0.07), Color(red: 0.15, green: 0.18, blue: 0.20), Color(red: 0.03, green: 0.03, blue: 0.04)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: platform?.symbolName ?? "gamecontroller.fill")
                    .font(.system(size: 190))
                    .foregroundStyle(.white.opacity(0.05))
                    .offset(x: 280, y: -70)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    // MARK: - Actions

    private var actionRow: some View {
        HStack(spacing: 10) {
            playButton

            if game.items.count > 1 {
                Menu {
                    Section("Play") {
                        ForEach(game.items) { item in
                            Button(itemLabel(item)) { store.play(game, item: item) }
                        }
                    }
                    Section("Default for Play") {
                        Button("Automatic") { store.setPreferredItem(nil, for: game) }
                        ForEach(game.items) { item in
                            Button {
                                store.setPreferredItem(item, for: game)
                            } label: {
                                if game.userData.preferredItemPath == item.path {
                                    Label(itemLabel(item), systemImage: "checkmark")
                                } else {
                                    Text(itemLabel(item))
                                }
                            }
                        }
                    }
                } label: {
                    Label(game.isMultiDisc ? "Discs" : "Versions", systemImage: "opticaldisc")
                }
                .fixedSize()
            }

            Button {
                store.toggleFavorite(game)
            } label: {
                Image(systemName: game.userData.isFavorite ? "star.fill" : "star")
                    .foregroundStyle(game.userData.isFavorite ? .yellow : .white)
            }
            .help(game.userData.isFavorite ? "Remove from favorites" : "Add to favorites")

            Button {
                router.sheet = .gameDetails(game.id)
            } label: {
                Label("Details", systemImage: "info.circle")
            }

            matchPill

            Menu {
                Button("Fix Match…") { router.sheet = .manualMatch(game.id) }
                Button("Scrape Again") { store.scrape(games: [game]) }
                Button("Custom Artwork…") { router.sheet = .artwork(game.id) }
                if game.metadata?.manualURL != nil {
                    Button("Open Manual") { Task { await store.openManual(for: game) } }
                }
                Divider()
                if let item = game.primaryItem {
                    Button("Show in Finder") { store.reveal(item) }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .controlSize(.large)
    }

    @ViewBuilder
    private var playButton: some View {
        if launcher.isRunning(game.id) {
            Button {
                launcher.stop(game.id)
            } label: {
                Label("Stop", systemImage: "stop.fill")
                    .frame(minWidth: 90)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
        } else {
            Button {
                store.play(game)
            } label: {
                Label("Play", systemImage: "play.fill")
                    .frame(minWidth: 90)
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .disabled(!game.isAvailable)
        }
    }

    private func itemLabel(_ item: LibraryItem) -> String {
        if item.kind == .playlist { return "Playlist — \(item.fileName)" }
        if let disc = item.discNumber { return "Disc \(disc) — \(item.fileName)" }
        return item.fileName
    }

    private var matchPill: some View {
        let isMatched = game.lookupState == .success
        return Button {
            router.sheet = .manualMatch(game.id)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isMatched ? "checkmark.circle.fill" : "xmark.circle.fill")
                Text(isMatched ? (game.metadata?.sourceNames.joined(separator: " + ") ?? "Matched") : "Not Matched")
                    .lineLimit(1)
            }
            .font(.callout.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background((isMatched ? Color.green : Color.red).opacity(isMatched ? 0.45 : 0.55), in: Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(0.14)) }
        }
        .buttonStyle(.plain)
        .help(isMatched ? "Matched\(game.metadata?.matchedBy.map { " by \($0)" } ?? ""). Click to fix the match." : "Not matched. Click to search ScreenScraper or IGDB.")
    }

    @ViewBuilder
    private var titleArtwork: some View {
        if let url = game.logoImageURL {
            ArtworkImage(url: url, contentMode: .fit, maxPixel: 900) { Color.clear }
                .frame(maxWidth: 420, maxHeight: 96, alignment: .leading)
                .shadow(color: .black.opacity(0.55), radius: 14, y: 8)
                .onTapGesture { router.sheet = .artwork(game.id) }
                .help("Change title artwork")
        }
    }

    @ViewBuilder
    private var videoButton: some View {
        if let trailer = game.metadata?.youtubeURL {
            Button {
                router.sheet = .trailer(title: "\(game.displayTitle) Trailer", url: trailer)
            } label: {
                pillLabel("Trailer", symbol: "play.rectangle.fill", background: .red.opacity(0.52))
            }
            .buttonStyle(.plain)
            .help("Watch the trailer (from IGDB)")
        }
        if let video = game.metadata?.videoURL {
            Button {
                router.sheet = .video(title: game.displayTitle, url: video)
            } label: {
                pillLabel("Gameplay", symbol: "film", background: .red.opacity(0.4))
            }
            .buttonStyle(.plain)
            .help("Watch a gameplay clip (from ScreenScraper)")
        }
    }

    @ViewBuilder
    private var sourceLinks: some View {
        if let url = game.metadata?.igdbPageURL {
            Link(destination: url) {
                pillLabel("IGDB", symbol: "safari", background: .black.opacity(0.44))
            }
            .buttonStyle(.plain)
            .help("Open this game on igdb.com")
        }
        if let url = game.metadata?.screenScraperPageURL {
            Link(destination: url) {
                pillLabel("ScreenScraper", symbol: "safari", background: .black.opacity(0.44))
            }
            .buttonStyle(.plain)
            .help("Open this game on screenscraper.fr")
        }
    }

    private func pillLabel(_ title: String, symbol: String, background: Color) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
            Text(title)
                .lineLimit(1)
        }
        .font(.caption.bold())
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(background, in: Capsule())
        .overlay { Capsule().strokeBorder(.white.opacity(0.14)) }
    }

    // MARK: - Details

    private var detailRows: [(label: String, value: String)] {
        let metadata = game.metadata
        return [
            ("Released", metadata?.releaseDate),
            ("Players", metadata?.players),
            ("Rating", metadata?.formattedScore),
            ("Age", metadata?.ageRating),
            ("Genres", metadata.map { $0.genres.prefix(3).joined(separator: ", ") }),
            ("Developer", metadata?.developers.first),
            ("Publisher", metadata?.publishers.first),
            ("Size", ByteCountFormatter.string(fromByteCount: Int64(game.totalSize), countStyle: .file))
        ].compactMap { row in
            guard let value = row.1?.trimmed.nilIfEmpty else { return nil }
            return (row.0, value)
        }
    }

    private func detailGrid(columns: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 110), spacing: 10), count: columns), alignment: .leading, spacing: 10) {
            ForEach(Array(detailRows.enumerated()), id: \.offset) { _, row in
                infoTile(label: row.label, value: row.value)
            }
        }
    }

    private func infoTile(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased())
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white.opacity(0.46))
                .lineLimit(1)
            Text(value)
                .font(.caption.bold())
                .foregroundStyle(.white.opacity(0.88))
                .lineLimit(2)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(minHeight: 54, alignment: .topLeading)
        .glassPanel()
    }

    private var playStats: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let lastPlayed = game.userData.lastPlayed {
                statLine("clock", "Last played \(lastPlayed.formatted(.relative(presentation: .named)))")
            } else {
                statLine("clock", "Never played")
            }
            if game.userData.playTimeSeconds >= 60 {
                statLine("hourglass", "Played \(Self.formatDuration(game.userData.playTimeSeconds))")
            }
            if game.userData.playCount > 0 {
                statLine("play.circle", "\(game.userData.playCount) session\(game.userData.playCount == 1 ? "" : "s")")
            }
            if game.userData.launchCommandOverride != nil {
                statLine("terminal", "Custom launch command")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel()
    }

    private func statLine(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption.bold())
            .foregroundStyle(.white.opacity(0.78))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    static func formatDuration(_ seconds: Double) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute]
        formatter.unitsStyle = .abbreviated
        return formatter.string(from: seconds) ?? "\(Int(seconds / 60))m"
    }

    private var creditsPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Credits")
                .font(.caption.bold())
                .foregroundStyle(.white.opacity(0.72))

            let rows = [
                ("Developer", game.metadata?.developers.joined(separator: ", ")),
                ("Publisher", game.metadata?.publishers.joined(separator: ", ")),
                ("Also known as", game.metadata?.aliases.filter { $0 != game.displayTitle }.prefix(3).joined(separator: ", "))
            ].compactMap { row -> (String, String)? in
                guard let value = row.1?.trimmed.nilIfEmpty else { return nil }
                return (row.0, value)
            }

            if rows.isEmpty {
                Text("No credits cached yet.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.58))
            } else {
                ForEach(rows, id: \.0) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.0)
                            .font(.caption2.bold())
                            .foregroundStyle(.white.opacity(0.48))
                        Text(row.1)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.8))
                            .lineLimit(3)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .glassPanel()
    }

    private var localFiles: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Local Files")
                    .font(.caption.bold())
                    .foregroundStyle(.white.opacity(0.72))
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: Int64(game.totalSize), countStyle: .file))
                    .font(.caption2.bold())
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.5))
            }

            ForEach(game.items.prefix(8)) { item in
                HStack(spacing: 8) {
                    Image(systemName: item.kind == .app ? "app" : (item.kind == .command ? "terminal" : (item.kind == .playlist ? "list.bullet" : (item.discNumber != nil ? "opticaldisc" : "doc"))))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(width: 16)
                    Text(item.displayName)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.white.opacity(0.76))
                    Spacer(minLength: 6)
                    if item.kind != .playlist && item.kind != .command {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file))
                            .font(.caption2.bold())
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
                .help(item.path)
                .contextMenu {
                    Button("Play This File") { store.play(game, item: item) }
                    Button("Show in Finder") { store.reveal(item) }
                }
            }
            if game.items.count > 8 {
                Text("+ \(game.items.count - 8) more")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.5))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .glassPanel()
    }

    // MARK: - Media

    private var mediaURLs: [URL] {
        game.metadata?.allImageURLs ?? []
    }

    @ViewBuilder
    private var mediaStrip: some View {
        let urls = mediaURLs
        if !urls.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                Text("Media")
                    .font(.caption.bold())
                    .foregroundStyle(.white.opacity(0.7))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(urls.enumerated()), id: \.element) { offset, url in
                            // Same height for every thumbnail; widths follow each image (square covers, wide screenshots).
                            FittedArtwork(
                                url: url,
                                maxWidth: 260,
                                maxHeight: 106,
                                reservesBox: false,
                                placeholderAspect: 16 / 9,
                                maxPixel: 520,
                                style: ArtworkStyle(cornerRadius: 8, borderOpacity: 0.1, shadowRadius: 0, shadowY: 0, shadowOpacity: 0)
                            ) {
                                Rectangle().fill(.white.opacity(0.08))
                            }
                            .onTapGesture {
                                withAnimation(.easeInOut(duration: 0.16)) { activeMediaIndex = offset }
                            }
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassPanel()
        }
    }

    @ViewBuilder
    private func mediaOverlay(size: CGSize) -> some View {
        let urls = mediaURLs
        if let activeMediaIndex, urls.indices.contains(activeMediaIndex) {
            ZStack {
                Color.black.opacity(0.8)
                    .onTapGesture { withAnimation { self.activeMediaIndex = nil } }

                HStack(spacing: 18) {
                    circleButton("chevron.left", help: "Previous image") {
                        self.activeMediaIndex = (activeMediaIndex - 1 + urls.count) % urls.count
                    }
                    .opacity(urls.count > 1 ? 1 : 0)

                    ArtworkImage(url: urls[activeMediaIndex], contentMode: .fit, maxPixel: 2400) {
                        ProgressView().controlSize(.large)
                    }
                    .frame(maxWidth: max(360, size.width * 0.72), maxHeight: max(260, size.height * 0.78))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .shadow(color: .black.opacity(0.6), radius: 34, y: 18)

                    circleButton("chevron.right", help: "Next image") {
                        self.activeMediaIndex = (activeMediaIndex + 1) % urls.count
                    }
                    .opacity(urls.count > 1 ? 1 : 0)
                }
            }
            .transition(.opacity)
            .zIndex(8)
            .onKeyPress(.escape) {
                self.activeMediaIndex = nil
                return .handled
            }
        }
    }
}

extension View {
    func glassPanel() -> some View {
        background(.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(.white.opacity(0.08))
            }
    }
}
