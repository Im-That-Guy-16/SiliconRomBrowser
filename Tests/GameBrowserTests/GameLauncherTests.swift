import XCTest
@testable import GameBrowser

@MainActor
final class GameLauncherTests: XCTestCase {
    private var dataDirectory: URL!

    override func setUp() async throws {
        dataDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("GameBrowserTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        setenv("GAMEBROWSER_DATA_DIR", dataDirectory.path, 1)
    }

    override func tearDown() async throws {
        unsetenv("GAMEBROWSER_DATA_DIR")
        try? FileManager.default.removeItem(at: dataDirectory)
    }

    private func disc(_ number: Int) throws -> GameBrowser.LibraryItem {
        let url = dataDirectory.appendingPathComponent("Metal Gear Solid (Europe) (Disc \(number)).chd")
        try Data("disc".utf8).write(to: url)
        return GameBrowser.LibraryItem(path: url.path, title: "Metal Gear Solid", kind: .file, size: 4, discNumber: number, tags: ["Europe"], bundleIdentifier: nil)
    }

    func testMultiDiscGameLaunchesGeneratedPlaylist() async throws {
        let game = LibraryGame(id: "psx::metal-gear-solid", platformID: "psx", title: "Metal Gear Solid", items: [try disc(2), try disc(1)], isAvailable: true, userData: GameUserData())
        let platform = Platform(id: "psx", name: "PlayStation", shortName: "PS1", kind: .emulated, fileExtensions: ["chd"], launchCommand: "cat {file}", multiDiscMode: .m3uPlaylist)

        let launcher = GameLauncher()
        let ended = expectation(description: "session ended")
        var playedSeconds: TimeInterval?
        launcher.onSessionEnded = { gameID, seconds in
            XCTAssertEqual(gameID, game.id)
            playedSeconds = seconds
            ended.fulfill()
        }

        launcher.launch(game: game, item: nil, platform: platform)
        XCTAssertTrue(launcher.isRunning(game.id))
        await fulfillment(of: [ended], timeout: 10)

        XCTAssertNotNil(playedSeconds)
        XCTAssertNil(launcher.lastFailure)

        let playlist = AppPaths.playlists.appendingPathComponent("psx-metal-gear-solid.m3u")
        let lines = try String(contentsOf: playlist, encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.map { URL(fileURLWithPath: $0).lastPathComponent }, [
            "Metal Gear Solid (Europe) (Disc 1).chd",
            "Metal Gear Solid (Europe) (Disc 2).chd"
        ])

        // `cat` printed the playlist into the launch log, proving the emulator would receive the .m3u path.
        let log = try String(contentsOf: AppPaths.launchLog, encoding: .utf8)
        XCTAssertTrue(log.contains("(Disc 2).chd"))
    }

    func testFailingCommandReportsError() async throws {
        let game = LibraryGame(id: "psx::broken", platformID: "psx", title: "Broken", items: [try disc(1)], isAvailable: true, userData: GameUserData())
        let platform = Platform(id: "psx", name: "PlayStation", shortName: "PS1", kind: .emulated, fileExtensions: ["chd"], launchCommand: "/nonexistent/emulator {file}")

        let launcher = GameLauncher()
        let ended = expectation(description: "session ended")
        launcher.onSessionEnded = { _, _ in ended.fulfill() }
        launcher.launch(game: game, item: nil, platform: platform)
        await fulfillment(of: [ended], timeout: 10)

        // Give the main-actor failure update a moment after the session callback.
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNotNil(launcher.lastFailure)
        XCTAssertTrue(launcher.lastFailure?.message.contains("no such file") == true, launcher.lastFailure?.message ?? "")
    }

    func testStopForceQuitsAGameThatIgnoresQuit() async throws {
        let game = LibraryGame(id: "psx::stubborn", platformID: "psx", title: "Stubborn", items: [try disc(1)], isAvailable: true, userData: GameUserData())
        // Ignores SIGTERM like an emulator stuck on an error dialog.
        let platform = Platform(id: "psx", name: "PlayStation", shortName: "PS1", kind: .emulated, fileExtensions: ["chd"], launchCommand: "trap '' TERM; sleep 30")

        let launcher = GameLauncher()
        let ended = expectation(description: "session ended")
        launcher.onSessionEnded = { _, _ in ended.fulfill() }
        launcher.launch(game: game, item: nil, platform: platform)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(launcher.isRunning(game.id))

        let stoppedAt = Date()
        launcher.stop(game.id, forceAfter: .milliseconds(500))
        await fulfillment(of: [ended], timeout: 5)
        XCTAssertFalse(launcher.isRunning(game.id))
        XCTAssertLessThan(Date().timeIntervalSince(stoppedAt), 3)
    }

    func testMissingFileIsReportedWithoutRunning() throws {
        let item = GameBrowser.LibraryItem(path: "/Volumes/Unplugged/game.chd", title: "Game", kind: .file, size: 1, discNumber: nil, tags: [], bundleIdentifier: nil)
        let game = LibraryGame(id: "psx::game", platformID: "psx", title: "Game", items: [item], isAvailable: false, userData: GameUserData())
        let platform = Platform(id: "psx", name: "PlayStation", shortName: "PS1", kind: .emulated, fileExtensions: ["chd"], launchCommand: "cat {file}")

        let launcher = GameLauncher()
        launcher.launch(game: game, item: nil, platform: platform)
        XCTAssertFalse(launcher.isRunning(game.id))
        XCTAssertEqual(launcher.lastFailure?.title, "Game is offline")
    }
}
