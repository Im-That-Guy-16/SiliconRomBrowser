import Foundation

struct ScreenScraperCredentials: Codable, Hashable, Sendable {
    var memberUsername: String = ""
    var memberPassword: String = ""
    var devUsername: String = ""
    var devPassword: String = ""
    var softwareName: String = "GameBrowser"

    var hasDeveloperCredentials: Bool {
        !devUsername.trimmed.isEmpty && !devPassword.trimmed.isEmpty
    }

    var hasMemberCredentials: Bool {
        !memberUsername.trimmed.isEmpty && !memberPassword.trimmed.isEmpty
    }

    var isUsable: Bool {
        hasDeveloperCredentials
    }

    var trimmedCopy: ScreenScraperCredentials {
        ScreenScraperCredentials(
            memberUsername: memberUsername.trimmed,
            memberPassword: memberPassword.trimmed,
            devUsername: devUsername.trimmed,
            devPassword: devPassword.trimmed,
            softwareName: softwareName.trimmed.isEmpty ? "GameBrowser" : softwareName.trimmed
        )
    }
}

/// Twitch developer app credentials, which IGDB uses for access.
struct IGDBCredentials: Codable, Hashable, Sendable {
    var clientID: String = ""
    var clientSecret: String = ""

    var isUsable: Bool {
        !clientID.trimmed.isEmpty && !clientSecret.trimmed.isEmpty
    }

    var trimmedCopy: IGDBCredentials {
        IGDBCredentials(clientID: clientID.trimmed, clientSecret: clientSecret.trimmed)
    }
}

enum MediaRegion: String, Codable, CaseIterable, Identifiable, Sendable {
    case europe = "eu"
    case usa = "us"
    case world = "wor"
    case japan = "jp"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .europe: "Europe"
        case .usa: "USA"
        case .world: "World"
        case .japan: "Japan"
        }
    }

    /// ScreenScraper region codes to try, in order, when this region is preferred.
    var fallbackOrder: [String] {
        switch self {
        case .europe: ["eu", "uk", "wor", "ss", "us", "fr", "de", "jp"]
        case .usa: ["us", "wor", "ss", "eu", "uk", "jp"]
        case .world: ["wor", "ss", "us", "eu", "uk", "jp"]
        case .japan: ["jp", "wor", "ss", "us", "eu"]
        }
    }

    static var localeDefault: MediaRegion {
        switch Locale.current.region?.identifier {
        case "US", "CA": .usa
        case "JP": .japan
        default: .europe
        }
    }
}

struct AppSettings: Codable, Hashable, Sendable {
    var screenScraper = ScreenScraperCredentials()
    /// nil means never set up, so a SwitchLoader import may still fill it in.
    var igdb: IGDBCredentials?
    var screenScraperEnabled = true
    var igdbEnabled = true
    var preferredRegion: MediaRegion = .localeDefault
    /// Files up to this size are hashed for exact ScreenScraper matches. Larger discs match by filename.
    var hashLimitMegabytes: Int = 64
    var downloadScreenshots = true
    /// ScreenScraper video snaps: short gameplay clips that play on the game screen.
    var downloadVideoSnaps = true
    var rescanOnLaunch = true
    var autoScrapeNewGames = true
    var language = "en"

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        screenScraper = try container.decodeIfPresent(ScreenScraperCredentials.self, forKey: .screenScraper) ?? defaults.screenScraper
        igdb = try container.decodeIfPresent(IGDBCredentials.self, forKey: .igdb)
        screenScraperEnabled = try container.decodeIfPresent(Bool.self, forKey: .screenScraperEnabled) ?? true
        igdbEnabled = try container.decodeIfPresent(Bool.self, forKey: .igdbEnabled) ?? true
        preferredRegion = try container.decodeIfPresent(MediaRegion.self, forKey: .preferredRegion) ?? defaults.preferredRegion
        hashLimitMegabytes = try container.decodeIfPresent(Int.self, forKey: .hashLimitMegabytes) ?? defaults.hashLimitMegabytes
        downloadScreenshots = try container.decodeIfPresent(Bool.self, forKey: .downloadScreenshots) ?? defaults.downloadScreenshots
        downloadVideoSnaps = try container.decodeIfPresent(Bool.self, forKey: .downloadVideoSnaps) ?? defaults.downloadVideoSnaps
        rescanOnLaunch = try container.decodeIfPresent(Bool.self, forKey: .rescanOnLaunch) ?? defaults.rescanOnLaunch
        autoScrapeNewGames = try container.decodeIfPresent(Bool.self, forKey: .autoScrapeNewGames) ?? defaults.autoScrapeNewGames
        language = try container.decodeIfPresent(String.self, forKey: .language) ?? defaults.language
    }

    /// Providers that are switched on and have credentials.
    var activeProviders: Set<MetadataProvider> {
        var providers = Set<MetadataProvider>()
        if screenScraperEnabled && screenScraper.isUsable { providers.insert(.screenScraper) }
        if igdbEnabled && igdb?.isUsable == true { providers.insert(.igdb) }
        return providers
    }
}

/// Platform/console facts scraped from ScreenScraper's system list plus a Wikipedia summary.
struct PlatformInfo: Codable, Hashable, Sendable {
    var systemID: Int?
    var names: [String]
    var company: String?
    var type: String?
    var startYear: String?
    var endYear: String?
    var mediaType: String?
    var extensions: [String]
    var summary: String?
    var wikipediaURL: URL?
    var photoURL: URL?
    var logoURL: URL?
    var wheelURL: URL?
    var fanartURL: URL?
    var controllerURL: URL?
    var illustrationURL: URL?
    /// Single-colour logo (black on transparent) used in the console rail.
    var monochromeLogoURL: URL?
    var fetchedAt: Date
    /// Bumped when new artwork types are fetched, so older info is refreshed once.
    var version: Int?

    static let currentVersion = 2

    var isOutdated: Bool {
        (version ?? 1) < Self.currentVersion
    }

    var yearsText: String? {
        switch (startYear?.trimmed.nilIfEmpty, endYear?.trimmed.nilIfEmpty) {
        case let (start?, end?): "\(start) – \(end)"
        case let (start?, nil): "\(start) –"
        default: nil
        }
    }
}

/// A slim copy of one entry in ScreenScraper's system list, used for the system picker.
struct ScreenScraperSystem: Codable, Hashable, Identifiable, Sendable {
    let id: Int
    let name: String
    let alternateNames: [String]
    let company: String?
    let type: String?
    let startYear: String?
    let endYear: String?
    let mediaType: String?
    let extensions: [String]
    let media: [ScreenScraperMedia]
}

struct ScreenScraperMedia: Codable, Hashable, Sendable {
    let type: String
    let region: String?
    let url: URL
    let format: String?
}

extension String {
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
