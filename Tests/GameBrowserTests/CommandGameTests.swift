import XCTest
@testable import GameBrowser

@MainActor
final class CommandGameTests: XCTestCase {
    private var dataDirectory: URL!

    override func setUp() async throws {
        dataDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("GameBrowserCommandTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        setenv("GAMEBROWSER_DATA_DIR", dataDirectory.path, 1)
    }

    override func tearDown() async throws {
        unsetenv("GAMEBROWSER_DATA_DIR")
        try? FileManager.default.removeItem(at: dataDirectory)
    }

    private func gen2Platform(command: String? = nil) -> Platform {
        var platform = PlatformPreset.preset(id: "gen2recomped")!.makePlatform(sortOrder: 0)
        if let command { platform.launchCommand = command }
        return platform
    }

    private func game(for entry: CommandGameEntry, on platform: Platform, override: String? = nil) -> LibraryGame {
        var userData = GameUserData()
        userData.launchCommandOverride = override
        let items = LibraryScanner.scan(platform: platform, previous: [], excludedAppPaths: []).items.filter { $0.path == entry.itemPath(platformID: platform.id) }
        return LibraryGame(id: "\(platform.id)::\(Slug.make(entry.title))", platformID: platform.id, title: entry.title, items: items, isAvailable: true, userData: userData)
    }

    func testPresetBuildsTheGen2RecompedCommand() throws {
        let platform = gen2Platform()
        XCTAssertEqual(platform.commandGames.map(\.value), ["red", "blue", "yellow", "gold", "silver", "crystal", "prism", "polishedcrystal", "emerald"])

        let gold = try XCTUnwrap(platform.commandGames.first { $0.value == "gold" })
        let command = LaunchCommandBuilder.build(template: platform.launchCommand, file: nil, title: gold.title, value: gold.value)
        XCTAssertEqual(command, #"POKEPORT_VERSION='gold' POKEPORT_IMPORT_ROM=/dev/null "/Applications/Gen2Recomped.app/Contents/MacOS/love" "/Applications/Gen2Recomped.app/Contents/Resources/game.love""#)
    }

    func testScannerListsEntriesAsCommandItems() {
        let platform = gen2Platform()
        let result = LibraryScanner.scan(platform: platform, previous: [], excludedAppPaths: [])
        XCTAssertEqual(result.items.count, 9)
        XCTAssertTrue(result.items.allSatisfy { $0.kind == .command })
        XCTAssertEqual(result.items.first?.title, "Pokémon Red")
    }

    func testCommandPrecedenceGameThenEntryThenPlatform() throws {
        var platform = gen2Platform(command: "platform {value}")
        platform.commandGames[1].launchCommand = "entry {value}"
        let red = platform.commandGames[0]
        let blue = platform.commandGames[1]

        XCTAssertEqual(GameLauncher.effectiveCommand(game: game(for: red, on: platform), item: game(for: red, on: platform).primaryItem, platform: platform), "platform {value}")
        XCTAssertEqual(GameLauncher.effectiveCommand(game: game(for: blue, on: platform), item: game(for: blue, on: platform).primaryItem, platform: platform), "entry {value}")

        let overridden = game(for: blue, on: platform, override: "game {value}")
        XCTAssertEqual(GameLauncher.effectiveCommand(game: overridden, item: overridden.primaryItem, platform: platform), "game {value}")
    }

    func testMacAppsOpenDirectlyUnlessOverridden() {
        let app = GameBrowser.LibraryItem(path: "/Applications/Hades II.app", title: "Hades II", kind: .app, size: 1, discNumber: nil, tags: [], bundleIdentifier: nil)
        let platform = PlatformPreset.preset(id: "mac")!.makePlatform(sortOrder: 0)
        var hades = LibraryGame(id: "mac::hades-ii", platformID: platform.id, title: "Hades II", items: [app], isAvailable: true, userData: GameUserData())
        XCTAssertNil(GameLauncher.effectiveCommand(game: hades, item: app, platform: platform))

        hades.userData.launchCommandOverride = #"open -a "Hades II" --args -windowed"#
        XCTAssertEqual(GameLauncher.effectiveCommand(game: hades, item: app, platform: platform), #"open -a "Hades II" --args -windowed"#)
    }

    func testExecutableCheckSkipsEnvironmentAssignments() {
        XCTAssertNil(LaunchCommandBuilder.executableProblem(in: #"POKEPORT_VERSION={value} POKEPORT_IMPORT_ROM=/dev/null "/bin/echo" hi"#))
        XCTAssertEqual(
            LaunchCommandBuilder.executableProblem(in: #"FOO="a b" "/Applications/Nope.app/Contents/MacOS/love" x"#),
            "Not found: /Applications/Nope.app/Contents/MacOS/love"
        )
    }

    func testLaunchingPassesValueToTheProgram() async throws {
        var platform = gen2Platform()
        // Stand-in for love: print the variables Gen2Recomped reads.
        platform.launchCommand = #"POKEPORT_VERSION={value} POKEPORT_IMPORT_ROM=/dev/null /bin/sh -c 'echo "version=$POKEPORT_VERSION import=$POKEPORT_IMPORT_ROM"'"#
        let crystal = try XCTUnwrap(platform.commandGames.first { $0.value == "crystal" })
        let target = game(for: crystal, on: platform)

        let launcher = GameLauncher()
        let ended = expectation(description: "session ended")
        launcher.onSessionEnded = { _, _ in ended.fulfill() }
        launcher.launch(game: target, item: nil, platform: platform)
        XCTAssertTrue(launcher.isRunning(target.id))
        await fulfillment(of: [ended], timeout: 10)

        XCTAssertNil(launcher.lastFailure)
        let log = try String(contentsOf: AppPaths.launchLog, encoding: .utf8)
        XCTAssertTrue(log.contains("version=crystal import=/dev/null"), log)
    }

    func testCommandGamesKeepTheirOwnTitle() {
        let platform = gen2Platform()
        var gold = game(for: platform.commandGames[3], on: platform)
        gold.metadata = GameMetadata(
            provider: "ScreenScraper", providerID: "1", systemID: 10, matchedTitle: "Pokémon Gold Version", matchedBy: nil,
            summary: nil, releaseDate: nil, platformName: nil, ageRating: nil, score: nil, players: nil, genres: [],
            developers: [], publishers: [], aliases: [], coverImageURL: nil, cover3DImageURL: nil, logoImageURL: nil,
            heroImageURL: nil, bannerImageURL: nil, screenshotImageURLs: [], videoURL: nil, manualURL: nil,
            youtubeURL: nil, sourceIDs: nil, igdbPageURL: nil
        )
        XCTAssertEqual(gold.displayTitle, "Pokémon Gold")
    }

    func testEntrySystemsAreUsedForScraping() {
        let platform = gen2Platform()
        let emerald = platform.commandGames.first { $0.value == "emerald" }!
        let context = platform.scrapingContext(for: emerald)
        XCTAssertEqual(context.screenScraperSystemID, 12)
        XCTAssertEqual(context.igdbPlatformIDs, [24])
    }
}
