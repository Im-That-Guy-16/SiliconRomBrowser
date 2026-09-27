import Foundation

enum ScreenScraperError: LocalizedError {
    case missingCredentials
    case notFound
    case rejected(String)
    case quotaExceeded(String)
    case timedOut

    var errorDescription: String? {
        switch self {
        case .missingCredentials:
            "Add your ScreenScraper account in Settings first."
        case .notFound:
            "ScreenScraper has no match for this game."
        case let .rejected(message):
            message
        case let .quotaExceeded(message):
            "ScreenScraper limit reached: \(message)"
        case .timedOut:
            "ScreenScraper took too long to answer. Try again in a moment."
        }
    }
}

/// Talks to the ScreenScraper v2 API. All requests pass through one limiter that respects the account's thread cap.
actor ScreenScraperClient {
    nonisolated static let providerName = "ScreenScraper"
    private static let accountParameterNames: Set<String> = ["devid", "devpassword", "softname", "ssid", "sspassword", "output"]

    private var credentials: ScreenScraperCredentials
    private var maxThreads = 1
    private var activeRequests = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private let session: URLSession

    init(credentials: ScreenScraperCredentials) {
        self.credentials = credentials.trimmedCopy
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 45
        configuration.httpMaximumConnectionsPerHost = 8
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
    }

    func update(credentials: ScreenScraperCredentials) {
        self.credentials = credentials.trimmedCopy
    }

    var allowedThreads: Int { maxThreads }

    // MARK: - Account

    struct AccountInfo: Sendable {
        let username: String?
        let level: String?
        let maxThreads: Int
        let requestsToday: Int?
        let maxRequestsPerDay: Int?
    }

    func accountInfo() async throws -> AccountInfo {
        guard credentials.hasMemberCredentials else {
            // Developer-only access works, but ScreenScraper can only report quotas for member accounts.
            _ = try await json(endpoint: "ssinfraInfos.php", query: [])
            return AccountInfo(username: nil, level: nil, maxThreads: 1, requestsToday: nil, maxRequestsPerDay: nil)
        }

        let object = try await json(endpoint: "ssuserInfos.php", query: [])
        let user = (object["response"] as? [String: Any])?["ssuser"] as? [String: Any] ?? [:]
        let threads = max(1, SSValue.int(user["maxthreads"]) ?? 1)
        maxThreads = threads
        return AccountInfo(
            username: SSValue.string(user["id"]),
            level: SSValue.string(user["niveau"]),
            maxThreads: threads,
            requestsToday: SSValue.int(user["requeststoday"]),
            maxRequestsPerDay: SSValue.int(user["maxrequestsperday"])
        )
    }

    // MARK: - Systems

    func systems() async throws -> [ScreenScraperSystem] {
        let object = try await json(endpoint: "systemesListe.php", query: [], timeout: 90)
        let list = (object["response"] as? [String: Any])?["systemes"] as? [[String: Any]] ?? []
        return list.compactMap(Self.system(from:)).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func system(from dictionary: [String: Any]) -> ScreenScraperSystem? {
        guard let id = SSValue.int(dictionary["id"]) else { return nil }
        let names = dictionary["noms"] as? [String: Any] ?? [:]
        let primary = SSValue.string(names["nom_eu"]) ?? SSValue.string(names["nom_us"]) ?? SSValue.string(names["nom_jp"]) ?? "System \(id)"
        var alternates = [names["nom_us"], names["nom_launchbox"], names["nom_hyperspin"]].compactMap { SSValue.string($0) }
        alternates += (SSValue.string(names["noms_commun"]) ?? "").split(separator: ",").map { String($0).trimmed }
        var seen = Set([primary.lowercased()])
        alternates = alternates.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }

        return ScreenScraperSystem(
            id: id,
            name: primary,
            alternateNames: alternates,
            company: SSValue.string(dictionary["compagnie"]),
            type: SSValue.string(dictionary["type"]),
            startYear: SSValue.string(dictionary["datedebut"]),
            endYear: SSValue.string(dictionary["datefin"]),
            mediaType: SSValue.string(dictionary["supporttype"]),
            extensions: (SSValue.string(dictionary["extensions"]) ?? "").split(separator: ",").map { String($0).trimmed }.filter { !$0.isEmpty },
            media: medias(from: dictionary["medias"])
        )
    }

    // MARK: - Games

    struct FileFingerprint: Sendable {
        let fileName: String
        let size: UInt64
        let crc: String?
        let md5: String?
        let sha1: String?
    }

    /// Exact lookup by file hash and/or file name. Returns nil when ScreenScraper has no match.
    func game(matching fingerprint: FileFingerprint, systemID: Int) async throws -> SSGame? {
        var query: [URLQueryItem] = [
            URLQueryItem(name: "systemeid", value: String(systemID)),
            URLQueryItem(name: "romtype", value: "rom"),
            URLQueryItem(name: "romnom", value: fingerprint.fileName),
            URLQueryItem(name: "romtaille", value: String(fingerprint.size))
        ]
        if let crc = fingerprint.crc { query.append(URLQueryItem(name: "crc", value: crc)) }
        if let md5 = fingerprint.md5 { query.append(URLQueryItem(name: "md5", value: md5)) }
        if let sha1 = fingerprint.sha1 { query.append(URLQueryItem(name: "sha1", value: sha1)) }

        do {
            let object = try await json(endpoint: "jeuInfos.php", query: query)
            guard let game = (object["response"] as? [String: Any])?["jeu"] as? [String: Any] else { return nil }
            return SSGame(dictionary: game)
        } catch ScreenScraperError.notFound {
            return nil
        }
    }

    func game(id: String, systemID: Int?) async throws -> SSGame? {
        var query = [
            URLQueryItem(name: "gameid", value: id),
            URLQueryItem(name: "romtype", value: "rom"),
            URLQueryItem(name: "romnom", value: "game"),
            URLQueryItem(name: "romtaille", value: "0")
        ]
        if let systemID {
            query.append(URLQueryItem(name: "systemeid", value: String(systemID)))
        }
        do {
            let object = try await json(endpoint: "jeuInfos.php", query: query)
            guard let game = (object["response"] as? [String: Any])?["jeu"] as? [String: Any] else { return nil }
            return SSGame(dictionary: game)
        } catch ScreenScraperError.notFound {
            return nil
        }
    }

    func search(title: String, systemID: Int?) async throws -> [SSGame] {
        var query = [URLQueryItem(name: "recherche", value: title)]
        if let systemID {
            query.append(URLQueryItem(name: "systemeid", value: String(systemID)))
        }
        do {
            let object = try await json(endpoint: "jeuRecherche.php", query: query, timeout: 60)
            let games = (object["response"] as? [String: Any])?["jeux"] as? [[String: Any]] ?? []
            return games.compactMap(SSGame.init(dictionary:)).filter { !$0.id.isEmpty && $0.id != "0" }
        } catch ScreenScraperError.notFound {
            return []
        }
    }

    // MARK: - Media

    /// Downloads a media URL, re-adding the account parameters stripped before it was stored.
    func download(_ url: URL) async throws -> Data {
        guard credentials.isUsable else { throw ScreenScraperError.missingCredentials }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw URLError(.badURL) }
        let kept = (components.queryItems ?? []).filter { !Self.accountParameterNames.contains($0.name) }
        components.queryItems = accountQuery(includeOutput: false) + kept
        guard let authenticated = components.url else { throw URLError(.badURL) }

        let (data, response) = try await limited { try await self.session.data(from: authenticated) }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw try Self.error(statusCode: http.statusCode, data: data)
        }
        // ScreenScraper answers some missing media with a short text body instead of an HTTP error.
        if data.count < 128, let text = String(data: data, encoding: .utf8), text.localizedCaseInsensitiveContains("NOMEDIA") || text.localizedCaseInsensitiveContains("erreur") {
            throw ScreenScraperError.notFound
        }
        return data
    }

    nonisolated static func strippingAccount(from url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.queryItems = components.queryItems?.filter { !accountParameterNames.contains($0.name) }
        return components.url ?? url
    }

    nonisolated static func medias(from value: Any?) -> [ScreenScraperMedia] {
        let list = value as? [[String: Any]] ?? []
        return list.compactMap { dictionary in
            guard let type = SSValue.string(dictionary["type"]),
                  let urlString = SSValue.string(dictionary["url"]),
                  let url = URL(string: urlString)
            else {
                return nil
            }
            return ScreenScraperMedia(
                type: type,
                region: SSValue.string(dictionary["region"]),
                url: strippingAccount(from: url),
                format: SSValue.string(dictionary["format"])
            )
        }
    }

    // MARK: - Transport

    private func accountQuery(includeOutput: Bool = true) -> [URLQueryItem] {
        var items = [
            URLQueryItem(name: "devid", value: credentials.devUsername),
            URLQueryItem(name: "devpassword", value: credentials.devPassword),
            URLQueryItem(name: "softname", value: credentials.softwareName)
        ]
        if credentials.hasMemberCredentials {
            items.append(URLQueryItem(name: "ssid", value: credentials.memberUsername))
            items.append(URLQueryItem(name: "sspassword", value: credentials.memberPassword))
        }
        if includeOutput {
            items.append(URLQueryItem(name: "output", value: "json"))
        }
        return items
    }

    private func json(endpoint: String, query: [URLQueryItem], timeout: TimeInterval = 45) async throws -> [String: Any] {
        guard credentials.isUsable else { throw ScreenScraperError.missingCredentials }
        guard var components = URLComponents(string: "https://api.screenscraper.fr/api2/\(endpoint)") else {
            throw URLError(.badURL)
        }
        components.queryItems = accountQuery() + query
        guard let url = components.url else { throw URLError(.badURL) }

        var configured = URLRequest(url: url)
        configured.timeoutInterval = timeout
        let request = configured

        for attempt in 0..<3 {
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await limited { try await self.session.data(for: request) }
            } catch let error as URLError where error.code == .timedOut {
                throw ScreenScraperError.timedOut
            }

            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 200
            if statusCode == 429, attempt < 2 {
                // Too many threads or requests per minute; back off and retry.
                try await Task.sleep(for: .seconds(4 * (attempt + 1)))
                continue
            }
            guard (200..<300).contains(statusCode) else {
                throw try Self.error(statusCode: statusCode, data: data)
            }
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                let text = String(data: data, encoding: .utf8)?.trimmed ?? ""
                throw ScreenScraperError.rejected(text.isEmpty ? "ScreenScraper returned an unreadable response." : text)
            }
            return object
        }
        throw ScreenScraperError.quotaExceeded("too many requests, try again shortly")
    }

    private static func error(statusCode: Int, data: Data) throws -> ScreenScraperError {
        let text = String(data: data, encoding: .utf8)?.trimmed ?? ""
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        switch statusCode {
        case 404:
            return .notFound
        case 400 where folded.contains("non trouvee"):
            return .notFound
        case 401, 403:
            if folded.contains("developpeur") {
                return .rejected("ScreenScraper rejected the developer credentials. Check Dev username, Dev password and Software name in Settings.")
            }
            if folded.contains("utilisateur") || folded.contains("identifiants") {
                return .rejected("ScreenScraper rejected your member username or password.")
            }
            return .rejected("ScreenScraper refused access (HTTP \(statusCode)). \(text)")
        case 423:
            return .rejected("The ScreenScraper API is closed right now (server maintenance or overload). Try later.")
        case 426:
            return .rejected("ScreenScraper blocked this software name. Update the Software name in Settings.")
        case 429, 430, 431:
            return .quotaExceeded(text.isEmpty ? "HTTP \(statusCode)" : text)
        default:
            return .rejected("ScreenScraper error (HTTP \(statusCode)). \(text)")
        }
    }

    private func limited<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T {
        await acquire()
        defer { release() }
        return try await operation()
    }

    private func acquire() async {
        if activeRequests < maxThreads {
            activeRequests += 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty {
            activeRequests -= 1
        } else {
            // Hand the slot straight to the next waiter.
            waiters.removeFirst().resume()
        }
    }
}

/// Tolerant readers for ScreenScraper's JSON, which mixes strings and numbers freely.
enum SSValue {
    static func string(_ value: Any?) -> String? {
        if let string = value as? String {
            let trimmed = string.trimmed
            return trimmed.isEmpty ? nil : trimmed
        }
        if let number = value as? NSNumber {
            return number.stringValue
        }
        if let dictionary = value as? [String: Any] {
            return string(dictionary["text"])
        }
        return nil
    }

    static func int(_ value: Any?) -> Int? {
        if let int = value as? Int { return int }
        if let number = value as? NSNumber { return number.intValue }
        if let text = string(value) { return Int(text) }
        return nil
    }

    /// Picks from `[{"region"|"langue": "...", "text": "..."}]` using a preference order.
    static func localized(_ value: Any?, key: String, preferred: [String]) -> String? {
        guard let list = value as? [[String: Any]], !list.isEmpty else { return string(value) }
        for code in preferred {
            if let match = list.first(where: { string($0[key])?.lowercased() == code }), let text = string(match["text"]) {
                return text
            }
        }
        return list.lazy.compactMap { string($0["text"]) }.first
    }
}

struct SSGame: Sendable {
    let id: String
    let systemID: Int?
    let systemName: String?
    let names: [(region: String, text: String)]
    let raw: SendableDictionary
    let medias: [ScreenScraperMedia]

    /// SHA-1 of the ROM ScreenScraper matched, when the lookup was by file.
    var romSHA1: String? {
        SSValue.string((raw.value["rom"] as? [String: Any])?["romsha1"])
    }

    init?(dictionary: [String: Any]) {
        guard let id = SSValue.string(dictionary["id"]) else { return nil }
        self.id = id
        let system = dictionary["systeme"] as? [String: Any]
        systemID = SSValue.int(system?["id"])
        systemName = SSValue.string(system?["text"])
        names = (dictionary["noms"] as? [[String: Any]] ?? []).compactMap { entry in
            guard let text = SSValue.string(entry["text"]) else { return nil }
            return (SSValue.string(entry["region"])?.lowercased() ?? "", text)
        }
        raw = SendableDictionary(value: dictionary)
        medias = ScreenScraperClient.medias(from: dictionary["medias"])
    }

    func title(region: MediaRegion) -> String {
        let name = region.fallbackOrder.lazy.compactMap { code in names.first(where: { $0.region == code })?.text }.first
            ?? names.first?.text
            ?? "Unknown"
        // ScreenScraper often uses French spacing before colons ("Pokémon : Blue Version").
        return name.replacingOccurrences(of: " : ", with: ": ")
    }

    func match(region: MediaRegion, language: String) -> GameMetadataMatch {
        let metadata = metadata(region: region, language: language)
        return GameMetadataMatch(
            provider: .screenScraper,
            providerID: id,
            systemID: systemID,
            title: metadata.matchedTitle,
            platformName: systemName,
            releaseDate: metadata.releaseDate,
            summary: metadata.summary,
            genres: metadata.genres,
            // ScreenScraper media needs account details, so there's no free preview image.
            previewImageURL: nil
        )
    }

    /// Metadata with remote media URLs. MediaDownloader swaps them for local files.
    func metadata(region: MediaRegion, language: String) -> GameMetadata {
        let dictionary = raw.value
        let languages = [language, "en", "fr"]
        let regions = region.fallbackOrder

        let genres = (dictionary["genres"] as? [[String: Any]] ?? []).compactMap {
            SSValue.localized($0["noms"], key: "langue", preferred: languages)
        }
        let classifications = (dictionary["classifications"] as? [[String: Any]] ?? []).compactMap { entry -> String? in
            guard let type = SSValue.string(entry["type"]), let text = SSValue.string(entry["text"]) else { return nil }
            return "\(type) \(text)"
        }
        let boardOrder: [String] = switch region {
        case .europe: ["PEGI", "ELSPA", "USK", "ESRB"]
        case .usa, .world: ["ESRB", "PEGI", "ELSPA"]
        case .japan: ["CERO", "ESRB", "PEGI"]
        }
        let preferredRating = boardOrder.lazy.compactMap { board in
            classifications.first { $0.hasPrefix(board + " ") }
        }.first ?? classifications.first

        let screenshots = ["ss", "sstitle"].compactMap { bestMedia(types: [$0], region: region)?.url }

        return GameMetadata(
            provider: ScreenScraperClient.providerName,
            providerID: id,
            systemID: systemID,
            matchedTitle: title(region: region),
            matchedBy: nil,
            summary: SSValue.localized(dictionary["synopsis"], key: "langue", preferred: languages),
            releaseDate: SSValue.localized(dictionary["dates"], key: "region", preferred: regions),
            platformName: systemName,
            ageRating: preferredRating,
            score: SSValue.string(dictionary["note"]).flatMap(Double.init),
            players: SSValue.string(dictionary["joueurs"]),
            genres: genres,
            developers: [SSValue.string(dictionary["developpeur"])].compactMap { $0 },
            publishers: [SSValue.string(dictionary["editeur"])].compactMap { $0 },
            aliases: Array(Set(names.map(\.text))).sorted(),
            coverImageURL: bestMedia(types: ["box-2D"], region: region)?.url,
            cover3DImageURL: bestMedia(types: ["box-3D"], region: region)?.url,
            logoImageURL: bestMedia(types: ["wheel-hd", "wheel"], region: region)?.url,
            heroImageURL: bestMedia(types: ["fanart"], region: region)?.url,
            bannerImageURL: bestMedia(types: ["screenmarquee", "steamgrid", "marquee"], region: region)?.url,
            screenshotImageURLs: screenshots,
            videoURL: bestMedia(types: ["video-normalized", "video"], region: region)?.url,
            manualURL: bestMedia(types: ["manuel"], region: region)?.url,
            youtubeURL: nil,
            sourceIDs: [ScreenScraperClient.providerName: id],
            igdbPageURL: nil
        )
    }

    /// Region matters more than type order: a European standard wheel beats a Japanese HD wheel for a European user.
    func bestMedia(types: [String], region: MediaRegion) -> ScreenScraperMedia? {
        let order = region.fallbackOrder
        var best: (media: ScreenScraperMedia, score: Double)?
        for (typeIndex, type) in types.enumerated() {
            for media in medias where media.type.caseInsensitiveCompare(type) == .orderedSame {
                let score = rank(media.region, order) * 10 + Double(typeIndex)
                if best == nil || score < best!.score {
                    best = (media, score)
                }
            }
        }
        return best?.media
    }

    private func rank(_ region: String?, _ order: [String]) -> Double {
        guard let region = region?.lowercased() else { return 1.5 }
        return Double(order.firstIndex(of: region) ?? order.count + 1)
    }
}

/// ScreenScraper JSON is only read after parsing, so passing it between actors is safe.
struct SendableDictionary: @unchecked Sendable {
    let value: [String: Any]
}
