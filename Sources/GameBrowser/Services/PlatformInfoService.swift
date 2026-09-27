import Foundation

/// Builds the platform/console info page from ScreenScraper's system list and Wikipedia.
enum PlatformInfoService {
    /// ScreenScraper's "Mac OS" system. Mac Games scrape game metadata from PC Windows but describe the Mac itself.
    static let macOSSystemID = 146

    static func cachedSystems() -> [ScreenScraperSystem] {
        JSONStore.load([ScreenScraperSystem].self, from: AppPaths.screenScraperSystems) ?? []
    }

    static func refreshSystems(client: ScreenScraperClient) async throws -> [ScreenScraperSystem] {
        let systems = try await client.systems()
        try? JSONStore.save(systems, to: AppPaths.screenScraperSystems)
        return systems
    }

    static func fetchInfo(for platform: Platform, client: ScreenScraperClient?, region: MediaRegion) async throws -> PlatformInfo {
        let infoSystemID = platform.kind == .macApps ? macOSSystemID : platform.screenScraperSystemID

        var systems = cachedSystems()
        if let client, systems.isEmpty || (infoSystemID != nil && !systems.contains(where: { $0.id == infoSystemID })) {
            systems = (try? await refreshSystems(client: client)) ?? systems
        }
        let system = infoSystemID.flatMap { id in systems.first { $0.id == id } }

        let directory = AppPaths.platformMediaDirectory(platformID: platform.id)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        var info = PlatformInfo(
            systemID: system?.id,
            names: [system?.name].compactMap { $0 } + (system?.alternateNames ?? []),
            company: system?.company,
            type: system.map { translatedType($0.type) } ?? nil,
            startYear: system?.startYear,
            endYear: system?.endYear,
            mediaType: system.map { translatedMediaType($0.mediaType) } ?? nil,
            extensions: system?.extensions ?? [],
            summary: nil,
            wikipediaURL: nil,
            photoURL: nil,
            logoURL: nil,
            wheelURL: nil,
            fanartURL: nil,
            controllerURL: nil,
            illustrationURL: nil,
            monochromeLogoURL: nil,
            fetchedAt: Date(),
            version: PlatformInfo.currentVersion
        )

        if platform.kind == .macApps {
            // ScreenScraper's "Mac OS" is the classic 1984–2001 system; only its artwork suits a modern Mac library.
            info.startYear = "1984"
            info.endYear = nil
            info.mediaType = nil
            info.type = "Computer"
            info.extensions = ["app"]
        }

        if let system, let client {
            info.photoURL = await download(system, types: ["photo", "BoitierConsole3D"], name: "photo", region: region, directory: directory, client: client)
            info.wheelURL = await download(system, types: ["wheel", "wheel-carbon", "wheel-steel"], name: "wheel", region: region, directory: directory, client: client)
            info.logoURL = await download(system, types: ["minicon", "icon", "logo-monochrome"], name: "logo", region: region, directory: directory, client: client)
            info.monochromeLogoURL = await download(system, types: ["logo-monochrome"], name: "logo-monochrome", region: region, directory: directory, client: client)
            info.fanartURL = await download(system, types: ["background", "illustration", "steam-grid", "screenmarquee"], name: "fanart", region: region, directory: directory, client: client)
            info.controllerURL = await download(system, types: ["controller"], name: "controller", region: region, directory: directory, client: client)
            info.illustrationURL = await download(system, types: ["illustration"], name: "illustration", region: region, directory: directory, client: client)
        }

        if let summary = try? await WikipediaClient.summary(title: platform.wikipediaTitle, fallbackQuery: system?.name ?? platform.name) {
            info.summary = summary.extract
            info.wikipediaURL = summary.pageURL
        }
        return info
    }

    private static func download(
        _ system: ScreenScraperSystem,
        types: [String],
        name: String,
        region: MediaRegion,
        directory: URL,
        client: ScreenScraperClient
    ) async -> URL? {
        let order = region.fallbackOrder
        for type in types {
            let candidates = system.media.filter { $0.type.caseInsensitiveCompare(type) == .orderedSame && $0.format?.lowercased() != "svg" }
            guard let best = candidates.min(by: { rank($0.region, order) < rank($1.region, order) }) else { continue }
            if let url = await MediaDownloader.save(best.url, as: name, in: directory, screenScraper: client) {
                return url
            }
        }
        return nil
    }

    private static func rank(_ region: String?, _ order: [String]) -> Int {
        guard let region = region?.lowercased() else { return 1 }
        return order.firstIndex(of: region) ?? order.count + 1
    }

    /// ScreenScraper's system list is in French.
    private static func translatedType(_ value: String?) -> String? {
        guard let value else { return nil }
        let map = [
            "Console Portable": "Handheld Console",
            "Ordinateur": "Computer",
            "Accessoire": "Accessory",
            "Machine Virtuelle": "Virtual Machine",
            "Flipper": "Pinball",
            "Autres": "Other"
        ]
        return map[value] ?? value
    }

    private static func translatedMediaType(_ value: String?) -> String? {
        guard let value else { return nil }
        let map = [
            "cartouche": "Cartridge",
            "cd": "CD",
            "dvd": "DVD",
            "disquette": "Floppy Disk",
            "cassette": "Cassette",
            "carte": "Card",
            "bluray": "Blu-ray",
            "telechargement": "Download"
        ]
        return map[value.lowercased()] ?? value.capitalized
    }
}

enum WikipediaClient {
    struct Summary: Sendable {
        let title: String
        let extract: String
        let pageURL: URL?
    }

    private static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("GameBrowser/1.0 (macOS game launcher)", forHTTPHeaderField: "User-Agent")
        return request
    }

    static func summary(title: String?, fallbackQuery: String) async throws -> Summary? {
        if let title = title?.trimmed.nilIfEmpty, let summary = try await pageSummary(title: title) {
            return summary
        }
        guard let found = try await searchPage("\(fallbackQuery) video game console") else { return nil }
        return try await pageSummary(title: found)
    }

    private static func pageSummary(title: String) async throws -> Summary? {
        let encoded = title.replacingOccurrences(of: " ", with: "_")
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? title
        guard let url = URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/\(encoded)") else { return nil }
        let (data, response) = try await URLSession.shared.data(for: request(url))
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["type"] as? String != "disambiguation",
              let extract = (object["extract"] as? String)?.trimmed.nilIfEmpty
        else {
            return nil
        }
        let page = ((object["content_urls"] as? [String: Any])?["desktop"] as? [String: Any])?["page"] as? String
        return Summary(title: object["title"] as? String ?? title, extract: extract, pageURL: page.flatMap(URL.init(string:)))
    }

    private static func searchPage(_ query: String) async throws -> String? {
        var components = URLComponents(string: "https://en.wikipedia.org/w/rest.php/v1/search/page")
        components?.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "limit", value: "1")]
        guard let url = components?.url else { return nil }
        let (data, _) = try await URLSession.shared.data(for: request(url))
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let pages = object?["pages"] as? [[String: Any]]
        return pages?.first?["key"] as? String
    }
}
