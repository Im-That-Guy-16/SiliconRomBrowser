import AppKit
import Foundation

struct ScrapeProgress: Equatable {
    var total: Int
    var completed = 0
    var matched = 0
    var missed = 0
    var failed = 0
    var currentTitle = ""
    var lastError: String?

    var fraction: Double {
        total == 0 ? 1 : Double(completed) / Double(total)
    }
}

enum CustomArtworkKind: String, CaseIterable, Identifiable {
    case cover
    case hero
    case logo

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cover: "Cover"
        case .hero: "Background"
        case .logo: "Title Logo"
        }
    }
}

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var platforms: [Platform] = []
    @Published private(set) var games: [LibraryGame] = []
    @Published private(set) var settings: AppSettings
    @Published private(set) var platformInfo: [String: PlatformInfo] = [:]
    @Published private(set) var systems: [ScreenScraperSystem] = []
    @Published private(set) var missingFolders: [String: [String]] = [:]
    @Published private(set) var isScanning = false
    @Published private(set) var scrapeProgress: ScrapeProgress?
    @Published private(set) var fetchingPlatformInfo: Set<String> = []
    @Published var filter: LibraryFilter = .allGames
    @Published var searchText = ""
    @Published var sort: LibrarySort = .title
    @Published var selectedGameID: String?
    @Published var statusMessage = ""
    @Published var alert: LaunchFailure?

    let launcher = GameLauncher()

    private var index = LibraryIndex()
    private var offlinePaths: [String: Set<String>] = [:]
    private var metadataCache: [String: GameMetadataCacheEntry] = [:]
    private var userData: [String: GameUserData] = [:]
    private var scrapeTask: Task<Void, Never>?
    private let client: ScreenScraperClient
    private let igdbClient: IGDBClient

    init() {
        var settings = JSONStore.load(AppSettings.self, from: AppPaths.settings) ?? AppSettings()
        if !AppPaths.isRunningTests {
            // On a Mac that already has SwitchLoader set up, reuse its metadata accounts.
            var imported = false
            if !FileManager.default.fileExists(atPath: AppPaths.settings.path), let credentials = SwitchLoaderImport.credentials() {
                settings.screenScraper = credentials
                imported = true
            }
            if settings.igdb == nil, let credentials = SwitchLoaderImport.igdbCredentials() {
                settings.igdb = credentials
                imported = true
            }
            if imported {
                try? JSONStore.save(settings, to: AppPaths.settings)
            }
        }
        self.settings = settings
        client = ScreenScraperClient(credentials: settings.screenScraper)
        igdbClient = IGDBClient(credentials: settings.igdb ?? IGDBCredentials())

        platforms = JSONStore.load([Platform].self, from: AppPaths.platforms) ?? Self.firstRunPlatforms()
        index = JSONStore.load(LibraryIndex.self, from: AppPaths.libraryIndex) ?? LibraryIndex()
        metadataCache = JSONStore.load([String: GameMetadataCacheEntry].self, from: AppPaths.metadataCache) ?? [:]
        userData = JSONStore.load([String: GameUserData].self, from: AppPaths.userData) ?? [:]
        platformInfo = JSONStore.load([String: PlatformInfo].self, from: AppPaths.platformInfo) ?? [:]
        systems = PlatformInfoService.cachedSystems()

        savePlatforms()
        launcher.onSessionEnded = { [weak self] gameID, seconds in
            self?.recordPlaySession(gameID: gameID, seconds: seconds)
            // In the console view, come back to the front when a game quits so the controller drives the launcher again
            // (macOS only sends controller input to the frontmost app).
            if UserDefaults.standard.string(forKey: "interfaceStyle") != InterfaceStyle.classic.rawValue {
                NSApp.activate()
            }
        }

        rebuildGames()
        // Development hook: `-initialPlatform <id>` opens straight to a platform.
        if let initial = UserDefaults.standard.string(forKey: "initialPlatform"), platform(id: initial) != nil {
            filter = .platform(initial)
        }
        if !AppPaths.isRunningTests, settings.rescanOnLaunch || index.itemsByPlatform.isEmpty {
            rescan()
        }
    }

    // MARK: - Derived state

    var hasScreenScraperAccount: Bool {
        settings.screenScraper.isUsable
    }

    var hasMetadataProvider: Bool {
        !settings.activeProviders.isEmpty
    }

    var sortedPlatforms: [Platform] {
        platforms.sorted { $0.sortOrder < $1.sortOrder }
    }

    func platform(id: String?) -> Platform? {
        guard let id else { return nil }
        return platforms.first { $0.id == id }
    }

    func game(id: String?) -> LibraryGame? {
        guard let id else { return nil }
        return games.first { $0.id == id }
    }

    var selectedPlatform: Platform? {
        if case let .platform(id) = filter {
            return platform(id: id)
        }
        return nil
    }

    func gameCount(platformID: String) -> Int {
        games.lazy.filter { $0.platformID == platformID }.count
    }

    var favoriteCount: Int {
        games.lazy.filter(\.userData.isFavorite).count
    }

    var visibleGames: [LibraryGame] {
        var result: [LibraryGame]
        switch filter {
        case .allGames:
            result = games
        case .favorites:
            result = games.filter(\.userData.isFavorite)
        case .recentlyPlayed:
            result = games.filter { $0.userData.lastPlayed != nil }
        case let .platform(id):
            result = games.filter { $0.platformID == id }
        }

        let query = searchText.trimmed
        if !query.isEmpty {
            result = result.filter { game in
                game.displayTitle.localizedCaseInsensitiveContains(query)
                    || game.title.localizedCaseInsensitiveContains(query)
                    || game.metadata?.genres.contains(where: { $0.localizedCaseInsensitiveContains(query) }) == true
                    || game.metadata?.developers.contains(where: { $0.localizedCaseInsensitiveContains(query) }) == true
            }
        }

        let effectiveSort = filter == .recentlyPlayed && sort == .title ? .recentlyPlayed : sort
        return result.sorted { lhs, rhs in
            switch effectiveSort {
            case .title:
                break
            case .recentlyPlayed:
                if lhs.userData.lastPlayed != rhs.userData.lastPlayed {
                    return (lhs.userData.lastPlayed ?? .distantPast) > (rhs.userData.lastPlayed ?? .distantPast)
                }
            case .mostPlayed:
                if lhs.userData.playTimeSeconds != rhs.userData.playTimeSeconds {
                    return lhs.userData.playTimeSeconds > rhs.userData.playTimeSeconds
                }
            case .releaseDate:
                let left = lhs.metadata?.releaseDate ?? "9999"
                let right = rhs.metadata?.releaseDate ?? "9999"
                if left != right { return left < right }
            case .size:
                if lhs.totalSize != rhs.totalSize { return lhs.totalSize > rhs.totalSize }
            }
            return lhs.displayTitle.localizedStandardCompare(rhs.displayTitle) == .orderedAscending
        }
    }

    // MARK: - Scanning

    func rescan(platformIDs: [String]? = nil) {
        guard !isScanning else { return }
        let targets = platforms.filter { platformIDs?.contains($0.id) ?? true }
        guard !targets.isEmpty else {
            rebuildGames()
            return
        }

        isScanning = true
        statusMessage = "Scanning \(targets.count == 1 ? targets[0].name : "\(targets.count) platforms")…"
        let previous = index.itemsByPlatform
        let excluded = emulatorAppPaths()

        Task.detached(priority: .userInitiated) {
            var results: [String: LibraryScanner.Result] = [:]
            for platform in targets {
                results[platform.id] = LibraryScanner.scan(platform: platform, previous: previous[platform.id] ?? [], excludedAppPaths: excluded)
            }
            let finished = results
            await MainActor.run {
                self.applyScanResults(finished)
            }
        }
    }

    private func applyScanResults(_ results: [String: LibraryScanner.Result]) {
        for (platformID, result) in results where platform(id: platformID) != nil {
            index.itemsByPlatform[platformID] = result.items
            offlinePaths[platformID] = result.offlinePaths
            missingFolders[platformID] = result.missingFolders.isEmpty ? nil : result.missingFolders
        }
        try? JSONStore.save(index, to: AppPaths.libraryIndex)
        isScanning = false
        rebuildGames()

        // New games get artwork straight away, and unmatched games get one try on any newly enabled provider.
        if settings.autoScrapeNewGames, hasMetadataProvider, !isScraping {
            let pending = games.filter { needsScrape($0, retryFailures: false) }
            if !pending.isEmpty {
                scrape(games: pending, force: false)
            }
        }

        let offline = missingFolders.values.reduce(0) { $0 + $1.count }
        statusMessage = "\(games.count) game\(games.count == 1 ? "" : "s")" + (offline > 0 ? " • \(offline) folder\(offline == 1 ? "" : "s") offline" : "")
    }

    private func rebuildGames() {
        let validPlatformIDs = Set(platforms.map(\.id))
        var rebuilt: [LibraryGame] = []
        for platform in platforms {
            let items = index.itemsByPlatform[platform.id] ?? []
            for group in LibraryScanner.group(items: items, platformID: platform.id, offlinePaths: offlinePaths[platform.id] ?? []) {
                let cacheEntry = metadataCache[group.id]
                let user = userData[group.id] ?? GameUserData()
                rebuilt.append(
                    LibraryGame(
                        id: group.id,
                        platformID: platform.id,
                        title: user.customTitle ?? group.title,
                        items: group.items,
                        isAvailable: group.isAvailable,
                        metadata: cacheEntry?.metadata,
                        lookupState: cacheEntry?.state,
                        userData: user
                    )
                )
            }
        }
        games = rebuilt.filter { validPlatformIDs.contains($0.platformID) }
        if let selectedGameID, !games.contains(where: { $0.id == selectedGameID }) {
            self.selectedGameID = nil
        }
    }

    private func replaceGame(_ id: String, _ update: (inout LibraryGame) -> Void) {
        guard let position = games.firstIndex(where: { $0.id == id }) else { return }
        update(&games[position])
    }

    /// Emulator apps referenced by launch commands, so they don't show up as Mac games.
    private func emulatorAppPaths() -> Set<String> {
        let regex = try? NSRegularExpression(pattern: #"(/[^"'\n]*?\.app)(?=/|"|'|\s|$)"#)
        var paths = Set<String>()
        for platform in platforms {
            let command = platform.launchCommand as NSString
            regex?.matches(in: platform.launchCommand, range: NSRange(location: 0, length: command.length)).forEach {
                paths.insert(URL(fileURLWithPath: command.substring(with: $0.range(at: 1))).standardizedFileURL.path)
            }
        }
        return paths
    }

    // MARK: - Platforms

    @discardableResult
    func addPlatform(from preset: PlatformPreset) -> Platform {
        var platform = preset.makePlatform(sortOrder: (platforms.map(\.sortOrder).max() ?? -1) + 1)
        if preset.kind == .macApps {
            platform.folders = Self.defaultMacFolders()
        }
        platforms.append(platform)
        savePlatforms()
        filter = .platform(platform.id)
        return platform
    }

    func updatePlatform(_ platform: Platform) {
        guard let position = platforms.firstIndex(where: { $0.id == platform.id }) else { return }
        let old = platforms[position]
        platforms[position] = platform
        savePlatforms()

        let needsRescan = old.folders != platform.folders
            || old.linkedPaths != platform.linkedPaths
            || old.excludedPaths != platform.excludedPaths
            || old.commandGames != platform.commandGames
            || old.fileExtensions != platform.fileExtensions
            || old.kind != platform.kind
            || (platform.kind == .macApps && old.launchCommand != platform.launchCommand)
        if needsRescan {
            rescan(platformIDs: [platform.id])
        } else {
            rebuildGames()
        }
    }

    func deletePlatform(_ platform: Platform) {
        platforms.removeAll { $0.id == platform.id }
        index.itemsByPlatform[platform.id] = nil
        platformInfo[platform.id] = nil
        missingFolders[platform.id] = nil
        try? JSONStore.save(index, to: AppPaths.libraryIndex)
        try? JSONStore.save(platformInfo, to: AppPaths.platformInfo)
        savePlatforms()
        if filter == .platform(platform.id) {
            filter = .allGames
        }
        rebuildGames()
    }

    func movePlatforms(from source: IndexSet, to destination: Int) {
        var ordered = sortedPlatforms
        ordered.move(fromOffsets: source, toOffset: destination)
        for (order, platform) in ordered.enumerated() {
            if let position = platforms.firstIndex(where: { $0.id == platform.id }) {
                platforms[position].sortOrder = order
            }
        }
        savePlatforms()
    }

    func linkPaths(_ urls: [URL], to platformID: String) {
        guard var platform = platform(id: platformID) else { return }
        for url in urls {
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            if isDirectory.boolValue && url.pathExtension.lowercased() != "app" {
                if !platform.folders.contains(where: { $0.path == url.path }) {
                    platform.folders.append(LibraryFolder(path: url.path, onlyGameApps: platform.kind == .macApps))
                }
            } else {
                if !platform.linkedPaths.contains(url.path) {
                    platform.linkedPaths.append(url.path)
                }
                // Adding a game on purpose undoes an earlier "Hide from Library".
                platform.excludedPaths.removeAll { $0 == url.path }
            }
        }
        updatePlatform(platform)
    }

    /// Adds one game file or app to a platform, optionally with a display title.
    func addGameFile(_ url: URL, to platformID: String, title: String?) {
        linkPaths([url], to: platformID)
        guard let title = title?.trimmed.nilIfEmpty, let platform = platform(id: platformID) else { return }
        let scannedTitle: String
        if url.pathExtension.lowercased() == "app" {
            scannedTitle = MacAppInspector.inspect(appAt: url).map { TitleParser.movingTrailingArticle($0.name) } ?? url.deletingPathExtension().lastPathComponent
        } else {
            scannedTitle = TitleParser.parse(fileName: url.lastPathComponent).title
        }
        let gameID = "\(platform.id)::\(TitleParser.gameKey(for: scannedTitle))"
        updateUserData(gameID) { $0.customTitle = title }
    }

    enum PlatformArtworkKind {
        case logo
        case background
    }

    /// Copies an image into the app's data folder and uses it as the platform's logo or background.
    func setPlatformArtwork(_ kind: PlatformArtworkKind, from source: URL, for platformID: String) throws {
        guard var platform = platform(id: platformID) else { return }
        let directory = AppPaths.customArtwork
            .appendingPathComponent("_platforms", isDirectory: true)
            .appendingPathComponent(Slug.make(platformID), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = kind == .logo ? "logo" : "background"
        let fileExtension = source.pathExtension.isEmpty ? "png" : source.pathExtension.lowercased()
        // A new file name each time so cached thumbnails of the old image aren't reused.
        let destination = directory.appendingPathComponent("\(name)-\(Int(Date().timeIntervalSince1970)).\(fileExtension)")
        try FileManager.default.copyItem(at: source, to: destination)

        let previous = kind == .logo ? platform.customLogoPath : platform.customBackgroundPath
        switch kind {
        case .logo: platform.customLogoPath = destination.path
        case .background: platform.customBackgroundPath = destination.path
        }
        updatePlatform(platform)
        if let previous {
            try? FileManager.default.removeItem(atPath: previous)
        }
    }

    func clearPlatformArtwork(_ kind: PlatformArtworkKind, for platformID: String) {
        guard var platform = platform(id: platformID) else { return }
        let previous = kind == .logo ? platform.customLogoPath : platform.customBackgroundPath
        switch kind {
        case .logo: platform.customLogoPath = nil
        case .background: platform.customBackgroundPath = nil
        }
        updatePlatform(platform)
        if let previous {
            try? FileManager.default.removeItem(atPath: previous)
        }
    }

    /// The best logo for a platform: the user's own, then ScreenScraper's colour wheel logo, then its monochrome logo.
    func platformLogo(for platform: Platform) -> (url: URL, isMonochrome: Bool)? {
        if let custom = platform.customLogoURL, FileManager.default.fileExists(atPath: custom.path) {
            return (custom, false)
        }
        let info = platformInfo[platform.id]
        if let wheel = info?.wheelURL {
            return (wheel, false)
        }
        if let monochrome = info?.monochromeLogoURL {
            return (monochrome, true)
        }
        return nil
    }

    func platformBackgroundURL(for platform: Platform) -> URL? {
        if let custom = platform.customBackgroundURL, FileManager.default.fileExists(atPath: custom.path) {
            return custom
        }
        let info = platformInfo[platform.id]
        return info?.fanartURL ?? info?.illustrationURL
    }

    /// Adds a named game to a command platform.
    func addCommandGame(_ entry: CommandGameEntry, to platformID: String) {
        guard var platform = platform(id: platformID), platform.kind == .commands else { return }
        platform.commandGames.append(entry)
        updatePlatform(platform)
    }

    func hide(_ game: LibraryGame) {
        guard var platform = platform(id: game.platformID) else { return }
        let paths = game.items.map(\.path)
        platform.linkedPaths.removeAll { paths.contains($0) }
        platform.excludedPaths += paths.filter { platform.contains(pathInFolder: $0) && !platform.excludedPaths.contains($0) }
        updatePlatform(platform)
    }

    private func savePlatforms() {
        try? JSONStore.save(platforms, to: AppPaths.platforms)
    }

    private static func firstRunPlatforms() -> [Platform] {
        var result: [Platform] = []
        if let mac = PlatformPreset.preset(id: "mac") {
            var platform = mac.makePlatform(sortOrder: 0)
            platform.folders = defaultMacFolders()
            result.append(platform)
        }
        if let psx = PlatformPreset.preset(id: "psx") {
            var platform = psx.makePlatform(sortOrder: 1)
            // Where the existing PS1 Launcher wrapper apps point.
            platform.folders = [LibraryFolder(path: "/Volumes/512gb USB/Playstation")]
            result.append(platform)
        }
        return result
    }

    private static func defaultMacFolders() -> [LibraryFolder] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            URL(fileURLWithPath: "/Applications"),
            home.appendingPathComponent("Applications"),
            home.appendingPathComponent("Library/Application Support/Steam/steamapps/common")
        ]
        return candidates
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .map { LibraryFolder(path: $0.path, onlyGameApps: true) }
    }

    /// Every app in the usual locations, for the Find Mac Games picker.
    nonisolated func discoverMacApps(additionalFolders: [String]) async -> [MacAppInspector.AppInfo] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let folders = [
            "/Applications",
            home.appendingPathComponent("Applications").path,
            home.appendingPathComponent("Library/Application Support/Steam/steamapps/common").path
        ] + additionalFolders
        let excluded = await MainActor.run { emulatorAppPaths() }

        return await Task.detached(priority: .userInitiated) {
            var seen = Set<String>()
            var apps: [MacAppInspector.AppInfo] = []
            for folder in folders where FileManager.default.fileExists(atPath: folder) {
                for url in MacAppInspector.apps(in: URL(fileURLWithPath: folder)) {
                    let path = url.standardizedFileURL.path
                    guard !excluded.contains(path), seen.insert(path).inserted, let info = MacAppInspector.inspect(appAt: url) else { continue }
                    apps.append(info)
                }
            }
            return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }.value
    }

    // MARK: - Settings & ScreenScraper

    func saveSettings(_ newSettings: AppSettings) {
        var sanitized = newSettings
        sanitized.screenScraper = newSettings.screenScraper.trimmedCopy
        sanitized.igdb = newSettings.igdb?.trimmedCopy
        settings = sanitized
        try? JSONStore.save(sanitized, to: AppPaths.settings)
        let credentials = sanitized.screenScraper
        let igdbCredentials = sanitized.igdb ?? IGDBCredentials()
        Task {
            await client.update(credentials: credentials)
            await igdbClient.update(credentials: igdbCredentials)
        }
    }

    func testIGDB(_ credentials: IGDBCredentials) async throws -> String {
        guard credentials.trimmedCopy.isUsable else { throw IGDBError.missingCredentials }
        return try await IGDBClient(credentials: credentials).testConnection()
    }

    func testScreenScraper(_ credentials: ScreenScraperCredentials) async throws -> String {
        let testClient = ScreenScraperClient(credentials: credentials)
        guard credentials.trimmedCopy.isUsable else { throw ScreenScraperError.missingCredentials }
        let info = try await testClient.accountInfo()
        guard let username = info.username else {
            return "Developer credentials accepted. Add your member login for higher limits."
        }
        var lines = ["Connected as \(username)."]
        if let today = info.requestsToday, let max = info.maxRequestsPerDay {
            lines.append("Requests today: \(today.formatted()) of \(max.formatted()).")
        }
        lines.append("Parallel threads allowed: \(info.maxThreads).")
        return lines.joined(separator: "\n")
    }

    func downloadMedia(_ url: URL) async throws -> Data {
        try await client.download(url)
    }

    /// Downloads the scanned game manual once and opens it in the default PDF viewer.
    func openManual(for game: LibraryGame) async {
        guard let remote = game.metadata?.manualURL else { return }
        let destination = AppPaths.gameMediaDirectory(gameID: game.id).appendingPathComponent("manual.pdf")
        do {
            if !FileManager.default.fileExists(atPath: destination.path) {
                let data = try await client.download(remote)
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: destination, options: .atomic)
            }
            NSWorkspace.shared.open(destination)
        } catch {
            alert = LaunchFailure(title: "Couldn't open the manual", message: error.localizedDescription)
        }
    }

    func refreshSystems() async throws {
        systems = try await PlatformInfoService.refreshSystems(client: client)
    }

    // MARK: - Scraping

    var isScraping: Bool {
        scrapeTask != nil
    }

    /// Scrapes games that still need metadata. `force` re-scrapes everything from scratch.
    func scrape(platformID: String? = nil, force: Bool = false) {
        let targets = games.filter { game in
            guard platformID == nil || game.platformID == platformID else { return false }
            return force || needsScrape(game, retryFailures: true)
        }
        scrape(games: targets, force: force)
    }

    /// A game needs scraping if it was never tried, failed, or has gaps that a provider it hasn't asked yet could fill.
    private func needsScrape(_ game: LibraryGame, retryFailures: Bool) -> Bool {
        guard let entry = metadataCache[game.id] else { return true }
        let hasUntriedProvider = !settings.activeProviders.subtracting(entry.providersTried).isEmpty
        switch entry.state {
        case .success:
            // Matches from before video snaps were downloaded get their media refreshed once.
            return entry.needsMediaRefresh || (hasUntriedProvider && (entry.metadata?.isMissingKeyArtwork ?? true))
        case .noMatch:
            return hasUntriedProvider
        case .failed:
            // Automatic runs don't hammer a provider that keeps failing; give it a few hours.
            return hasUntriedProvider || retryFailures || entry.attemptedAt < Date().addingTimeInterval(-6 * 3600)
        }
    }

    private func makeScraper() -> MetadataScraper {
        let active = settings.activeProviders
        return MetadataScraper(
            screenScraper: active.contains(.screenScraper) ? client : nil,
            igdb: active.contains(.igdb) ? igdbClient : nil,
            settings: settings
        )
    }

    func scrape(games targets: [LibraryGame], force: Bool = true) {
        guard scrapeTask == nil else { return }
        guard hasMetadataProvider else {
            alert = LaunchFailure(title: "Metadata account needed", message: "Add a ScreenScraper or IGDB account in Settings (⌘,) to fetch artwork and details.")
            return
        }
        let cache = metadataCache
        let jobs: [(LibraryGame, Platform, GameMetadataCacheEntry?)] = targets.compactMap { game in
            guard let platform = platform(id: game.platformID) else { return nil }
            let target = scrapingTarget(game, platform: platform)
            return (target.game, target.platform, cache[game.id])
        }
        guard !jobs.isEmpty else {
            statusMessage = "Everything is already scraped."
            return
        }

        scrapeProgress = ScrapeProgress(total: jobs.count)
        let scraper = makeScraper()
        let client = client
        let usesScreenScraper = scraper.screenScraper != nil

        scrapeTask = Task { [weak self] in
            var threads = 4
            if usesScreenScraper {
                _ = try? await client.accountInfo()
                threads = min(4, max(1, await client.allowedThreads))
            }

            await withTaskGroup(of: (String, GameMetadataCacheEntry).self) { group in
                var iterator = jobs.makeIterator()
                var running = 0

                @MainActor func startNext() -> Bool {
                    guard let (game, platform, existing) = iterator.next() else { return false }
                    self?.scrapeProgress?.currentTitle = game.title
                    group.addTask { (game.id, await scraper.scrape(game: game, platform: platform, existing: existing, force: force)) }
                    return true
                }

                while running < threads, startNext() {
                    running += 1
                }
                while let (gameID, entry) = await group.next() {
                    running -= 1
                    self?.recordScrapeResult(gameID: gameID, entry: entry)
                    if Task.isCancelled {
                        group.cancelAll()
                        break
                    }
                    if startNext() {
                        running += 1
                    }
                }
            }
            self?.finishScrape()
        }
    }

    /// Re-downloads artwork and video snaps for every matched game, keeping the same matches (reloaded by ID).
    func refreshAllMedia(platformID: String? = nil) {
        for (id, entry) in metadataCache where entry.state == .success {
            guard platformID == nil || id.hasPrefix("\(platformID!)::") else { continue }
            metadataCache[id]?.mediaVersion = 1
        }
        let targets = games.filter { platformID == nil || $0.platformID == platformID }
            .filter { needsScrape($0, retryFailures: true) }
        scrape(games: targets, force: false)
    }

    func cancelScrape() {
        scrapeTask?.cancel()
    }

    private func recordScrapeResult(gameID: String, entry: GameMetadataCacheEntry) {
        metadataCache[gameID] = entry
        replaceGame(gameID) { game in
            game.lookupState = entry.state
            if entry.state == .success {
                game.metadata = entry.metadata
            }
        }

        guard var progress = scrapeProgress else { return }
        progress.completed += 1
        switch entry.state {
        case .success: progress.matched += 1
        case .noMatch: progress.missed += 1
        case .failed:
            progress.failed += 1
            progress.lastError = entry.message
        }
        scrapeProgress = progress

        if progress.completed % 5 == 0 {
            saveMetadataCache()
        }
    }

    private func finishScrape() {
        saveMetadataCache()
        if let progress = scrapeProgress {
            var summary = "Scraped \(progress.completed) of \(progress.total): \(progress.matched) matched"
            if progress.missed > 0 { summary += ", \(progress.missed) not found" }
            if progress.failed > 0 { summary += ", \(progress.failed) failed" }
            statusMessage = summary
            if progress.failed > 0, progress.matched == 0, let error = progress.lastError {
                alert = LaunchFailure(title: "Scraping failed", message: error)
            }
        }
        scrapeProgress = nil
        scrapeTask = nil
    }

    /// For command games, scrape with the entry's own search title and systems (e.g. Pokémon Gold on Game Boy Color).
    func scrapingTarget(_ game: LibraryGame, platform: Platform) -> (game: LibraryGame, platform: Platform) {
        guard platform.kind == .commands,
              let item = game.items.first(where: { $0.kind == .command }),
              let entry = platform.commandGame(forItemPath: item.path)
        else {
            return (game, platform)
        }
        var searchGame = game
        if game.userData.customTitle == nil, let searchTitle = entry.searchTitle?.trimmed.nilIfEmpty {
            searchGame.title = searchTitle
        }
        return (searchGame, platform.scrapingContext(for: entry))
    }

    /// The title Fix Match starts with.
    func suggestedSearchTitle(for game: LibraryGame) -> String {
        guard let platform = platform(id: game.platformID) else { return game.title }
        return game.userData.customTitle ?? scrapingTarget(game, platform: platform).game.title
    }

    func searchMatches(query: String, for game: LibraryGame, provider: MetadataProvider) async throws -> [GameMetadataMatch] {
        guard let platform = platform(id: game.platformID) else { return [] }
        return try await makeScraper().searchMatches(query: query, platform: scrapingTarget(game, platform: platform).platform, provider: provider)
    }

    func applyMatch(_ match: GameMetadataMatch, to game: LibraryGame) async throws {
        guard let platform = platform(id: game.platformID) else { return }
        let entry = try await makeScraper().apply(match: match, to: game, platform: platform)
        recordScrapeResult(gameID: game.id, entry: entry)
        saveMetadataCache()
        statusMessage = "Matched \(game.title) to \(entry.metadata?.matchedTitle ?? match.title)."
    }

    func clearMetadata(for game: LibraryGame) {
        metadataCache[game.id] = nil
        try? FileManager.default.removeItem(at: AppPaths.gameMediaDirectory(gameID: game.id))
        replaceGame(game.id) {
            $0.metadata = nil
            $0.lookupState = nil
        }
        saveMetadataCache()
    }

    private func saveMetadataCache() {
        try? JSONStore.save(metadataCache, to: AppPaths.metadataCache)
    }

    // MARK: - Platform info

    func fetchPlatformInfo(_ platform: Platform) {
        guard !fetchingPlatformInfo.contains(platform.id) else { return }
        fetchingPlatformInfo.insert(platform.id)
        let client = hasScreenScraperAccount ? client : nil
        let region = settings.preferredRegion

        Task {
            defer { fetchingPlatformInfo.remove(platform.id) }
            do {
                let info = try await PlatformInfoService.fetchInfo(for: platform, client: client, region: region)
                platformInfo[platform.id] = info
                try? JSONStore.save(platformInfo, to: AppPaths.platformInfo)
                systems = PlatformInfoService.cachedSystems()
            } catch {
                alert = LaunchFailure(title: "Couldn't fetch platform info", message: error.localizedDescription)
            }
        }
    }

    // MARK: - Playing

    /// Set by the big screen launch panel. Returns true when it has taken over starting the game.
    var presentLaunch: ((LibraryGame, LibraryItem?, Platform) -> Bool)?

    func play(_ game: LibraryGame, item: LibraryItem? = nil) {
        guard let platform = platform(id: game.platformID) else { return }
        if !launcher.isRunning(game.id), presentLaunch?(game, item, platform) == true {
            return
        }
        launch(game, item: item, platform: platform, windowed: false)
    }

    func launch(_ game: LibraryGame, item: LibraryItem?, platform: Platform, windowed: Bool) {
        launcher.launch(game: game, item: item, platform: platform, windowed: windowed)
        guard launcher.isRunning(game.id) else { return }
        updateUserData(game.id) {
            $0.lastPlayed = Date()
            $0.playCount += 1
        }
    }

    private func recordPlaySession(gameID: String, seconds: TimeInterval) {
        guard seconds > 0 else { return }
        updateUserData(gameID) { $0.playTimeSeconds += seconds }
    }

    // MARK: - Per-game settings

    func toggleFavorite(_ game: LibraryGame) {
        updateUserData(game.id) { $0.isFavorite.toggle() }
    }

    func setPreferredItem(_ item: LibraryItem?, for game: LibraryGame) {
        updateUserData(game.id) { $0.preferredItemPath = item?.path }
    }

    func setLaunchOverride(_ command: String?, for game: LibraryGame) {
        updateUserData(game.id) { $0.launchCommandOverride = command?.trimmed.nilIfEmpty }
    }

    func setCustomTitle(_ title: String?, for game: LibraryGame) {
        updateUserData(game.id) { $0.customTitle = title?.trimmed.nilIfEmpty }
        rebuildGames()
    }

    func setCustomArtwork(_ kind: CustomArtworkKind, from source: URL, for game: LibraryGame) throws {
        let directory = AppPaths.customArtwork.appendingPathComponent(Slug.make(game.id), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileExtension = source.pathExtension.isEmpty ? "png" : source.pathExtension.lowercased()
        // A fresh file name so cached thumbnails of the old image aren't reused.
        let destination = directory.appendingPathComponent("\(kind.rawValue)-\(Int(Date().timeIntervalSince1970)).\(fileExtension)")

        if source.isFileURL {
            try FileManager.default.copyItem(at: source, to: destination)
        } else {
            let data = try Data(contentsOf: source)
            try data.write(to: destination, options: .atomic)
        }

        let previous = customArtworkPath(kind, in: userData[game.id] ?? GameUserData())
        updateUserData(game.id) { data in
            switch kind {
            case .cover: data.customCoverPath = destination.path
            case .hero: data.customHeroPath = destination.path
            case .logo: data.customLogoPath = destination.path
            }
        }
        if let previous {
            try? FileManager.default.removeItem(atPath: previous)
        }
    }

    func clearCustomArtwork(_ kind: CustomArtworkKind, for game: LibraryGame) {
        if let previous = customArtworkPath(kind, in: userData[game.id] ?? GameUserData()) {
            try? FileManager.default.removeItem(atPath: previous)
        }
        updateUserData(game.id) { data in
            switch kind {
            case .cover: data.customCoverPath = nil
            case .hero: data.customHeroPath = nil
            case .logo: data.customLogoPath = nil
            }
        }
    }

    private func customArtworkPath(_ kind: CustomArtworkKind, in data: GameUserData) -> String? {
        switch kind {
        case .cover: data.customCoverPath
        case .hero: data.customHeroPath
        case .logo: data.customLogoPath
        }
    }

    private func updateUserData(_ gameID: String, _ update: (inout GameUserData) -> Void) {
        var data = userData[gameID] ?? GameUserData()
        update(&data)
        userData[gameID] = data.isEmpty ? nil : data
        replaceGame(gameID) { $0.userData = data }
        try? JSONStore.save(userData, to: AppPaths.userData)
    }

    // MARK: - Finder

    func reveal(_ item: LibraryItem) {
        guard item.kind != .command else { return }
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    /// The command a game will run, for display and editing.
    func effectiveLaunchCommand(for game: LibraryGame) -> String? {
        guard let platform = platform(id: game.platformID) else { return nil }
        return GameLauncher.effectiveCommand(game: game, item: game.primaryItem, platform: platform)
    }

    func reveal(path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}
