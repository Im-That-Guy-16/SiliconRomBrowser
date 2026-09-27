import SwiftUI
import UniformTypeIdentifiers

enum LibraryLayout: String, CaseIterable, Identifiable {
    case showcase
    case grid

    var id: String { rawValue }
}

struct LibraryView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var launcher: GameLauncher
    @EnvironmentObject private var router: SheetRouter
    @AppStorage("libraryLayout") private var layout = LibraryLayout.grid
    @AppStorage("posterSize") private var posterSize = 160.0
    @State private var isDropTargeted = false

    var body: some View {
        let games = store.visibleGames

        Group {
            if games.isEmpty {
                emptyState
            } else if layout == .showcase {
                ShowcaseView(games: games)
            } else {
                gridView(games)
            }
        }
        .navigationTitle(title)
        .navigationSubtitle(subtitle(count: games.count))
        .searchable(text: $store.searchText, placement: .toolbar, prompt: "Search games")
        .toolbar { toolbar }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: handleDrop)
        .overlay {
            if isDropTargeted, let platform = store.selectedPlatform {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .overlay(Text("Add to \(platform.name)").font(.title2.bold()).padding().background(.regularMaterial, in: Capsule()))
                    .padding(8)
            }
        }
    }

    private var title: String {
        switch store.filter {
        case .allGames: "All Games"
        case .favorites: "Favorites"
        case .recentlyPlayed: "Recently Played"
        case .platform: store.selectedPlatform?.name ?? "Games"
        }
    }

    private func subtitle(count: Int) -> String {
        "\(count) game\(count == 1 ? "" : "s")"
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Picker("Layout", selection: $layout) {
                Image(systemName: "rectangle.stack").tag(LibraryLayout.showcase)
                    .help("Showcase")
                Image(systemName: "square.grid.3x3").tag(LibraryLayout.grid)
                    .help("Grid")
            }
            .pickerStyle(.segmented)

            if layout == .grid {
                Slider(value: $posterSize, in: 110...260)
                    .frame(width: 90)
                    .help("Poster size")
            }

            Menu {
                Picker("Sort By", selection: $store.sort) {
                    ForEach(LibrarySort.allCases) { sort in
                        Text(sort.title).tag(sort)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }

            if let platform = store.selectedPlatform {
                Button {
                    router.sheet = .addGame(platform)
                } label: {
                    Label("Add Game", systemImage: "plus.square")
                }
                .help("Add a single game to \(platform.name)")

                Button {
                    router.sheet = .platformInfo(platform)
                } label: {
                    Label("Platform Info", systemImage: "info.circle")
                }
                .help("Platform info")

                Button {
                    router.sheet = .editPlatform(platform)
                } label: {
                    Label("Edit Platform", systemImage: "slider.horizontal.3")
                }
                .help("Edit platform: folders, launch command, ScreenScraper system")
            }

            Button {
                store.rescan(platformIDs: store.selectedPlatform.map { [$0.id] })
            } label: {
                Label("Rescan", systemImage: "arrow.clockwise")
            }
            .disabled(store.isScanning)
            .help("Rescan folders")

            if store.isScraping {
                Button {
                    store.cancelScrape()
                } label: {
                    Label("Stop Scraping", systemImage: "stop.circle")
                }
                .help("Stop scraping")
            } else {
                Menu {
                    Button("Fetch Missing Artwork") { store.scrape(platformID: store.selectedPlatform?.id) }
                    Button("Retry Games With No Match") { retryUnmatched() }
                    Button("Re-scrape Everything Shown") { store.scrape(games: store.visibleGames) }
                } label: {
                    Label("Scrape", systemImage: "sparkles")
                } primaryAction: {
                    store.scrape(platformID: store.selectedPlatform?.id)
                }
                .help("Fetch artwork and details from ScreenScraper")
            }
        }
    }

    private func retryUnmatched() {
        store.scrape(games: store.visibleGames.filter { $0.lookupState != .success })
    }

    private func gridView(_ games: [LibraryGame]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let platform = store.selectedPlatform, store.searchText.isEmpty {
                    PlatformBanner(platform: platform)
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: posterSize, maximum: posterSize * 1.25), spacing: 18, alignment: .top)], spacing: 22) {
                    ForEach(games) { game in
                        PosterCard(game: game, width: posterSize, isSelected: store.selectedGameID == game.id, isRunning: launcher.isRunning(game.id))
                            .onTapGesture(count: 2) {
                                store.play(game)
                            }
                            .onTapGesture {
                                store.selectedGameID = game.id
                            }
                            .contextMenu { GameContextMenu(game: game) }
                    }
                }
            }
            .padding(20)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.return) {
            guard let game = store.game(id: store.selectedGameID) else { return .ignored }
            store.play(game)
            return .handled
        }
        .onKeyPress(.space) {
            guard let id = store.selectedGameID else { return .ignored }
            router.sheet = .gameDetails(id)
            return .handled
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if !store.searchText.trimmed.isEmpty {
            ContentUnavailableView.search(text: store.searchText)
        } else if let platform = store.selectedPlatform {
            let missing = store.missingFolders[platform.id] ?? []
            VStack(spacing: 18) {
                PlatformBanner(platform: platform)
                    .frame(maxWidth: 900)
                ContentUnavailableView {
                    Label(missing.isEmpty ? "No \(platform.name) games yet" : "Library folder offline", systemImage: missing.isEmpty ? "folder.badge.plus" : "externaldrive.badge.exclamationmark")
                } description: {
                    if !missing.isEmpty {
                        Text("Can't reach \(missing.joined(separator: ", ")). Connect the drive and rescan.")
                    } else if platform.kind == .commands {
                        Text("Add games to this platform in Edit Platform. Each one launches through a command.")
                    } else if platform.folders.isEmpty && platform.linkedPaths.isEmpty {
                        Text(platform.kind == .macApps ? "Add a folder of Mac games or link individual apps." : "Add the folder that holds your \(platform.shortName) games.")
                    } else {
                        Text("No files matching \(platform.fileExtensions.map { ".\($0)" }.joined(separator: " ")) were found. Check the file types in Edit Platform.")
                    }
                } actions: {
                    HStack {
                        Button(platform.kind == .macApps ? "Link Games…" : "Add Folder…") { chooseFolder(for: platform) }
                            .buttonStyle(.borderedProminent)
                        if platform.kind == .macApps {
                            Button("Find Mac Games…") { router.sheet = .findMacGames(platform) }
                        }
                        Button("Edit Platform…") { router.sheet = .editPlatform(platform) }
                        if !missing.isEmpty {
                            Button("Rescan") { store.rescan(platformIDs: [platform.id]) }
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if store.platforms.isEmpty {
            ContentUnavailableView {
                Label("Welcome to Game Browser", systemImage: "gamecontroller")
            } description: {
                Text("Add a platform to start building your library.")
            } actions: {
                Button("Add Platform…") { router.sheet = .addPlatform }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            ContentUnavailableView(
                store.filter == .favorites ? "No favorites yet" : (store.filter == .recentlyPlayed ? "Nothing played yet" : "No games"),
                systemImage: store.filter == .favorites ? "star" : "gamecontroller",
                description: Text(store.isScanning ? "Scanning your folders…" : "Pick a platform in the sidebar to add folders.")
            )
        }
    }

    private func chooseFolder(for platform: Platform) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.treatsFilePackagesAsDirectories = false
        panel.prompt = "Add"
        if platform.kind == .macApps {
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            panel.message = "Choose game apps to link, or a folder of games."
        } else {
            panel.message = "Choose the folder with your \(platform.name) games, or individual game files."
        }
        guard panel.runModal() == .OK else { return }
        store.linkPaths(panel.urls, to: platform.id)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let platform = store.selectedPlatform else { return false }
        let group = DispatchGroup()
        var urls: [URL] = []
        let lock = NSLock()
        for provider in providers {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url {
                    lock.lock()
                    urls.append(url)
                    lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            store.linkPaths(urls, to: platform.id)
        }
        return true
    }
}

struct PosterCard: View {
    let game: LibraryGame
    let width: Double
    let isSelected: Bool
    let isRunning: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            // The cover keeps its own shape (square Game Boy box, tall Switch case) and sits on the shelf line of a fixed cell.
            GameCover(game: game, maxWidth: width, maxHeight: width * 1.4, reservesBox: false, style: .selectable(isSelected: isSelected))
                .overlay(alignment: .topTrailing) {
                    VStack(alignment: .trailing, spacing: 6) {
                        if game.userData.isFavorite {
                            badge("star.fill", .yellow)
                        }
                        if !game.isAvailable {
                            badge("externaldrive.badge.xmark", .orange)
                        }
                        if isRunning {
                            badge("play.fill", .green)
                        }
                    }
                    .padding(7)
                }
                .saturation(game.isAvailable ? 1 : 0.2)
                .frame(width: width, height: width * 1.4, alignment: .bottom)

            Text(game.displayTitle)
                .font(.callout.weight(.semibold))
                .lineLimit(2)
                .frame(width: width, alignment: .leading)

            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: width, alignment: .leading)
        }
        .frame(width: width)
        .contentShape(Rectangle())
        .help(game.metadata?.summary ?? game.title)
    }

    private var caption: String {
        var parts: [String] = []
        if let year = game.metadata?.releaseYear { parts.append(year) }
        if game.isMultiDisc { parts.append("\(Set(game.discs.compactMap(\.discNumber)).count) discs") }
        if let genre = game.metadata?.genres.first { parts.append(genre) }
        return parts.isEmpty ? (game.lookupState == .noMatch ? "No match" : " ") : parts.joined(separator: " • ")
    }

    private func badge(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol)
            .font(.caption.bold())
            .foregroundStyle(color)
            .padding(5)
            .background(.black.opacity(0.6), in: Circle())
    }
}

struct GameContextMenu: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var launcher: GameLauncher
    @EnvironmentObject private var router: SheetRouter
    let game: LibraryGame

    var body: some View {
        if launcher.isRunning(game.id) {
            Button("Stop") { launcher.stop(game.id) }
        } else {
            Button("Play") { store.play(game) }
                .disabled(!game.isAvailable)
        }
        if game.items.count > 1 {
            Menu("Play Specific File") {
                ForEach(game.items) { item in
                    Button(item.fileName) { store.play(game, item: item) }
                }
            }
        }
        Divider()
        Button(game.userData.isFavorite ? "Remove from Favorites" : "Add to Favorites") { store.toggleFavorite(game) }
        Button("Details…") { router.sheet = .gameDetails(game.id) }
        Button("Fix Match…") { router.sheet = .manualMatch(game.id) }
        Button("Custom Artwork…") { router.sheet = .artwork(game.id) }
        Button("Scrape Again") { store.scrape(games: [game]) }
        Divider()
        if let item = game.primaryItem {
            Button("Show in Finder") { store.reveal(item) }
        }
        Button("Hide from Library") { store.hide(game) }
    }
}
