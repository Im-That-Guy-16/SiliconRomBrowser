import Foundation

enum IGDBError: LocalizedError {
    case missingCredentials
    case rejected(String)

    var errorDescription: String? {
        switch self {
        case .missingCredentials:
            "Add your IGDB (Twitch) Client ID and Client Secret in Settings first."
        case let .rejected(message):
            message
        }
    }
}

/// Talks to IGDB's v4 API. Keeps the Twitch token and stays under IGDB's 4 requests per second.
actor IGDBClient {
    nonisolated static let providerName = MetadataProvider.igdb.rawValue

    /// Game types worth matching: main games, standalone expansions, remakes, remasters, expanded games and ports.
    /// DLC, bundles, mods, episodes, seasons and packs are skipped.
    nonisolated static let playableGameTypes: Set<Int> = [0, 4, 8, 9, 10, 11]

    private static let gameFields = """
    fields id,name,summary,storyline,first_release_date,total_rating,url,game_type,platforms.id,platforms.name,\
    cover.image_id,artworks.image_id,screenshots.image_id,genres.name,involved_companies.company.name,\
    involved_companies.developer,involved_companies.publisher,game_modes.name,videos.video_id,alternative_names.name;
    """

    private var credentials: IGDBCredentials
    private var token: (value: String, expiresAt: Date)?
    private var recentRequests: [Date] = []
    private let session: URLSession

    init(credentials: IGDBCredentials) {
        self.credentials = credentials.trimmedCopy
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        session = URLSession(configuration: configuration)
    }

    func update(credentials: IGDBCredentials) {
        let trimmed = credentials.trimmedCopy
        if trimmed != self.credentials {
            token = nil
        }
        self.credentials = trimmed
    }

    // MARK: - Queries

    func testConnection() async throws -> String {
        let games = try await search(title: "Hollow Knight", platformIDs: [])
        return games.isEmpty
            ? "Connected to IGDB, but the test search returned nothing."
            : "Connected to IGDB. Test search found \(games.count) result\(games.count == 1 ? "" : "s")."
    }

    func search(title: String, platformIDs: [Int]) async throws -> [IGDBGame] {
        var body = "search \"\(Self.escaped(title))\";\n\(Self.gameFields)\n"
        if !platformIDs.isEmpty {
            body += "where platforms = (\(platformIDs.map(String.init).joined(separator: ",")));\n"
        }
        body += "limit 25;"
        return try await games(body: body)
    }

    func game(id: String) async throws -> IGDBGame? {
        guard let numericID = Int(id) else { return nil }
        return try await games(body: "\(Self.gameFields)\nwhere id = \(numericID); limit 1;").first
    }

    // MARK: - Transport

    private func games(body: String) async throws -> [IGDBGame] {
        guard credentials.isUsable else { throw IGDBError.missingCredentials }
        let list = try await post(endpoint: "games", body: body, retryOnAuthFailure: true)
        return list.compactMap(IGDBGame.init(dictionary:))
    }

    private func post(endpoint: String, body: String, retryOnAuthFailure: Bool) async throws -> [[String: Any]] {
        let accessToken = try await accessToken()
        guard let url = URL(string: "https://api.igdb.com/v4/\(endpoint)") else { throw URLError(.badURL) }

        var configured = URLRequest(url: url)
        configured.httpMethod = "POST"
        configured.setValue("application/json", forHTTPHeaderField: "Accept")
        configured.setValue(credentials.clientID, forHTTPHeaderField: "Client-ID")
        configured.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        configured.httpBody = Data(body.utf8)
        let request = configured

        for attempt in 0..<3 {
            await throttle()
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200

            if status == 429, attempt < 2 {
                try await Task.sleep(for: .seconds(1 + attempt))
                continue
            }
            if status == 401, retryOnAuthFailure {
                token = nil
                return try await post(endpoint: endpoint, body: body, retryOnAuthFailure: false)
            }
            guard (200..<300).contains(status) else {
                let text = String(data: data, encoding: .utf8)?.trimmed ?? ""
                throw IGDBError.rejected("IGDB returned HTTP \(status)\(text.isEmpty ? "." : ": \(text)")")
            }
            return (try JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
        }
        throw IGDBError.rejected("IGDB rate limit reached. Try again in a moment.")
    }

    private func accessToken() async throws -> String {
        if let token, token.expiresAt > Date().addingTimeInterval(120) {
            return token.value
        }
        guard credentials.isUsable else { throw IGDBError.missingCredentials }

        var components = URLComponents(string: "https://id.twitch.tv/oauth2/token")
        components?.queryItems = [
            URLQueryItem(name: "client_id", value: credentials.clientID),
            URLQueryItem(name: "client_secret", value: credentials.clientSecret),
            URLQueryItem(name: "grant_type", value: "client_credentials")
        ]
        guard let url = components?.url else { throw URLError(.badURL) }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard (200..<300).contains(status) else {
            throw IGDBError.rejected("Twitch rejected the IGDB Client ID or Client Secret (HTTP \(status)).")
        }
        let object = (try JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard let value = object["access_token"] as? String else {
            throw IGDBError.rejected("Twitch didn't return an IGDB access token.")
        }
        let expiresIn = (object["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        token = (value, Date().addingTimeInterval(expiresIn))
        return value
    }

    /// IGDB allows 4 requests per second per client.
    private func throttle() async {
        while true {
            let now = Date()
            recentRequests.removeAll { now.timeIntervalSince($0) >= 1 }
            if recentRequests.count < 4 {
                recentRequests.append(now)
                return
            }
            let wait = 1 - now.timeIntervalSince(recentRequests[0]) + 0.02
            try? await Task.sleep(for: .seconds(max(0.05, wait)))
        }
    }

    private static func escaped(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}

struct IGDBGame: Sendable {
    let id: Int
    let name: String
    let summary: String?
    let releaseDate: String?
    let gameType: Int?
    let rating: Double?
    let pageURL: URL?
    let platformIDs: [Int]
    let platformNames: [String]
    let genres: [String]
    let developers: [String]
    let publishers: [String]
    let modes: [String]
    let alternativeNames: [String]
    let coverImageID: String?
    let artworkImageIDs: [String]
    let screenshotImageIDs: [String]
    let videoID: String?

    var isPlayable: Bool {
        gameType.map { IGDBClient.playableGameTypes.contains($0) } ?? true
    }

    var allNames: [String] {
        [name] + alternativeNames
    }

    init?(dictionary: [String: Any]) {
        guard let id = (dictionary["id"] as? NSNumber)?.intValue, let name = (dictionary["name"] as? String)?.trimmed.nilIfEmpty else {
            return nil
        }
        self.id = id
        self.name = name
        summary = (dictionary["summary"] as? String)?.trimmed.nilIfEmpty ?? (dictionary["storyline"] as? String)?.trimmed.nilIfEmpty
        releaseDate = (dictionary["first_release_date"] as? NSNumber).map { Self.dateFormatter.string(from: Date(timeIntervalSince1970: $0.doubleValue)) }
        gameType = (dictionary["game_type"] as? NSNumber)?.intValue
        rating = (dictionary["total_rating"] as? NSNumber)?.doubleValue
        pageURL = (dictionary["url"] as? String).flatMap(URL.init(string:))

        let platforms = dictionary["platforms"] as? [[String: Any]] ?? []
        platformIDs = platforms.compactMap { ($0["id"] as? NSNumber)?.intValue }
        platformNames = platforms.compactMap { $0["name"] as? String }

        genres = Self.names(dictionary["genres"])
        modes = Self.names(dictionary["game_modes"])
        alternativeNames = Self.names(dictionary["alternative_names"])

        let involved = dictionary["involved_companies"] as? [[String: Any]] ?? []
        func companies(_ role: String) -> [String] {
            involved.compactMap { entry in
                guard (entry[role] as? NSNumber)?.boolValue == true else { return nil }
                return (entry["company"] as? [String: Any])?["name"] as? String
            }
        }
        developers = companies("developer")
        publishers = companies("publisher")

        coverImageID = (dictionary["cover"] as? [String: Any])?["image_id"] as? String
        artworkImageIDs = (dictionary["artworks"] as? [[String: Any]] ?? []).compactMap { $0["image_id"] as? String }
        screenshotImageIDs = (dictionary["screenshots"] as? [[String: Any]] ?? []).compactMap { $0["image_id"] as? String }
        videoID = (dictionary["videos"] as? [[String: Any]] ?? []).lazy.compactMap { $0["video_id"] as? String }.first
    }

    func metadata(platformName fallbackPlatform: String?) -> GameMetadata {
        GameMetadata(
            provider: IGDBClient.providerName,
            providerID: String(id),
            systemID: nil,
            matchedTitle: name,
            matchedBy: nil,
            summary: summary,
            releaseDate: releaseDate,
            platformName: fallbackPlatform ?? platformNames.first,
            ageRating: nil,
            score: rating.map { $0 / 5 },
            players: modes.isEmpty ? nil : modes.joined(separator: ", "),
            genres: genres,
            developers: developers,
            publishers: publishers,
            aliases: alternativeNames,
            coverImageURL: coverImageID.map { Self.imageURL($0, size: "cover_big_2x") },
            cover3DImageURL: nil,
            logoImageURL: nil,
            heroImageURL: (artworkImageIDs.first ?? screenshotImageIDs.first).map { Self.imageURL($0, size: "1080p") },
            bannerImageURL: artworkImageIDs.dropFirst().first.map { Self.imageURL($0, size: "1080p") },
            screenshotImageURLs: screenshotImageIDs.prefix(4).map { Self.imageURL($0, size: "1080p") },
            videoURL: nil,
            manualURL: nil,
            youtubeURL: videoID.flatMap { URL(string: "https://www.youtube.com/watch?v=\($0)") },
            sourceIDs: [IGDBClient.providerName: String(id)],
            igdbPageURL: pageURL
        )
    }

    func match() -> GameMetadataMatch {
        GameMetadataMatch(
            provider: .igdb,
            providerID: String(id),
            systemID: nil,
            title: name,
            platformName: platformNames.prefix(3).joined(separator: ", ").nilIfEmpty,
            releaseDate: releaseDate,
            summary: summary,
            genres: genres,
            previewImageURL: coverImageID.map { Self.imageURL($0, size: "cover_small_2x") }
        )
    }

    static func imageURL(_ imageID: String, size: String) -> URL {
        URL(string: "https://images.igdb.com/igdb/image/upload/t_\(size)/\(imageID).jpg")!
    }

    private static func names(_ value: Any?) -> [String] {
        (value as? [[String: Any]] ?? []).compactMap { ($0["name"] as? String)?.trimmed.nilIfEmpty }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}
