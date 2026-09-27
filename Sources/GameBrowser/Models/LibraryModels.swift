import Foundation

enum LibraryItemKind: String, Codable, Hashable, Sendable {
    case file
    case playlist
    case app
    /// An entry on a `.commands` platform; there is no file behind it.
    case command
}

/// One launchable thing on disk: a ROM/ISO file, an .m3u playlist, or a Mac .app bundle.
struct LibraryItem: Codable, Hashable, Identifiable, Sendable {
    var path: String
    var title: String
    var kind: LibraryItemKind
    var size: UInt64
    var discNumber: Int?
    var tags: [String]
    var bundleIdentifier: String?

    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }
    var fileName: String { url.lastPathComponent }

    /// What to show for this item in file lists. Command games have no file, so show their value instead.
    var displayName: String {
        kind == .command ? "Launch value: \(tags.first ?? "")" : fileName
    }
}

/// Items from every folder of a platform, grouped under one cleaned title.
struct LibraryGame: Identifiable, Hashable, Sendable {
    let id: String
    let platformID: String
    var title: String
    var items: [LibraryItem]
    var isAvailable: Bool
    var metadata: GameMetadata?
    var lookupState: MetadataLookupState?
    var userData: GameUserData

    var displayTitle: String {
        // Command games are named by hand, so keep that name; file-based games read better with the matched title.
        if userData.customTitle == nil, !items.isEmpty, items.allSatisfy({ $0.kind == .command }) {
            return title
        }
        // Also tidies ScreenScraper's French-style " : " in matches cached before that was cleaned at scrape time.
        return metadata?.matchedTitle.replacingOccurrences(of: " : ", with: ": ") ?? title
    }

    var discs: [LibraryItem] {
        items.filter { $0.discNumber != nil }.sorted { ($0.discNumber ?? 0) < ($1.discNumber ?? 0) }
    }

    var isMultiDisc: Bool {
        Set(discs.compactMap(\.discNumber)).count > 1
    }

    /// The item Play should use when nothing specific was picked.
    var primaryItem: LibraryItem? {
        if let preferred = userData.preferredItemPath, let item = items.first(where: { $0.path == preferred }) {
            return item
        }
        if let playlist = items.first(where: { $0.kind == .playlist }) {
            return playlist
        }
        if let firstDisc = discs.first {
            return firstDisc
        }
        return items.first
    }

    var totalSize: UInt64 {
        // Playlists point at disc files that are already counted.
        items.filter { $0.kind != .playlist }.reduce(0) { $0 + $1.size }
    }

    var coverImageURL: URL? {
        userData.customCoverURL ?? metadata?.coverImageURL ?? metadata?.cover3DImageURL ?? metadata?.heroImageURL ?? metadata?.screenshotImageURLs.first
    }

    var heroImageURL: URL? {
        userData.customHeroURL ?? metadata?.heroImageURL ?? metadata?.screenshotImageURLs.first
    }

    var logoImageURL: URL? {
        userData.customLogoURL ?? metadata?.logoImageURL
    }

    /// Used as poster art for Mac apps with no scraped cover.
    var appBundleURL: URL? {
        items.first(where: { $0.kind == .app })?.url
    }
}

struct GameUserData: Codable, Hashable, Sendable {
    var isFavorite = false
    var lastPlayed: Date?
    var playCount = 0
    var playTimeSeconds: Double = 0
    var launchCommandOverride: String?
    var preferredItemPath: String?
    var customCoverPath: String?
    var customHeroPath: String?
    var customLogoPath: String?
    var customTitle: String?

    var customCoverURL: URL? { customCoverPath.map { URL(fileURLWithPath: $0) } }
    var customHeroURL: URL? { customHeroPath.map { URL(fileURLWithPath: $0) } }
    var customLogoURL: URL? { customLogoPath.map { URL(fileURLWithPath: $0) } }

    var isEmpty: Bool {
        self == GameUserData()
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        lastPlayed = try container.decodeIfPresent(Date.self, forKey: .lastPlayed)
        playCount = try container.decodeIfPresent(Int.self, forKey: .playCount) ?? 0
        playTimeSeconds = try container.decodeIfPresent(Double.self, forKey: .playTimeSeconds) ?? 0
        launchCommandOverride = try container.decodeIfPresent(String.self, forKey: .launchCommandOverride)
        preferredItemPath = try container.decodeIfPresent(String.self, forKey: .preferredItemPath)
        customCoverPath = try container.decodeIfPresent(String.self, forKey: .customCoverPath)
        customHeroPath = try container.decodeIfPresent(String.self, forKey: .customHeroPath)
        customLogoPath = try container.decodeIfPresent(String.self, forKey: .customLogoPath)
        customTitle = try container.decodeIfPresent(String.self, forKey: .customTitle)
    }
}

/// Where game metadata and artwork come from.
enum MetadataProvider: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case screenScraper = "ScreenScraper"
    case igdb = "IGDB"

    var id: String { rawValue }
    var title: String { rawValue }
}

struct GameMetadata: Codable, Hashable, Sendable {
    /// The provider whose match the rest of the fields are based on.
    var provider: String
    var providerID: String
    var systemID: Int?
    var matchedTitle: String
    var matchedBy: String?
    var summary: String?
    var releaseDate: String?
    var platformName: String?
    var ageRating: String?
    /// Community score, out of 20.
    var score: Double?
    var players: String?
    var genres: [String]
    var developers: [String]
    var publishers: [String]
    var aliases: [String]
    var coverImageURL: URL?
    var cover3DImageURL: URL?
    var logoImageURL: URL?
    var heroImageURL: URL?
    var bannerImageURL: URL?
    var screenshotImageURLs: [URL]
    /// Remote media URLs are stored without account parameters; they are re-added at request time.
    var videoURL: URL?
    var manualURL: URL?
    var youtubeURL: URL?
    /// Every provider that contributed, with its game ID there.
    var sourceIDs: [String: String]?
    var igdbPageURL: URL?

    var screenScraperPageURL: URL? {
        guard let id = sourceIDs?[MetadataProvider.screenScraper.rawValue]
            ?? (provider == MetadataProvider.screenScraper.rawValue ? providerID : nil)
        else {
            return nil
        }
        return URL(string: "https://www.screenscraper.fr/gameinfos.php?gameid=\(id)")
    }

    var sourceNames: [String] {
        let names = Array((sourceIDs ?? [:]).keys)
        return names.isEmpty ? [provider] : [provider] + names.filter { $0 != provider }.sorted()
    }

    /// Keeps this metadata and fills whatever it's missing from another provider's match.
    func filling(from other: GameMetadata) -> GameMetadata {
        var merged = self
        func pick(_ value: String?, _ fallback: String?) -> String? {
            value?.trimmed.nilIfEmpty ?? fallback?.trimmed.nilIfEmpty
        }
        merged.summary = pick(summary, other.summary)
        merged.releaseDate = pick(releaseDate, other.releaseDate)
        merged.platformName = pick(platformName, other.platformName)
        merged.ageRating = pick(ageRating, other.ageRating)
        merged.players = pick(players, other.players)
        merged.score = score ?? other.score
        merged.genres = genres.isEmpty ? other.genres : genres
        merged.developers = developers.isEmpty ? other.developers : developers
        merged.publishers = publishers.isEmpty ? other.publishers : publishers
        var seen = Set(aliases.map { $0.lowercased() })
        merged.aliases = aliases + other.aliases.filter { seen.insert($0.lowercased()).inserted }
        merged.coverImageURL = coverImageURL ?? other.coverImageURL
        merged.cover3DImageURL = cover3DImageURL ?? other.cover3DImageURL
        merged.logoImageURL = logoImageURL ?? other.logoImageURL
        merged.heroImageURL = heroImageURL ?? other.heroImageURL
        merged.bannerImageURL = bannerImageURL ?? other.bannerImageURL
        merged.screenshotImageURLs = screenshotImageURLs.isEmpty ? other.screenshotImageURLs : screenshotImageURLs
        merged.videoURL = videoURL ?? other.videoURL
        merged.manualURL = manualURL ?? other.manualURL
        merged.youtubeURL = youtubeURL ?? other.youtubeURL
        merged.igdbPageURL = igdbPageURL ?? other.igdbPageURL

        var ids = sourceIDs ?? [provider: providerID]
        ids.merge(other.sourceIDs ?? [other.provider: other.providerID]) { current, _ in current }
        merged.sourceIDs = ids
        return merged
    }

    /// True when a second provider could still add something worth a request.
    var isMissingKeyArtwork: Bool {
        coverImageURL == nil || heroImageURL == nil || logoImageURL == nil
    }

    var formattedScore: String? {
        guard let score else { return nil }
        return String(format: "%.0f%%", score / 20 * 100)
    }

    var releaseYear: String? {
        guard let releaseDate, releaseDate.count >= 4 else { return nil }
        return String(releaseDate.prefix(4))
    }

    var allImageURLs: [URL] {
        var seen = Set<URL>()
        return ([heroImageURL, coverImageURL, cover3DImageURL, bannerImageURL].compactMap { $0 } + screenshotImageURLs)
            .filter { seen.insert($0).inserted }
    }
}

struct GameMetadataMatch: Identifiable, Hashable, Sendable {
    let provider: MetadataProvider
    let providerID: String
    let systemID: Int?
    let title: String
    let platformName: String?
    let releaseDate: String?
    let summary: String?
    let genres: [String]
    /// Only set when the image can be loaded without account details (IGDB covers).
    let previewImageURL: URL?

    var id: String { "\(provider.rawValue):\(providerID):\(systemID ?? 0)" }
}

enum MetadataLookupState: String, Codable, Hashable, Sendable {
    case success
    case noMatch
    case failed
}

struct GameMetadataCacheEntry: Codable, Hashable, Sendable {
    var state: MetadataLookupState
    var attemptedAt: Date
    var metadata: GameMetadata?
    var message: String?
    /// Providers already asked about this game. Entries from before IGDB support only tried ScreenScraper.
    var triedProviders: [MetadataProvider]?
    /// Which set of media the match was downloaded with. Older matches are refreshed once to pick up new media, like video snaps.
    var mediaVersion: Int?

    static let currentMediaVersion = 2

    var providersTried: Set<MetadataProvider> {
        Set(triedProviders ?? [.screenScraper])
    }

    var needsMediaRefresh: Bool {
        state == .success && (mediaVersion ?? 1) < Self.currentMediaVersion
    }
}

/// What the scanner last saw for a folder. Lets games on unplugged drives stay visible.
struct LibraryIndex: Codable, Sendable {
    var itemsByPlatform: [String: [LibraryItem]] = [:]
}

enum LibraryFilter: Hashable, Sendable {
    case allGames
    case favorites
    case recentlyPlayed
    case platform(String)
}

enum LibrarySort: String, CaseIterable, Identifiable, Sendable {
    case title
    case recentlyPlayed
    case mostPlayed
    case releaseDate
    case size

    var id: String { rawValue }

    var title: String {
        switch self {
        case .title: "Title"
        case .recentlyPlayed: "Recently Played"
        case .mostPlayed: "Most Played"
        case .releaseDate: "Release Date"
        case .size: "Size on Disk"
        }
    }
}
