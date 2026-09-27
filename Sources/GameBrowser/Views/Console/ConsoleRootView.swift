import SwiftUI
import UniformTypeIdentifiers

/// A "system" on the console screens: a platform, or a collection like All Games.
struct ConsoleSystem: Identifiable, Hashable {
    enum Kind: Hashable {
        case platform(Platform)
        case allGames
        case favorites
        case recentlyPlayed
    }

    let kind: Kind

    var id: String {
        switch kind {
        case let .platform(platform): platform.id
        case .allGames: "collection-all"
        case .favorites: "collection-favorites"
        case .recentlyPlayed: "collection-recent"
        }
    }

    var filter: LibraryFilter {
        switch kind {
        case let .platform(platform): .platform(platform.id)
        case .allGames: .allGames
        case .favorites: .favorites
        case .recentlyPlayed: .recentlyPlayed
        }
    }

    var name: String {
        switch kind {
        case let .platform(platform): platform.name
        case .allGames: "All Games"
        case .favorites: "Favorites"
        case .recentlyPlayed: "Last Played"
        }
    }

    var platform: Platform? {
        if case let .platform(platform) = kind { return platform }
        return nil
    }
}

struct ConsoleMenuItem: Identifiable {
    let id = UUID()
    let title: String
    var symbol: String?
    var isDestructive = false
    let action: () -> Void
}

@MainActor
final class ConsoleMenuState: ObservableObject {
    @Published var title = ""
    @Published var items: [ConsoleMenuItem] = []
    @Published var selectedIndex = 0

    var isOpen: Bool { !items.isEmpty }

    func open(_ title: String, _ items: [ConsoleMenuItem]) {
        self.title = title
        self.items = items
        selectedIndex = 0
    }

    func close() {
        items = []
    }
}

struct ConsoleRootView: View {
    enum Screen: Equatable {
        case systems
        case games
    }

    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var launcher: GameLauncher
    @EnvironmentObject private var router: SheetRouter
    @StateObject private var input = ConsoleInput()
    @StateObject private var menu = ConsoleMenuState()
    @AppStorage("consoleSystemID") private var savedSystemID = ""
    @AppStorage("interfaceStyle") private var interfaceStyle = InterfaceStyle.console
    @Environment(\.openSettings) private var openSettings

    private var mainWindow: NSWindow? {
        NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
    }

    private func toggleFullScreen() {
        BigScreenMode.shared.toggle()
    }
    @State private var screen = Screen.systems
    @State private var systemIndex = 0
    @State private var lastGameBySystem: [String: String] = [:]
    @State private var controllerTest: ControllerTestModel?

    private func openControllerTest() {
        withAnimation(.easeOut(duration: 0.2)) {
            controllerTest = ControllerTestModel(input: input)
        }
    }

    var systems: [ConsoleSystem] {
        var result = store.sortedPlatforms.map { ConsoleSystem(kind: .platform($0)) }
        if store.games.count > 0 && store.platforms.count > 1 {
            result.append(ConsoleSystem(kind: .allGames))
        }
        if store.favoriteCount > 0 {
            result.append(ConsoleSystem(kind: .favorites))
        }
        if store.games.contains(where: { $0.userData.lastPlayed != nil }) {
            result.append(ConsoleSystem(kind: .recentlyPlayed))
        }
        return result
    }

    private var currentSystem: ConsoleSystem? {
        let list = systems
        guard !list.isEmpty else { return nil }
        return list[min(max(systemIndex, 0), list.count - 1)]
    }

    var body: some View {
        ZStack {
            ConsoleTheme.background.ignoresSafeArea()

            if let system = currentSystem {
                switch screen {
                case .systems:
                    SystemCarouselView(
                        systems: systems,
                        index: min(systemIndex, systems.count - 1),
                        select: { index in
                            moveSystem(to: index)
                        },
                        enter: enterGames,
                        openMenu: openSystemMenu
                    )
                    .transition(.asymmetric(insertion: .move(edge: .leading).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
                case .games:
                    GameListScreen(
                        system: system,
                        back: { withAnimation(.easeInOut(duration: 0.25)) { screen = .systems } },
                        switchSystem: { offset in moveSystem(to: systemIndex + offset) },
                        openMenu: openGameMenu
                    )
                    .id("games-\(system.id)")
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .trailing).combined(with: .opacity)))
                }
            } else {
                emptyLibrary
            }

            if menu.isOpen {
                ConsoleMenuOverlay(menu: menu)
                    .transition(.opacity)
                    .zIndex(10)
            }

            if let controllerTest {
                ControllerTestView(model: controllerTest) {
                    self.controllerTest = nil
                }
                .transition(.opacity)
                .zIndex(20)
            }
        }
        .environmentObject(input)
        .environmentObject(menu)
        .environment(\.colorScheme, .dark)
        .consoleKeyboard(input, isEnabled: router.sheet == nil)
        .overlay(alignment: .top) {
            if let message = input.connectionMessage {
                Label(message, systemImage: input.isDualSense ? "logo.playstation" : "gamecontroller.fill")
                    .font(ConsoleTheme.label(13))
                    .foregroundStyle(ConsoleTheme.text)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(ConsoleTheme.panel, in: Capsule())
                    .overlay(Capsule().strokeBorder(ConsoleTheme.divider))
                    .padding(.top, 34)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.25), value: input.connectionMessage)
        .onReceive(input.actions) { action in
            // The controller test watches every input itself; nothing else reacts while it's open.
            // Nor does anything while the launch panel's intro plays over the game list.
            guard controllerTest == nil, !GameStage.shared.isPresenting else { return }
            if action == .toggleFullScreen {
                toggleFullScreen()
                return
            }
            if router.sheet != nil {
                // ○ / B closes whatever sheet is open, so a controller never gets stuck.
                if action == .back {
                    router.sheet = nil
                }
                return
            }
            if menu.isOpen {
                handleMenu(action)
            } else if screen == .systems {
                handleSystems(action)
            } else {
                input.gameListActions.send(action)
            }
        }
        .onReceive(input.actions) { action in
            BigScreenMode.shared.noteControllerInput()
            logStateForInputScript(after: action)
        }
        .onAppear {
            restoreSystem()
            refreshRailLogos()
            runInputScriptIfRequested()
            // Development hook: `-openControllerTest YES`.
            if UserDefaults.standard.bool(forKey: "openControllerTest") {
                openControllerTest()
            }
        }
        .onChange(of: systemIndex) { _, _ in
            syncFilter()
        }
        .onChange(of: systems.map(\.id)) { _, ids in
            // Keep pointing at the same system when platforms are added, removed or reordered.
            if let index = ids.firstIndex(of: savedSystemID) {
                systemIndex = index
            } else {
                systemIndex = min(systemIndex, max(ids.count - 1, 0))
            }
        }
    }

    private var emptyLibrary: some View {
        VStack(spacing: 18) {
            Text("GAME BROWSER")
                .font(ConsoleTheme.display(72))
                .foregroundStyle(ConsoleTheme.text)
            Text("Add a platform to start your library.")
                .foregroundStyle(ConsoleTheme.secondaryText)
            Button("Add Platform…") { router.sheet = .addPlatform }
                .buttonStyle(.borderedProminent)
                .tint(ConsoleTheme.accent)
        }
    }

    // MARK: - Navigation

    private func restoreSystem() {
        // Development hooks: `-initialPlatform <id>` and `-consoleScreen games`.
        if let initial = UserDefaults.standard.string(forKey: "initialPlatform"), let index = systems.firstIndex(where: { $0.id == initial }) {
            systemIndex = index
            if UserDefaults.standard.string(forKey: "consoleScreen") == "games" {
                screen = .games
            }
        } else if let index = systems.firstIndex(where: { $0.id == savedSystemID }) {
            systemIndex = index
        } else if case let .platform(id) = store.filter, let index = systems.firstIndex(where: { $0.id == id }) {
            systemIndex = index
        }
        syncFilter()
    }

    // MARK: - Development input scripts

    /// Development hook for end-to-end testing: `-consoleInputScript "wait:2,down,select,menu,back"` feeds actions through
    /// the same path as a controller, and `GAMEBROWSER_INPUT_LOG=/path` records the resulting state after each one.
    private static var hasRunInputScript = false

    private func runInputScriptIfRequested() {
        // The view can appear again (e.g. when big screen changes the window), but the script runs once.
        guard !Self.hasRunInputScript, let script = UserDefaults.standard.string(forKey: "consoleInputScript") else { return }
        Self.hasRunInputScript = true
        let steps = script.split(separator: ",").map { String($0).trimmed }
        let input = input
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            for step in steps {
                if step.hasPrefix("wait:"), let seconds = Double(step.dropFirst(5)) {
                    try? await Task.sleep(for: .seconds(seconds))
                    continue
                }
                if step.hasPrefix("mark:") {
                    Self.appendInputLog("MARK \(step.dropFirst(5))")
                    continue
                }
                if step == "log" {
                    logStateForInputScript(after: nil)
                    try? await Task.sleep(for: .milliseconds(400))
                    continue
                }
                if step.hasPrefix("shot:") {
                    saveWindowSnapshot(named: String(step.dropFirst(5)))
                    continue
                }
                guard let action = Self.scriptActions[step] else {
                    Self.appendInputLog("UNKNOWN STEP \(step)")
                    continue
                }
                input.send(action)
                try? await Task.sleep(for: .milliseconds(450))
            }
            Self.appendInputLog("SCRIPT DONE")
        }
    }

    private static let scriptActions: [String: ConsoleAction] = [
        "up": .up, "down": .down, "left": .left, "right": .right,
        "pageUp": .pageUp, "pageDown": .pageDown, "prevLetter": .previousLetter, "nextLetter": .nextLetter,
        "select": .select, "back": .back, "favorite": .favorite, "details": .details,
        "menu": .menu, "random": .random, "fullscreen": .toggleFullScreen
    ]

    /// Renders the window's content to `GAMEBROWSER_SHOT_DIR/<name>.png`.
    private func saveWindowSnapshot(named name: String) {
        guard let directory = ProcessInfo.processInfo.environment["GAMEBROWSER_SHOT_DIR"],
              let view = mainWindow?.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else {
            return
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        Self.appendInputLog("SHOT \(name)")
    }

    private func logStateForInputScript(after action: ConsoleAction?) {
        guard ProcessInfo.processInfo.environment["GAMEBROWSER_INPUT_LOG"] != nil else { return }
        // Let the action's effects settle before recording.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            let game = store.game(id: store.selectedGameID)
            let parts = [
                "action=\(action.map { "\($0)" } ?? "log")",
                "screen=\(screen == .systems ? "systems" : "games")",
                "system=\(currentSystem?.name ?? "-")",
                "game=\(game?.displayTitle ?? "-")",
                "favorite=\(game?.userData.isFavorite ?? false)",
                "menu=\(menu.isOpen ? "\(menu.title)#\(menu.selectedIndex):\(menu.items[safe: menu.selectedIndex]?.title ?? "")" : "closed")",
                "sheet=\(router.sheet?.id ?? "none")",
                "bigscreen=\(BigScreenMode.shared.debugDescription)",
                "running=\(launcher.sessions.count)",
                "frontmost=\(NSRunningApplication.current.isActive)"
            ]
            Self.appendInputLog(parts.joined(separator: " | "))
        }
    }

    static func appendInputLog(_ line: String) {
        guard let path = ProcessInfo.processInfo.environment["GAMEBROWSER_INPUT_LOG"] else { return }
        let url = URL(fileURLWithPath: path)
        if !FileManager.default.fileExists(atPath: path) {
            FileManager.default.createFile(atPath: path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        handle.seekToEndOfFile()
        handle.write(Data((line + "\n").utf8))
        try? handle.close()
    }

    /// Fetches platform info (and so rail logos) for platforms that have none, or info from before logos were fetched.
    private func refreshRailLogos() {
        guard store.hasScreenScraperAccount else { return }
        for platform in store.platforms where platform.customLogoPath == nil && (store.platformInfo[platform.id]?.isOutdated ?? true) {
            store.fetchPlatformInfo(platform)
        }
    }

    private func syncFilter() {
        guard let system = currentSystem else { return }
        savedSystemID = system.id
        if store.filter != system.filter {
            store.filter = system.filter
        }
        store.searchText = ""
        if let remembered = lastGameBySystem[system.id], store.game(id: remembered) != nil {
            store.selectedGameID = remembered
        } else {
            store.selectedGameID = store.visibleGames.first?.id
        }
    }

    private func moveSystem(to index: Int) {
        let count = systems.count
        guard count > 0 else { return }
        if let current = currentSystem, let selected = store.selectedGameID {
            lastGameBySystem[current.id] = selected
        }
        withAnimation(.easeInOut(duration: 0.28)) {
            systemIndex = (index % count + count) % count
        }
    }

    private func enterGames() {
        withAnimation(.easeInOut(duration: 0.25)) {
            screen = .games
        }
    }

    private func handleSystems(_ action: ConsoleAction) {
        switch action {
        case .up, .left, .pageUp: moveSystem(to: systemIndex - 1)
        case .down, .right, .pageDown: moveSystem(to: systemIndex + 1)
        case .select: enterGames()
        case .menu: openSystemMenu()
        case .random:
            let list = systems
            guard list.count > 1 else { return }
            moveSystem(to: Int.random(in: 0..<list.count))
        case .previousLetter: moveSystem(to: systemIndex - 1)
        case .nextLetter: moveSystem(to: systemIndex + 1)
        case .back, .favorite, .details, .toggleFullScreen: break
        }
    }

    private func handleMenu(_ action: ConsoleAction) {
        switch action {
        case .up: menu.selectedIndex = max(menu.selectedIndex - 1, 0)
        case .down: menu.selectedIndex = min(menu.selectedIndex + 1, menu.items.count - 1)
        case .pageUp: menu.selectedIndex = 0
        case .pageDown: menu.selectedIndex = menu.items.count - 1
        case .select:
            let item = menu.items[menu.selectedIndex]
            menu.close()
            item.action()
        case .back, .menu: menu.close()
        default: break
        }
    }

    // MARK: - Menus

    private func openSystemMenu() {
        var items: [ConsoleMenuItem] = []
        if let platform = currentSystem?.platform {
            items += [
                ConsoleMenuItem(title: "Add Game to \(platform.name)…", symbol: "plus.square") { router.sheet = .addGame(platform) },
                ConsoleMenuItem(title: "Edit \(platform.name)", symbol: "slider.horizontal.3") { router.sheet = .editPlatform(platform) },
                ConsoleMenuItem(title: platform.customLogoPath == nil ? "Set Custom Logo…" : "Change Custom Logo…", symbol: "photo.badge.plus") {
                    choosePlatformArtwork(.logo, for: platform)
                },
                ConsoleMenuItem(title: platform.customBackgroundPath == nil ? "Set Custom Background…" : "Change Custom Background…", symbol: "photo.on.rectangle") {
                    choosePlatformArtwork(.background, for: platform)
                },
                ConsoleMenuItem(title: "Platform Info", symbol: "info.circle") { router.sheet = .platformInfo(platform) },
                ConsoleMenuItem(title: "Rescan Games", symbol: "arrow.clockwise") { store.rescan(platformIDs: [platform.id]) },
                ConsoleMenuItem(title: "Fetch Missing Artwork", symbol: "sparkles") { store.scrape(platformID: platform.id) },
                ConsoleMenuItem(title: "Refresh Artwork & Videos", symbol: "film.stack") { store.refreshAllMedia(platformID: platform.id) },
                ConsoleMenuItem(title: "Refresh Platform Info", symbol: "photo.on.rectangle") { store.fetchPlatformInfo(platform) }
            ]
            if platform.kind == .macApps {
                items.append(ConsoleMenuItem(title: "Find Mac Games…", symbol: "magnifyingglass") { router.sheet = .findMacGames(platform) })
            }
            if platform.customLogoPath != nil {
                items.append(ConsoleMenuItem(title: "Remove Custom Logo", symbol: "xmark.circle", isDestructive: true) { store.clearPlatformArtwork(.logo, for: platform.id) })
            }
            if platform.customBackgroundPath != nil {
                items.append(ConsoleMenuItem(title: "Remove Custom Background", symbol: "xmark.circle", isDestructive: true) { store.clearPlatformArtwork(.background, for: platform.id) })
            }
        }
        items += standardItems()
        menu.open("Main Menu", items)
    }

    private func choosePlatformArtwork(_ kind: LibraryStore.PlatformArtworkKind, for platform: Platform) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.message = kind == .logo
            ? "Choose a logo for \(platform.name). A PNG with a transparent background looks best."
            : "Choose background artwork for \(platform.name)."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.setPlatformArtwork(kind, from: url, for: platform.id)
        } catch {
            store.alert = LaunchFailure(title: "Couldn't use that image", message: error.localizedDescription)
        }
    }

    private func openGameMenu(_ game: LibraryGame) {
        var items: [ConsoleMenuItem] = []
        if launcher.isRunning(game.id) {
            items.append(ConsoleMenuItem(title: "Stop Game", symbol: "stop.fill", isDestructive: true) { launcher.stop(game.id) })
        } else {
            items.append(ConsoleMenuItem(title: "Play", symbol: "play.fill") { store.play(game) })
        }
        if game.items.count > 1 {
            for item in game.items {
                let label = item.kind == .playlist ? "Playlist" : item.discNumber.map { "Disc \($0)" } ?? item.fileName
                items.append(ConsoleMenuItem(title: "Play \(label)", symbol: "opticaldisc") { store.play(game, item: item) })
            }
        }
        items += [
            ConsoleMenuItem(title: game.userData.isFavorite ? "Remove from Favorites" : "Add to Favorites", symbol: "star") { store.toggleFavorite(game) },
            ConsoleMenuItem(title: "Details & Launch Command", symbol: "terminal") { router.sheet = .gameDetails(game.id) },
            ConsoleMenuItem(title: "Fix Match…", symbol: "magnifyingglass") { router.sheet = .manualMatch(game.id) },
            ConsoleMenuItem(title: "Custom Artwork…", symbol: "photo") { router.sheet = .artwork(game.id) },
            ConsoleMenuItem(title: "Scrape Again", symbol: "sparkles") { store.scrape(games: [game]) },
            ConsoleMenuItem(title: "Refresh Artwork & Videos for \(currentSystem?.name ?? "All")", symbol: "film.stack") {
                store.refreshAllMedia(platformID: currentSystem?.platform?.id)
            }
        ]
        if let item = game.primaryItem, item.kind != .command {
            items.append(ConsoleMenuItem(title: "Show in Finder", symbol: "folder") { store.reveal(item) })
        }
        items.append(ConsoleMenuItem(title: "Hide from Library", symbol: "eye.slash", isDestructive: true) { store.hide(game) })
        items.append(ConsoleMenuItem(title: "Sort: \(store.sort.title)", symbol: "arrow.up.arrow.down") {
            let all = LibrarySort.allCases
            let next = all[((all.firstIndex(of: store.sort) ?? 0) + 1) % all.count]
            store.sort = next
        })
        if let platform = currentSystem?.platform ?? store.platform(id: game.platformID) {
            items.append(ConsoleMenuItem(title: "Add Game to \(platform.name)…", symbol: "plus.square") { router.sheet = .addGame(platform) })
            items.append(ConsoleMenuItem(title: "Edit \(platform.name)", symbol: "slider.horizontal.3") { router.sheet = .editPlatform(platform) })
        }
        items += standardItems()
        menu.open(game.displayTitle, items)
    }

    private func standardItems() -> [ConsoleMenuItem] {
        [
            ConsoleMenuItem(title: "Add Platform…", symbol: "plus") { router.sheet = .addPlatform },
            ConsoleMenuItem(title: "Rescan Everything", symbol: "arrow.triangle.2.circlepath") { store.rescan() },
            ConsoleMenuItem(title: "Controller Test…", symbol: "gamecontroller") { openControllerTest() },
            ConsoleMenuItem(title: "Settings…", symbol: "gearshape") { openSettings() },
            ConsoleMenuItem(title: "Switch to Classic View", symbol: "square.grid.3x3") { interfaceStyle = .classic },
            ConsoleMenuItem(title: "Quit Game Browser", symbol: "power", isDestructive: true) { NSApp.terminate(nil) }
        ]
    }
}

enum InterfaceStyle: String {
    case console
    case classic
}

struct ConsoleMenuOverlay: View {
    @ObservedObject var menu: ConsoleMenuState

    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture { menu.close() }

            VStack(alignment: .leading, spacing: 0) {
                Text(menu.title.uppercased())
                    .font(ConsoleTheme.display(26))
                    .foregroundStyle(ConsoleTheme.text)
                    .lineLimit(1)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 14)
                Rectangle().fill(ConsoleTheme.divider).frame(height: 1)

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(menu.items.enumerated()), id: \.element.id) { index, item in
                                HStack(spacing: 12) {
                                    Image(systemName: item.symbol ?? "circle")
                                        .frame(width: 18)
                                        .foregroundStyle(item.isDestructive ? ConsoleTheme.accent : ConsoleTheme.secondaryText)
                                    Text(item.title)
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(ConsoleTheme.text)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 22)
                                .frame(height: 38)
                                .background(index == menu.selectedIndex ? ConsoleTheme.selection : .clear)
                                .contentShape(Rectangle())
                                .id(index)
                                .onHover { hovering in
                                    if hovering { menu.selectedIndex = index }
                                }
                                .onTapGesture {
                                    menu.close()
                                    item.action()
                                }
                            }
                        }
                    }
                    .onChange(of: menu.selectedIndex) { _, index in
                        proxy.scrollTo(index)
                    }
                }
                .frame(maxHeight: 460)

                Rectangle().fill(ConsoleTheme.divider).frame(height: 1)
                ConsoleHintBar(hints: [.key("↑↓", "Choose", .up), .key("⏎", "Select", .select), .key("⎋", "Close", .back)])
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
            }
            .frame(width: 420)
            .fixedSize(horizontal: false, vertical: true)
            .background(ConsoleTheme.panel, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(ConsoleTheme.divider))
            .shadow(color: .black.opacity(0.6), radius: 40)
        }
    }
}
