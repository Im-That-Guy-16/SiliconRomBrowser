import CryptoKit
import Foundation

/// Matches one library game against every enabled metadata provider and stores the artwork locally.
///
/// ROM platforms ask ScreenScraper first (it can match by file hash and name) and IGDB second.
/// Mac games ask IGDB first, since ScreenScraper lists few of them. The first match is the base;
/// the other provider only fills in what's missing, such as a logo or a background.
struct MetadataScraper: Sendable {
    let screenScraper: ScreenScraperClient?
    let igdb: IGDBClient?
    let settings: AppSettings

    func providerOrder(for platform: Platform) -> [MetadataProvider] {
        let order: [MetadataProvider] = platform.kind == .macApps ? [.igdb, .screenScraper] : [.screenScraper, .igdb]
        return order.filter { provider in
            switch provider {
            case .screenScraper: screenScraper != nil
            case .igdb: igdb != nil
            }
        }
    }

    /// Scrapes a game. With an existing successful match (and no `force`), only providers not yet tried are asked, and only to fill gaps.
    func scrape(game: LibraryGame, platform: Platform, existing: GameMetadataCacheEntry?, force: Bool) async -> GameMetadataCacheEntry {
        if !force, let existing, existing.needsMediaRefresh {
            return await refreshMedia(game: game, existing: existing)
        }

        var base: GameMetadata?
        var tried = Set<MetadataProvider>()
        if !force, let existing, existing.state == .success, let metadata = existing.metadata {
            base = metadata
            tried = existing.providersTried
        }

        var lastError: Error?
        for provider in providerOrder(for: platform) where !tried.contains(provider) {
            if let base, !base.isMissingKeyArtwork, base.summary != nil {
                break
            }
            do {
                let found = try await find(game: game, platform: platform, provider: provider)
                // Only a definite answer counts as tried; errors (timeouts, rate limits) are retried on a later scan.
                tried.insert(provider)
                guard let found else { continue }
                base = base.map { $0.filling(from: found) } ?? found
            } catch {
                lastError = error
            }
        }

        guard var metadata = base else {
            if let lastError {
                return GameMetadataCacheEntry(state: .failed, attemptedAt: Date(), metadata: nil, message: lastError.localizedDescription, triedProviders: tried.sorted { $0.rawValue < $1.rawValue })
            }
            return GameMetadataCacheEntry(state: .noMatch, attemptedAt: Date(), metadata: nil, message: "No match on \(tried.map(\.title).sorted().joined(separator: " or ")).", triedProviders: tried.sorted { $0.rawValue < $1.rawValue })
        }

        metadata = await MediaDownloader.localize(
            metadata,
            gameID: game.id,
            screenScraper: screenScraper,
            includeScreenshots: settings.downloadScreenshots,
            includeVideo: settings.downloadVideoSnaps,
            clearExisting: force || existing?.state != .success
        )
        return GameMetadataCacheEntry(state: .success, attemptedAt: Date(), metadata: metadata, message: nil, triedProviders: tried.sorted { $0.rawValue < $1.rawValue }, mediaVersion: GameMetadataCacheEntry.currentMediaVersion)
    }

    /// Reloads a matched game from each provider it was matched on, by ID, and downloads fresh media (including video snaps).
    /// Reloading by ID keeps manual matches exactly as they were; nothing is searched again.
    func refreshMedia(game: LibraryGame, existing: GameMetadataCacheEntry) async -> GameMetadataCacheEntry {
        guard let current = existing.metadata else { return existing }
        let ids = current.sourceIDs ?? [current.provider: current.providerID]
        // The base provider first, so its details win when merging.
        let order = (ids[current.provider] == nil ? [] : [current.provider]) + ids.keys.filter { $0 != current.provider }.sorted()

        var refreshed: GameMetadata?
        for providerName in order {
            guard let id = ids[providerName], let provider = MetadataProvider(rawValue: providerName) else { continue }
            let reloaded: GameMetadata?
            switch provider {
            case .screenScraper:
                guard let screenScraper else { continue }
                reloaded = (try? await screenScraper.game(id: id, systemID: current.systemID))?
                    .metadata(region: settings.preferredRegion, language: settings.language)
            case .igdb:
                guard let igdb else { continue }
                reloaded = (try? await igdb.game(id: id))?.metadata(platformName: current.platformName)
            }
            guard let reloaded else { continue }
            refreshed = refreshed.map { $0.filling(from: reloaded) } ?? reloaded
        }

        // If nothing could be reloaded (offline, rate limited), keep what we have and try again later.
        guard var metadata = refreshed else { return existing }
        metadata.matchedBy = current.matchedBy
        metadata = await MediaDownloader.localize(
            metadata,
            gameID: game.id,
            screenScraper: screenScraper,
            includeScreenshots: settings.downloadScreenshots,
            includeVideo: settings.downloadVideoSnaps,
            clearExisting: true
        )
        var entry = existing
        entry.metadata = metadata
        entry.attemptedAt = Date()
        entry.mediaVersion = GameMetadataCacheEntry.currentMediaVersion
        return entry
    }

    func searchMatches(query: String, platform: Platform, provider: MetadataProvider) async throws -> [GameMetadataMatch] {
        switch provider {
        case .screenScraper:
            guard let screenScraper else { throw ScreenScraperError.missingCredentials }
            let games = try await screenScraper.search(title: query, systemID: platform.screenScraperSystemID)
            return games
                .sorted { TitleMatcher.score($0.names.map(\.text), against: query) > TitleMatcher.score($1.names.map(\.text), against: query) }
                .map { $0.match(region: settings.preferredRegion, language: settings.language) }
        case .igdb:
            guard let igdb else { throw IGDBError.missingCredentials }
            var games = try await igdb.search(title: query, platformIDs: platform.igdbPlatformIDs)
            if games.isEmpty, !platform.igdbPlatformIDs.isEmpty {
                games = try await igdb.search(title: query, platformIDs: [])
            }
            // Keep IGDB's relevance order, but put DLC and bundles last.
            return games.filter(\.isPlayable).map { $0.match() } + games.filter { !$0.isPlayable }.map { $0.match() }
        }
    }

    /// A manual match replaces everything, and is marked as tried on every provider so it isn't "filled" from a different game later.
    func apply(match: GameMetadataMatch, to game: LibraryGame, platform: Platform) async throws -> GameMetadataCacheEntry {
        var metadata: GameMetadata
        switch match.provider {
        case .screenScraper:
            guard let screenScraper else { throw ScreenScraperError.missingCredentials }
            guard let remote = try await screenScraper.game(id: match.providerID, systemID: match.systemID) else { throw ScreenScraperError.notFound }
            metadata = remote.metadata(region: settings.preferredRegion, language: settings.language)
        case .igdb:
            guard let igdb else { throw IGDBError.missingCredentials }
            guard let remote = try await igdb.game(id: match.providerID) else { throw IGDBError.rejected("IGDB couldn't load that game.") }
            metadata = remote.metadata(platformName: platform.name)
        }
        metadata.matchedBy = "manual"
        metadata = await MediaDownloader.localize(metadata, gameID: game.id, screenScraper: screenScraper, includeScreenshots: settings.downloadScreenshots, includeVideo: settings.downloadVideoSnaps, clearExisting: true)
        return GameMetadataCacheEntry(state: .success, attemptedAt: Date(), metadata: metadata, message: "Manual match.", triedProviders: MetadataProvider.allCases, mediaVersion: GameMetadataCacheEntry.currentMediaVersion)
    }

    // MARK: - Finding

    private func find(game: LibraryGame, platform: Platform, provider: MetadataProvider) async throws -> GameMetadata? {
        let title = game.userData.customTitle ?? game.title
        switch provider {
        case .screenScraper:
            guard let screenScraper else { return nil }
            guard let found = try await findOnScreenScraper(client: screenScraper, game: game, platform: platform, title: title) else { return nil }
            var metadata = found.game.metadata(region: settings.preferredRegion, language: settings.language)
            metadata.matchedBy = "ScreenScraper \(found.method)"
            return metadata
        case .igdb:
            guard let igdb else { return nil }
            guard let found = try await findOnIGDB(client: igdb, platform: platform, title: title) else { return nil }
            var metadata = found.metadata(platformName: platform.name)
            metadata.matchedBy = "IGDB search"
            return metadata
        }
    }

    private func findOnScreenScraper(client: ScreenScraperClient, game: LibraryGame, platform: Platform, title: String) async throws -> (game: SSGame, method: String)? {
        let systemID = platform.screenScraperSystemID

        if platform.kind == .emulated, let systemID, let item = lookupItem(for: game), FileManager.default.fileExists(atPath: item.path) {
            let fingerprint = fingerprint(for: item)
            if let remote = try await client.game(matching: fingerprint, systemID: systemID) {
                // ScreenScraper falls back to the file name when hashes don't match, so check which one hit.
                let hashed = fingerprint.sha1 != nil && remote.romSHA1?.caseInsensitiveCompare(fingerprint.sha1 ?? "") == .orderedSame
                // Filename lookups are fuzzy on ScreenScraper's side; double-check the title unless a hash matched.
                if hashed || TitleMatcher.score(remote.names.map(\.text), against: title) >= 0.5 {
                    return (remote, hashed ? "hash" : "filename")
                }
            }
        }

        let threshold = platform.kind == .macApps ? 0.75 : 0.6
        if let best = bestScreenScraperResult(try await client.search(title: title, systemID: systemID), title: title, threshold: threshold) {
            return (best, "search")
        }

        // Plenty of Mac games only exist on ScreenScraper as console releases. Borrow those, but only for a near-exact title.
        if platform.kind == .macApps, systemID != nil {
            let anySystem = try await client.search(title: title, systemID: nil)
            let computerSystems: Set<Int> = [138, 146, 145, 135]
            let preferred = anySystem.filter { computerSystems.contains($0.systemID ?? -1) }
            if let best = bestScreenScraperResult(preferred, title: title, threshold: 0.9) ?? bestScreenScraperResult(anySystem, title: title, threshold: 0.9) {
                return (best, "search (\(best.systemName ?? "other system"))")
            }
        }
        return nil
    }

    private func bestScreenScraperResult(_ results: [SSGame], title: String, threshold: Double) -> SSGame? {
        results
            .map { (game: $0, score: TitleMatcher.score($0.names.map(\.text), against: title)) }
            .filter { $0.score >= threshold }
            .max { $0.score < $1.score }?
            .game
    }

    private func findOnIGDB(client: IGDBClient, platform: Platform, title: String) async throws -> IGDBGame? {
        let platformIDs = platform.igdbPlatformIDs
        var results = try await client.search(title: title, platformIDs: platformIDs)
        var threshold = 0.7
        if results.isEmpty && !platformIDs.isEmpty {
            // Platform data on IGDB is sometimes incomplete; accept other platforms only for a near-exact title.
            results = try await client.search(title: title, platformIDs: [])
            threshold = 0.9
        }
        return IGDBMatcher.best(results, title: title, preferredPlatform: platformIDs.first, threshold: threshold)
    }

    /// Disc 1 (or the first real file). Playlists have no hash on ScreenScraper.
    private func lookupItem(for game: LibraryGame) -> LibraryItem? {
        game.discs.first ?? game.items.first { $0.kind == .file }
    }

    private func fingerprint(for item: LibraryItem) -> ScreenScraperClient.FileFingerprint {
        let limit = UInt64(max(0, settings.hashLimitMegabytes)) * 1_048_576
        let hashes = item.size > 0 && item.size <= limit ? FileHasher.hashes(of: item.url) : nil
        return ScreenScraperClient.FileFingerprint(
            fileName: item.fileName,
            size: item.size,
            crc: hashes?.crc,
            md5: hashes?.md5,
            sha1: hashes?.sha1
        )
    }
}

enum IGDBMatcher {
    /// Best playable result: title score first, then a small nudge for the platform we care about most, then IGDB's own order.
    static func best(_ results: [IGDBGame], title: String, preferredPlatform: Int?, threshold: Double) -> IGDBGame? {
        let scored = results.enumerated().compactMap { index, game -> (game: IGDBGame, score: Double)? in
            guard game.isPlayable else { return nil }
            var score = TitleMatcher.score(game.allNames, against: title)
            guard score >= threshold else { return nil }
            if let preferredPlatform, game.platformIDs.contains(preferredPlatform) {
                score += 0.03
            }
            score -= Double(index) * 0.001
            return (game, score)
        }
        return scored.max { $0.score < $1.score }?.game
    }
}

enum TitleMatcher {
    private static let romanNumerals: [String: String] = [
        "ii": "2", "iii": "3", "iv": "4", "v": "5", "vi": "6", "vii": "7", "viii": "8", "ix": "9", "x": "10",
        "xi": "11", "xii": "12", "xiii": "13", "xiv": "14", "xv": "15", "xvi": "16"
    ]
    private static let ignoredWords: Set<String> = ["the", "a", "an", "of", "and"]

    static func normalizedTokens(_ value: String) -> [String] {
        let folded = value
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
            .replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "’", with: "")
        return folded
            .split { !$0.isLetter && !$0.isNumber }
            .map { romanNumerals[String($0)] ?? String($0) }
            .filter { !ignoredWords.contains($0) }
    }

    /// 1 for the same title, 0 for nothing in common. Extra words lower the score; a different sequel number halves it.
    static func score(_ candidates: [String], against title: String) -> Double {
        let target = normalizedTokens(title)
        guard !target.isEmpty else { return 0 }
        return candidates.map { candidate -> Double in
            let tokens = normalizedTokens(candidate)
            guard !tokens.isEmpty else { return 0 }
            if tokens == target { return 1 }
            let lhs = Set(tokens)
            let rhs = Set(target)
            var score = Double(lhs.intersection(rhs).count) / Double(lhs.union(rhs).count)

            // "Civilization VII" inside "Sid Meier's Civilization VII": every word of a multi-word title is present.
            if rhs.count >= 2, rhs.isSubset(of: lhs) {
                score = max(score, 0.9 - 0.02 * Double(lhs.count - rhs.count))
            }

            // A numbered sequel vs. the original should never look like a match.
            let lhsNumbers = lhs.filter { $0.allSatisfy(\.isNumber) }
            let rhsNumbers = rhs.filter { $0.allSatisfy(\.isNumber) }
            return lhsNumbers == rhsNumbers ? score : score * 0.5
        }.max() ?? 0
    }
}

enum FileHasher {
    struct Hashes: Sendable {
        let crc: String
        let md5: String
        let sha1: String
    }

    static func hashes(of url: URL) -> Hashes? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        var md5 = Insecure.MD5()
        var sha1 = Insecure.SHA1()
        var crc: UInt32 = 0xFFFF_FFFF
        while let chunk = try? handle.read(upToCount: 1_048_576), !chunk.isEmpty {
            md5.update(data: chunk)
            sha1.update(data: chunk)
            crc = CRC32.update(crc, chunk)
        }
        return Hashes(
            crc: String(format: "%08X", crc ^ 0xFFFF_FFFF),
            md5: md5.finalize().map { String(format: "%02X", $0) }.joined(),
            sha1: sha1.finalize().map { String(format: "%02X", $0) }.joined()
        )
    }
}

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1
        }
        return value
    }

    static func update(_ crc: UInt32, _ data: Data) -> UInt32 {
        var crc = crc
        data.withUnsafeBytes { buffer in
            for byte in buffer {
                crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
            }
        }
        return crc
    }
}

/// Downloads remote artwork into Application Support and rewrites the metadata to point at the local files.
enum MediaDownloader {
    /// Only remote URLs are downloaded, so filling a match from a second provider leaves earlier files alone.
    static func localize(
        _ metadata: GameMetadata,
        gameID: String,
        screenScraper: ScreenScraperClient?,
        includeScreenshots: Bool,
        includeVideo: Bool = false,
        clearExisting: Bool
    ) async -> GameMetadata {
        let directory = AppPaths.gameMediaDirectory(gameID: gameID)
        if clearExisting {
            try? FileManager.default.removeItem(at: directory)
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        func save(_ url: URL?, _ name: String) async -> URL? {
            await self.save(url, as: name, in: directory, screenScraper: screenScraper)
        }

        var result = metadata
        result.coverImageURL = await save(metadata.coverImageURL, "cover")
        result.cover3DImageURL = await save(metadata.cover3DImageURL, "cover3d")
        result.logoImageURL = await save(metadata.logoImageURL, "logo")
        result.heroImageURL = await save(metadata.heroImageURL, "hero")
        result.bannerImageURL = await save(metadata.bannerImageURL, "banner")

        var screenshots: [URL] = []
        if includeScreenshots {
            for (index, url) in metadata.screenshotImageURLs.enumerated() {
                if let local = await save(url, "screenshot-\(index + 1)") {
                    screenshots.append(local)
                }
            }
        }
        result.screenshotImageURLs = screenshots
        // Video snaps are a few MB each; without a download the remote link is kept for on-demand playback.
        if includeVideo, let video = await save(metadata.videoURL, "video") {
            result.videoURL = video
        }
        return result
    }

    static func save(_ source: URL?, as name: String, in directory: URL, screenScraper: ScreenScraperClient?) async -> URL? {
        guard let source else { return nil }
        if source.isFileURL {
            return FileManager.default.fileExists(atPath: source.path) ? source : nil
        }

        let data: Data?
        if source.host?.localizedCaseInsensitiveContains("screenscraper") == true {
            data = try? await screenScraper?.download(source)
        } else {
            data = try? await URLSession.shared.data(from: source).0
        }
        guard let data, data.count > 64 else { return nil }

        // A short hash of the source keeps files from different providers from overwriting each other.
        let suffix = Insecure.MD5.hash(data: Data(source.absoluteString.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
        let destination = directory.appendingPathComponent("\(name)-\(suffix).\(fileExtension(for: data))")
        do {
            try data.write(to: destination, options: .atomic)
            return destination
        } catch {
            return nil
        }
    }

    /// Media URLs don't reliably carry an extension, so sniff the bytes.
    static func fileExtension(for data: Data) -> String {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return "jpg" }
        if bytes.starts(with: [0x47, 0x49, 0x46]) { return "gif" }
        if bytes.count >= 12, Array(bytes[0...3]) == [0x52, 0x49, 0x46, 0x46], Array(bytes[8...11]) == [0x57, 0x45, 0x42, 0x50] { return "webp" }
        if bytes.starts(with: [0x25, 0x50, 0x44, 0x46]) { return "pdf" }
        // MP4 and MOV files have "ftyp" at bytes 4–7.
        if bytes.count >= 8, Array(bytes[4...7]) == [0x66, 0x74, 0x79, 0x70] { return "mp4" }
        return "img"
    }
}
