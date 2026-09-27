import Foundation

/// Walks a platform's folders and linked paths. Runs off the main actor.
enum LibraryScanner {
    struct Result: Sendable {
        var items: [LibraryItem]
        /// Paths kept from the previous scan because their folder or drive is currently missing.
        var offlinePaths: Set<String>
        var missingFolders: [String]
    }

    /// Companion files that are opened through a sheet file (.cue, .ccd, .mds, .gdi) instead of on their own.
    private static let sheetCompanions: [String: Set<String>] = [
        "cue": ["bin", "img", "wav"],
        "ccd": ["img", "sub"],
        "mds": ["mdf"],
        "gdi": ["bin", "raw"],
        "toc": ["bin"]
    ]

    static func scan(platform: Platform, previous: [LibraryItem], excludedAppPaths: Set<String>) -> Result {
        var items: [LibraryItem] = []
        var offlinePaths = Set<String>()
        var missingFolders: [String] = []
        var seenPaths = Set<String>()
        let fileManager = FileManager.default

        if platform.kind == .commands {
            let entries = platform.commandGames.map { entry in
                LibraryItem(
                    path: entry.itemPath(platformID: platform.id),
                    title: entry.title,
                    kind: .command,
                    size: 0,
                    discNumber: nil,
                    tags: [entry.value],
                    bundleIdentifier: nil
                )
            }
            return Result(items: entries, offlinePaths: [], missingFolders: [])
        }

        let hidden = Set(platform.excludedPaths)
        func append(_ newItems: [LibraryItem]) {
            for item in newItems where !hidden.contains(item.path) && seenPaths.insert(item.path).inserted {
                items.append(item)
            }
        }

        for folder in platform.folders {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                missingFolders.append(folder.path)
                let prefix = folder.path.hasSuffix("/") ? folder.path : folder.path + "/"
                let kept = previous.filter { $0.path.hasPrefix(prefix) }
                append(kept)
                offlinePaths.formUnion(kept.map(\.path))
                continue
            }

            switch platform.kind {
            case .emulated:
                append(romItems(in: folder.url, extensions: platform.normalizedExtensions))
            case .macApps:
                append(appItems(in: folder.url, onlyGames: folder.onlyGameApps, excluded: excludedAppPaths))
            case .commands:
                break
            }
        }

        for path in platform.linkedPaths {
            let url = URL(fileURLWithPath: path)
            guard fileManager.fileExists(atPath: path) else {
                if let kept = previous.first(where: { $0.path == path }) {
                    append([kept])
                    offlinePaths.insert(path)
                }
                continue
            }
            if url.pathExtension.lowercased() == "app" {
                if let item = appItem(at: url) {
                    append([item])
                }
            } else if let item = romItem(at: url) {
                append([item])
            }
        }

        return Result(items: items, offlinePaths: offlinePaths, missingFolders: missingFolders)
    }

    static func romItems(in directory: URL, extensions: Set<String>) -> [LibraryItem] {
        guard !extensions.isEmpty,
              let enumerator = FileManager.default.enumerator(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
              )
        else {
            return []
        }

        var filesByDirectory: [String: [URL]] = [:]
        for case let url as URL in enumerator {
            guard extensions.contains(url.pathExtension.lowercased()) else { continue }
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            filesByDirectory[url.deletingLastPathComponent().path, default: []].append(url)
        }

        var items: [LibraryItem] = []
        for (_, files) in filesByDirectory {
            let sheetExtensions = Set(files.map { $0.pathExtension.lowercased() }).intersection(sheetCompanions.keys)
            let hiddenCompanions = sheetExtensions.reduce(into: Set<String>()) { $0.formUnion(sheetCompanions[$1] ?? []) }

            for file in files {
                let fileExtension = file.pathExtension.lowercased()
                if hiddenCompanions.contains(fileExtension) && !sheetExtensions.contains(fileExtension) {
                    continue
                }
                if let item = romItem(at: file) {
                    items.append(item)
                }
            }
        }
        return items
    }

    static func romItem(at url: URL) -> LibraryItem? {
        let parsed = TitleParser.parse(fileName: url.lastPathComponent)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { UInt64($0) } ?? 0
        let isPlaylist = url.pathExtension.lowercased() == "m3u"
        return LibraryItem(
            path: url.path,
            title: parsed.title,
            kind: isPlaylist ? .playlist : .file,
            size: isPlaylist ? playlistSize(url) : size,
            discNumber: isPlaylist ? nil : parsed.discNumber,
            tags: parsed.tags,
            bundleIdentifier: nil
        )
    }

    static func appItems(in directory: URL, onlyGames: Bool, excluded: Set<String>) -> [LibraryItem] {
        MacAppInspector.apps(in: directory).compactMap { url in
            guard !excluded.contains(url.standardizedFileURL.path) else { return nil }
            guard let info = MacAppInspector.inspect(appAt: url) else { return nil }
            guard !onlyGames || info.looksLikeGame else { return nil }
            return item(for: info)
        }
    }

    static func appItem(at url: URL) -> LibraryItem? {
        MacAppInspector.inspect(appAt: url).map(item(for:))
    }

    private static func item(for info: MacAppInspector.AppInfo) -> LibraryItem {
        LibraryItem(
            path: info.path,
            title: TitleParser.movingTrailingArticle(info.name),
            kind: .app,
            size: MacAppInspector.bundleSize(at: URL(fileURLWithPath: info.path)),
            discNumber: nil,
            tags: [],
            bundleIdentifier: info.bundleIdentifier
        )
    }

    /// Paths listed in an .m3u, resolved relative to the playlist.
    static func playlistEntries(_ url: URL) -> [URL] {
        guard let text = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else {
            return []
        }
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            let entry = String(line).trimmed
            guard !entry.isEmpty, !entry.hasPrefix("#") else { return nil }
            return entry.hasPrefix("/") ? URL(fileURLWithPath: entry) : url.deletingLastPathComponent().appendingPathComponent(entry)
        }
    }

    private static func playlistSize(_ url: URL) -> UInt64 {
        playlistEntries(url).reduce(0) { total, entry in
            total + UInt64((try? entry.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    /// Groups scanned items into games. A playlist and its discs share a title, so they land in one game.
    static func group(items: [LibraryItem], platformID: String, offlinePaths: Set<String>) -> [(id: String, title: String, items: [LibraryItem], isAvailable: Bool)] {
        let grouped = Dictionary(grouping: items) { TitleParser.gameKey(for: $0.title) }
        return grouped.map { key, items in
            let sorted = items.sorted { lhs, rhs in
                if lhs.kind != rhs.kind { return lhs.kind == .playlist }
                if lhs.discNumber != rhs.discNumber { return (lhs.discNumber ?? 0) < (rhs.discNumber ?? 0) }
                return lhs.fileName.localizedStandardCompare(rhs.fileName) == .orderedAscending
            }
            let title = sorted.first(where: { $0.kind != .playlist })?.title ?? sorted.first?.title ?? key
            let isAvailable = sorted.contains { !offlinePaths.contains($0.path) }
            return (id: "\(platformID)::\(key)", title: title, items: sorted, isAvailable: isAvailable)
        }
    }
}
