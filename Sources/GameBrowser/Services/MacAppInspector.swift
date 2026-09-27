import Foundation

/// Reads a Mac .app bundle and guesses whether it is a game.
enum MacAppInspector {
    struct AppInfo: Hashable, Identifiable, Sendable {
        let path: String
        let name: String
        let bundleIdentifier: String?
        let category: String?
        let gameSignals: [String]

        var id: String { path }
        var looksLikeGame: Bool { !gameSignals.isEmpty }
    }

    /// Bundle IDs that often look like games but are launchers, stores or tools.
    private static let excludedBundlePrefixes = [
        "com.valvesoftware.steam",
        "net.battle.app",
        "com.epicgames.launcher",
        "com.gog.galaxy",
        "com.apple."
    ]

    static func inspect(appAt url: URL) -> AppInfo? {
        guard url.pathExtension.lowercased() == "app" else { return nil }
        let infoURL = url.appendingPathComponent("Contents/Info.plist")
        let plist = (NSDictionary(contentsOf: infoURL) as? [String: Any]) ?? [:]

        let name = displayName(
            bundleName: (plist["CFBundleDisplayName"] as? String) ?? (plist["CFBundleName"] as? String),
            fileName: url.deletingPathExtension().lastPathComponent
        )
        let bundleIdentifier = plist["CFBundleIdentifier"] as? String
        let category = plist["LSApplicationCategoryType"] as? String

        return AppInfo(
            path: url.path,
            name: name,
            bundleIdentifier: bundleIdentifier,
            category: category,
            gameSignals: gameSignals(appURL: url, bundleIdentifier: bundleIdentifier, category: category)
        )
    }

    /// Picks the most readable of the bundle name and file name: "Frostpunk2" + "Frostpunk 2.app" → "Frostpunk 2".
    static func displayName(bundleName: String?, fileName: String) -> String {
        func normalized(_ value: String) -> String {
            value.unicodeScalars
                .map { CharacterSet.whitespaces.contains($0) ? " " : String($0) }
                .joined()
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmed
        }

        let file = normalized(fileName)
        guard let bundle = bundleName.map(normalized)?.nilIfEmpty else { return splitCamelCase(file) }
        if !bundle.contains(" ") && file.contains(" ") {
            return file
        }
        return splitCamelCase(bundle)
    }

    /// "AngryBirdsReloaded" → "Angry Birds Reloaded". Leaves names with spaces or few capitals alone.
    static func splitCamelCase(_ value: String) -> String {
        guard !value.contains(" ") else { return value }
        let spaced = value
            .replacingOccurrences(of: #"([a-z])([A-Z])"#, with: "$1 $2", options: .regularExpression)
            .replacingOccurrences(of: #"([A-Za-z])([0-9]+)$"#, with: "$1 $2", options: .regularExpression)
        return spaced.split(separator: " ").count >= 2 && value.first?.isUppercase == true ? spaced : value
    }

    static func gameSignals(appURL: URL, bundleIdentifier: String?, category: String?) -> [String] {
        let identifier = bundleIdentifier?.lowercased() ?? ""
        if excludedBundlePrefixes.contains(where: { identifier.hasPrefix($0) }) {
            return []
        }

        var signals: [String] = []
        if category?.localizedCaseInsensitiveContains("games") == true {
            signals.append("Games category")
        }
        if identifier.hasPrefix("unity.") {
            signals.append("Unity bundle ID")
        }

        let contents = appURL.appendingPathComponent("Contents")
        let fileManager = FileManager.default
        let markers: [(String, String)] = [
            ("Frameworks/UnityPlayer.dylib", "Unity"),
            ("Resources/Data/Managed", "Unity"),
            ("MacOS/steam_appid.txt", "Steam"),
            ("Resources/steam_appid.txt", "Steam"),
            ("MacOS/libsteam_api.dylib", "Steam API"),
            ("Frameworks/libsteam_api.dylib", "Steam API"),
            ("Frameworks/libfmod.dylib", "FMOD audio"),
            ("MacOS/libfmod.dylib", "FMOD audio"),
            ("Resources/game.ios", "GameMaker"),
            ("UE4", "Unreal"),
            ("UE", "Unreal")
        ]
        for (relativePath, label) in markers where fileManager.fileExists(atPath: contents.appendingPathComponent(relativePath).path) {
            if !signals.contains(label) {
                signals.append(label)
            }
        }
        return signals
    }

    /// Lists .app bundles in a folder, looking a few levels deep for games that ship inside their own folder.
    static func apps(in directory: URL, maxDepth: Int = 3) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let baseDepth = directory.standardizedFileURL.pathComponents.count
        var apps: [URL] = []
        for case let url as URL in enumerator {
            let depth = url.standardizedFileURL.pathComponents.count - baseDepth
            if url.pathExtension.lowercased() == "app" {
                apps.append(url)
                enumerator.skipDescendants()
                continue
            }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            if values?.isPackage == true || depth >= maxDepth {
                enumerator.skipDescendants()
            } else if values?.isDirectory != true {
                continue
            }
        }
        return apps
    }

    static func bundleSize(at url: URL) -> UInt64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey],
            options: []
        ) else {
            return 0
        }
        var total: UInt64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true {
                total += UInt64(values?.totalFileAllocatedSize ?? 0)
            }
        }
        return total
    }
}
