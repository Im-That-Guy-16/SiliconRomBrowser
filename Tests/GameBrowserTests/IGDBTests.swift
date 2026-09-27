import XCTest
@testable import GameBrowser

final class IGDBTests: XCTestCase {
    private func fixtureGames() throws -> [IGDBGame] {
        let url = try XCTUnwrap(TestFixtures.url(named: "igdb-search-civilization-vii"))
        let list = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        return list.compactMap(IGDBGame.init(dictionary:))
    }

    func testPicksMainGameOverDLCAndEditions() throws {
        let games = try fixtureGames()
        XCTAssertEqual(games.count, 25)

        let best = try XCTUnwrap(IGDBMatcher.best(games, title: "Civilization VII", preferredPlatform: 14, threshold: 0.7))
        XCTAssertEqual(best.name, "Sid Meier's Civilization VII")
        XCTAssertEqual(best.gameType, 0)
    }

    func testMetadataFromRealResponse() throws {
        let game = try XCTUnwrap(try fixtureGames().first { $0.name == "Sid Meier's Civilization VII" })
        let metadata = game.metadata(platformName: "Mac Games")

        XCTAssertEqual(metadata.provider, "IGDB")
        XCTAssertEqual(metadata.platformName, "Mac Games")
        XCTAssertEqual(metadata.releaseDate?.prefix(4), "2025")
        XCTAssertTrue(metadata.developers.contains("Firaxis Games"), "\(metadata.developers)")
        XCTAssertEqual(metadata.coverImageURL?.host, "images.igdb.com")
        XCTAssertTrue(metadata.coverImageURL?.absoluteString.contains("t_cover_big_2x") == true)
        XCTAssertNotNil(metadata.heroImageURL)
        XCTAssertNotNil(metadata.youtubeURL)
        XCTAssertNotNil(metadata.igdbPageURL)
        XCTAssertNil(metadata.logoImageURL, "IGDB has no logos; ScreenScraper fills those in")
        XCTAssertTrue(metadata.isMissingKeyArtwork)
    }

    func testMissingPlatformsNeverRejectsAGame() {
        let game = IGDBGame(dictionary: ["id": 1, "name": "Some Game"])
        XCTAssertEqual(game?.isPlayable, true, "results without game_type are kept")
    }
}

final class MetadataMergeTests: XCTestCase {
    private func metadata(provider: String, id: String, cover: String? = nil, logo: String? = nil, summary: String? = nil, genres: [String] = []) -> GameMetadata {
        GameMetadata(
            provider: provider, providerID: id, systemID: nil, matchedTitle: "Game", matchedBy: nil,
            summary: summary, releaseDate: nil, platformName: nil, ageRating: nil, score: nil, players: nil,
            genres: genres, developers: [], publishers: [], aliases: [],
            coverImageURL: cover.map { URL(string: $0)! }, cover3DImageURL: nil,
            logoImageURL: logo.map { URL(string: $0)! }, heroImageURL: nil, bannerImageURL: nil,
            screenshotImageURLs: [], videoURL: nil, manualURL: nil, youtubeURL: nil, sourceIDs: nil, igdbPageURL: nil
        )
    }

    func testFillingKeepsBaseAndAddsGaps() {
        let igdb = metadata(provider: "IGDB", id: "1", cover: "https://igdb/cover.jpg", summary: "From IGDB", genres: ["Strategy"])
        let screenScraper = metadata(provider: "ScreenScraper", id: "99", cover: "https://ss/cover.png", logo: "https://ss/logo.png", summary: "From SS", genres: ["Other"])

        let merged = igdb.filling(from: screenScraper)
        XCTAssertEqual(merged.provider, "IGDB")
        XCTAssertEqual(merged.coverImageURL?.absoluteString, "https://igdb/cover.jpg")
        XCTAssertEqual(merged.logoImageURL?.absoluteString, "https://ss/logo.png")
        XCTAssertEqual(merged.summary, "From IGDB")
        XCTAssertEqual(merged.genres, ["Strategy"])
        XCTAssertEqual(merged.sourceIDs, ["IGDB": "1", "ScreenScraper": "99"])
        XCTAssertEqual(merged.sourceNames, ["IGDB", "ScreenScraper"])
        XCTAssertEqual(merged.screenScraperPageURL?.absoluteString, "https://www.screenscraper.fr/gameinfos.php?gameid=99")
    }

    func testOldCacheEntriesDecodeAndCountAsScreenScraperOnly() throws {
        let json = #"{"state":"noMatch","attemptedAt":"2026-09-12T10:00:00Z","message":"No ScreenScraper match."}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let entry = try decoder.decode(GameMetadataCacheEntry.self, from: Data(json.utf8))
        XCTAssertEqual(entry.providersTried, [.screenScraper])
    }

    func testOldPlatformsGetIGDBPlatformsFromPreset() throws {
        let json = #"[{"id":"mac-1","name":"Mac Games","kind":"macApps","presetID":"mac"},{"id":"x","name":"Custom"}]"#
        let platforms = try JSONDecoder().decode([Platform].self, from: Data(json.utf8))
        XCTAssertEqual(platforms[0].igdbPlatformIDs, [14, 6])
        XCTAssertEqual(platforms[1].igdbPlatformIDs, [])
    }
}

final class TitleMatcherContainmentTests: XCTestCase {
    func testFullTitleInsideLongerOfficialName() {
        XCTAssertGreaterThanOrEqual(TitleMatcher.score(["Sid Meier's Civilization VII"], against: "Civilization VII"), 0.8)
    }

    func testSingleWordTitleDoesNotMatchByContainment() {
        XCTAssertLessThan(TitleMatcher.score(["Tekken Tag Tournament"], against: "Tekken"), 0.6)
    }

    func testSequelStillRejectedWithContainment() {
        XCTAssertLessThan(TitleMatcher.score(["Frostpunk 2: Deluxe Edition"], against: "Frostpunk"), 0.6)
    }
}

enum TestFixtures {
    /// Works both under SwiftPM (resource bundle) and in Xcode (files copied into the test bundle).
    static func url(named name: String) -> URL? {
        #if SWIFT_PACKAGE
        if let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures") {
            return url
        }
        #endif
        let bundle = Bundle(for: BundleToken.self)
        return bundle.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")
            ?? bundle.url(forResource: name, withExtension: "json")
    }

    private final class BundleToken {}
}
