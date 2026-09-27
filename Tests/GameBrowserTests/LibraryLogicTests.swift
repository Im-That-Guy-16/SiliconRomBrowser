import XCTest
@testable import GameBrowser

final class TitleParserTests: XCTestCase {
    func testStripsRegionTagsAndReadsDisc() {
        let parsed = TitleParser.parse(fileName: "Final Fantasy IX (Europe) (Disc 1).chd")
        XCTAssertEqual(parsed.title, "Final Fantasy IX")
        XCTAssertEqual(parsed.discNumber, 1)
        XCTAssertEqual(parsed.tags, ["Europe"])
    }

    func testDiscOfTotalAndBrackets() {
        let parsed = TitleParser.parse(fileName: "Metal Gear Solid [Disc 2 of 2] [SLES-01734].cue")
        XCTAssertEqual(parsed.title, "Metal Gear Solid")
        XCTAssertEqual(parsed.discNumber, 2)
    }

    func testLooseDiscSuffix() {
        let parsed = TitleParser.parse(fileName: "Parasite_Eve_CD2.bin")
        XCTAssertEqual(parsed.title, "Parasite Eve")
        XCTAssertEqual(parsed.discNumber, 2)
    }

    func testTrailingArticleMovesToFront() {
        XCTAssertEqual(TitleParser.parse(fileName: "Legend of Zelda, The - A Link to the Past (USA).sfc").title, "The Legend of Zelda - A Link to the Past")
    }

    func testTitleWithoutTagsIsUnchanged() {
        let parsed = TitleParser.parse(fileName: "Crash Bandicoot.iso")
        XCTAssertEqual(parsed.title, "Crash Bandicoot")
        XCTAssertNil(parsed.discNumber)
    }

    func testWordContainingCDIsNotADisc() {
        XCTAssertNil(TitleParser.parse(fileName: "Arcade Classics.zip").discNumber)
    }
}

final class LibraryGroupingTests: XCTestCase {
    private func item(_ name: String, kind: LibraryItemKind = .file) -> GameBrowser.LibraryItem {
        let parsed = TitleParser.parse(fileName: name)
        return GameBrowser.LibraryItem(path: "/Games/\(name)", title: parsed.title, kind: kind, size: 10, discNumber: kind == .playlist ? nil : parsed.discNumber, tags: parsed.tags, bundleIdentifier: nil)
    }

    func testDiscsAndPlaylistBecomeOneGame() {
        let items = [
            item("Final Fantasy VII (Europe) (Disc 2).chd"),
            item("Final Fantasy VII (Europe) (Disc 1).chd"),
            item("Final Fantasy VII (Europe).m3u", kind: .playlist),
            item("Crash Bandicoot (Europe).chd")
        ]
        let groups = LibraryScanner.group(items: items, platformID: "psx", offlinePaths: [])
        XCTAssertEqual(groups.count, 2)

        let ff7 = try! XCTUnwrap(groups.first { $0.title == "Final Fantasy VII" })
        XCTAssertEqual(ff7.items.first?.kind, .playlist)
        XCTAssertEqual(ff7.items.compactMap(\.discNumber), [1, 2])
        XCTAssertEqual(ff7.id, "psx::final-fantasy-vii")

        let game = LibraryGame(id: ff7.id, platformID: "psx", title: ff7.title, items: ff7.items, isAvailable: true, userData: GameUserData())
        XCTAssertTrue(game.isMultiDisc)
        XCTAssertEqual(game.primaryItem?.kind, .playlist)
        XCTAssertEqual(game.totalSize, 20, "playlist size must not be double counted")
    }

    func testOfflineGame() {
        let items = [item("Tekken 3 (Europe).chd")]
        let groups = LibraryScanner.group(items: items, platformID: "psx", offlinePaths: [items[0].path])
        XCTAssertEqual(groups.first?.isAvailable, false)
    }

    func testCueHidesBinCompanions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["Tomba (USA).cue", "Tomba (USA) (Track 1).bin", "Tomba (USA) (Track 2).bin", "Loose Game.iso"] {
            try Data("x".utf8).write(to: directory.appendingPathComponent(name))
        }

        let items = LibraryScanner.romItems(in: directory, extensions: ["cue", "bin", "iso"])
        XCTAssertEqual(Set(items.map(\.fileName)), ["Tomba (USA).cue", "Loose Game.iso"])
    }
}

final class LaunchCommandTests: XCTestCase {
    func testPlaceholdersAreShellQuoted() {
        let file = URL(fileURLWithPath: "/Volumes/512gb USB/Playstation/Tony Hawk's Pro Skater (Europe).chd")
        let command = LaunchCommandBuilder.build(
            template: #""/Applications/DuckStation.app/Contents/MacOS/DuckStation" -batch -- {file}"#,
            file: file,
            title: "Tony Hawk's Pro Skater"
        )
        XCTAssertEqual(command, #""/Applications/DuckStation.app/Contents/MacOS/DuckStation" -batch -- '/Volumes/512gb USB/Playstation/Tony Hawk'\''s Pro Skater (Europe).chd'"#)
    }

    func testUserQuotedPlaceholderIsNotDoubleQuoted() {
        let command = LaunchCommandBuilder.build(template: #"mame -rompath "{dir}" {name}"#, file: URL(fileURLWithPath: "/roms/mame/sf2.zip"), title: "Street Fighter II")
        XCTAssertEqual(command, "mame -rompath '/roms/mame' 'sf2'")
    }

    func testCommandActuallyRunsWithQuotedPath() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Game Browser 'test' (Disc 1).txt")
        try Data("ok".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-c", LaunchCommandBuilder.build(template: "cat {file}", file: file, title: "")]
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8), "ok")
    }

    func testExecutableCheck() {
        XCTAssertNil(LaunchCommandBuilder.executableProblem(in: #""/bin/echo" {file}"#))
        XCTAssertNotNil(LaunchCommandBuilder.executableProblem(in: #""/Applications/Nope.app/Contents/MacOS/Nope" {file}"#))
        XCTAssertNil(LaunchCommandBuilder.executableProblem(in: "mame {name}"), "PATH lookups can't be checked up front")
    }
}

final class TitleMatcherTests: XCTestCase {
    func testRomanNumeralsMatchNumbers() {
        XCTAssertEqual(TitleMatcher.score(["Final Fantasy 9"], against: "Final Fantasy IX"), 1)
    }

    func testSequelDoesNotMatchOriginal() {
        XCTAssertLessThan(TitleMatcher.score(["Hades"], against: "Hades II"), 0.6)
    }

    func testPunctuationAndArticlesIgnored() {
        XCTAssertEqual(TitleMatcher.score(["Legend of Zelda: Ocarina of Time"], against: "The Legend of Zelda - Ocarina of Time"), 1)
    }
}

final class ScreenScraperParsingTests: XCTestCase {
    private func fixtureGame() throws -> SSGame {
        let url = try XCTUnwrap(TestFixtures.url(named: "jeuInfos-ff9"))
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let game = (object?["response"] as? [String: Any])?["jeu"] as? [String: Any]
        return try XCTUnwrap(SSGame(dictionary: try XCTUnwrap(game)))
    }

    func testMetadataFromRealResponse() throws {
        let metadata = try fixtureGame().metadata(region: .europe, language: "en")
        XCTAssertEqual(metadata.providerID, "19256")
        XCTAssertEqual(metadata.systemID, 57)
        XCTAssertEqual(metadata.matchedTitle, "Final Fantasy IX")
        XCTAssertEqual(metadata.releaseDate, "2001-02-16")
        XCTAssertEqual(metadata.genres, ["Role Playing Game"])
        XCTAssertEqual(metadata.developers, ["Squaresoft"])
        XCTAssertEqual(metadata.score, 19)
        XCTAssertTrue(metadata.summary?.hasPrefix("Corruption") == true)
        XCTAssertNotNil(metadata.coverImageURL)
        XCTAssertNotNil(metadata.logoImageURL)
        XCTAssertNotNil(metadata.heroImageURL)
        XCTAssertNotNil(metadata.videoURL)
        XCTAssertEqual(metadata.screenshotImageURLs.count, 2)
    }

    func testRegionPreferenceForMedia() throws {
        let game = try fixtureGame()
        let europe = try XCTUnwrap(game.bestMedia(types: ["box-2D"], region: .europe))
        let japanFallback = try XCTUnwrap(game.bestMedia(types: ["box-2D"], region: .japan))
        let japan3D = try XCTUnwrap(game.bestMedia(types: ["box-3D"], region: .japan))
        XCTAssertEqual(europe.region, "eu")
        XCTAssertEqual(japanFallback.region, "us", "no Japanese 2D box exists, so fall back along the region order")
        XCTAssertEqual(japan3D.region, "jp")

        let europeLogo = try XCTUnwrap(game.bestMedia(types: ["wheel-hd", "wheel"], region: .europe))
        XCTAssertEqual(europeLogo.type, "wheel")
        XCTAssertEqual(europeLogo.region, "eu")
        XCTAssertEqual(game.bestMedia(types: ["wheel-hd", "wheel"], region: .japan)?.type, "wheel-hd")
    }

    func testAccountParametersAreStripped() {
        let url = URL(string: "https://neoclone.screenscraper.fr/api2/mediaJeu.php?devid=a&devpassword=b&softname=c&ssid=d&sspassword=e&systemeid=57&jeuid=1&media=ss(wor)")!
        XCTAssertEqual(
            ScreenScraperClient.strippingAccount(from: url).absoluteString,
            "https://neoclone.screenscraper.fr/api2/mediaJeu.php?systemeid=57&jeuid=1&media=ss(wor)"
        )
    }

    func testCRC32() {
        XCTAssertEqual(String(format: "%08X", CRC32.update(0xFFFF_FFFF, Data("123456789".utf8)) ^ 0xFFFF_FFFF), "CBF43926")
    }
}

final class PersistenceTests: XCTestCase {
    func testOldPlatformJSONStillDecodes() throws {
        let json = #"[{"id":"psx","name":"PlayStation","kind":"emulated","launchCommand":"x {file}","folders":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","path":"/roms"}]}]"#
        let platforms = try JSONDecoder().decode([Platform].self, from: Data(json.utf8))
        XCTAssertEqual(platforms.first?.shortName, "PlayStation")
        XCTAssertEqual(platforms.first?.excludedPaths, [])
    }

    func testSettingsDecodeWithMissingKeys() throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"hashLimitMegabytes": 8}"#.utf8))
        XCTAssertEqual(settings.hashLimitMegabytes, 8)
        XCTAssertTrue(settings.downloadScreenshots)
        XCTAssertTrue(settings.downloadVideoSnaps)
    }

    func testOlderMatchesAreRefreshedOnceForNewMedia() throws {
        let old = try JSONDecoder().decode(GameMetadataCacheEntry.self, from: Data(#"{"state":"success","attemptedAt":0}"#.utf8))
        XCTAssertNil(old.mediaVersion)
        XCTAssertTrue(old.needsMediaRefresh, "matches from before video snaps get one media refresh")

        var refreshed = old
        refreshed.mediaVersion = GameMetadataCacheEntry.currentMediaVersion
        XCTAssertFalse(refreshed.needsMediaRefresh)

        let noMatch = try JSONDecoder().decode(GameMetadataCacheEntry.self, from: Data(#"{"state":"noMatch","attemptedAt":0}"#.utf8))
        XCTAssertFalse(noMatch.needsMediaRefresh, "only matched games have media to refresh")
    }

    func testDownloadedMediaTypesAreSniffed() {
        let mp4 = Data([0x00, 0x00, 0x00, 0x20, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D])
        XCTAssertEqual(MediaDownloader.fileExtension(for: mp4), "mp4")
        XCTAssertEqual(MediaDownloader.fileExtension(for: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A])), "png")
        XCTAssertEqual(MediaDownloader.fileExtension(for: Data([0xFF, 0xD8, 0xFF, 0xE0])), "jpg")
        XCTAssertEqual(MediaDownloader.fileExtension(for: Data("<html>".utf8)), "img")
    }
}
