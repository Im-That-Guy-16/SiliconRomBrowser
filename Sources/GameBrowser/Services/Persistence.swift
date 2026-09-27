import Foundation

enum AppPaths {
    private static var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    /// True inside an XCTest run, including Xcode's hosted tests that launch the whole app.
    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || ProcessInfo.processInfo.environment["XCTestBundlePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    static var root: URL {
        // Lets test runs use a throwaway library without touching the real one.
        if let override = ProcessInfo.processInfo.environment["GAMEBROWSER_DATA_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        if isRunningTests {
            return FileManager.default.temporaryDirectory.appendingPathComponent("GameBrowser-Tests", isDirectory: true)
        }
        return applicationSupport.appendingPathComponent("GameBrowser", isDirectory: true)
    }

    static var platforms: URL { root.appendingPathComponent("Platforms.json") }
    static var settings: URL { root.appendingPathComponent("Settings.json") }
    static var libraryIndex: URL { root.appendingPathComponent("LibraryIndex.json") }
    static var metadataCache: URL { root.appendingPathComponent("MetadataCache.json") }
    static var userData: URL { root.appendingPathComponent("UserData.json") }
    static var platformInfo: URL { root.appendingPathComponent("PlatformInfo.json") }
    static var screenScraperSystems: URL { root.appendingPathComponent("ScreenScraperSystems.json") }
    static var media: URL { root.appendingPathComponent("Media", isDirectory: true) }
    static var customArtwork: URL { root.appendingPathComponent("CustomArtwork", isDirectory: true) }
    static var playlists: URL { root.appendingPathComponent("Playlists", isDirectory: true) }
    static var logs: URL { root.appendingPathComponent("Logs", isDirectory: true) }
    static var launchLog: URL { logs.appendingPathComponent("launch.log") }
    static var controllerLog: URL { logs.appendingPathComponent("controller.log") }

    /// SwitchLoader's settings file, used for the one-click ScreenScraper account import.
    static var switchLoaderProviders: URL {
        applicationSupport
            .appendingPathComponent("SwitchLoader", isDirectory: true)
            .appendingPathComponent("MetadataProviders.json")
    }

    static func gameMediaDirectory(gameID: String) -> URL {
        media.appendingPathComponent(Slug.make(gameID), isDirectory: true)
    }

    static func platformMediaDirectory(platformID: String) -> URL {
        media.appendingPathComponent("_platforms", isDirectory: true)
            .appendingPathComponent(Slug.make(platformID), isDirectory: true)
    }
}

enum JSONStore {
    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}

enum Slug {
    static func make(_ value: String) -> String {
        let folded = value
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        let replaced = folded.replacingOccurrences(of: #"[^a-z0-9]+"#, with: "-", options: .regularExpression)
        let trimmed = replaced.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return trimmed.isEmpty ? "untitled" : trimmed
    }
}

/// Imports ScreenScraper credentials saved by SwitchLoader.
enum SwitchLoaderImport {
    private struct Providers: Decodable {
        struct Credentials: Decodable {
            var devUsername: String?
            var debugPassword: String?
            var softwareName: String?
            var memberUsername: String?
            var memberPassword: String?
        }

        struct IGDB: Decodable {
            var clientID: String?
            var clientSecret: String?
        }

        var screenScraperCredentials: Credentials?
        var igdbCredentials: IGDB?
    }

    static func igdbCredentials() -> IGDBCredentials? {
        guard let data = try? Data(contentsOf: AppPaths.switchLoaderProviders),
              let stored = try? JSONDecoder().decode(Providers.self, from: data).igdbCredentials
        else {
            return nil
        }
        let credentials = IGDBCredentials(clientID: stored.clientID ?? "", clientSecret: stored.clientSecret ?? "").trimmedCopy
        return credentials.isUsable ? credentials : nil
    }

    static var isAvailable: Bool {
        credentials() != nil
    }

    static func credentials() -> ScreenScraperCredentials? {
        guard let data = try? Data(contentsOf: AppPaths.switchLoaderProviders),
              let providers = try? JSONDecoder().decode(Providers.self, from: data),
              let stored = providers.screenScraperCredentials
        else {
            return nil
        }

        let credentials = ScreenScraperCredentials(
            memberUsername: stored.memberUsername ?? "",
            memberPassword: stored.memberPassword ?? "",
            devUsername: stored.devUsername ?? "",
            devPassword: stored.debugPassword ?? "",
            // ScreenScraper ties developer credentials to the registered software name.
            softwareName: stored.softwareName ?? "GameBrowser"
        ).trimmedCopy
        return credentials.isUsable ? credentials : nil
    }
}
