import Foundation

enum PlatformKind: String, Codable, CaseIterable, Identifiable, Sendable {
    /// ROMs/ISOs launched through a terminal command (usually an emulator).
    case emulated
    /// Native macOS `.app` bundles opened directly.
    case macApps
    /// A list of named games that each launch through a command, with no files to scan
    /// (e.g. a multi-game app like Gen2Recomped that picks the game from an environment variable).
    case commands

    var id: String { rawValue }

    var title: String {
        switch self {
        case .emulated: "Emulated (ROM files + terminal command)"
        case .macApps: "Mac Apps"
        case .commands: "Command Games (no files)"
        }
    }
}

/// One game on a `.commands` platform.
struct CommandGameEntry: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var title: String
    /// Fills `{value}` in the launch command, e.g. `gold`.
    var value: String
    /// Replaces the platform's command for this game only.
    var launchCommand: String?
    /// Title to search metadata sources with, when it differs from the display title.
    var searchTitle: String?
    var screenScraperSystemID: Int?
    var igdbPlatformIDs: [Int]?

    init(
        title: String,
        value: String,
        launchCommand: String? = nil,
        searchTitle: String? = nil,
        screenScraperSystemID: Int? = nil,
        igdbPlatformIDs: [Int]? = nil
    ) {
        self.title = title
        self.value = value
        self.launchCommand = launchCommand
        self.searchTitle = searchTitle
        self.screenScraperSystemID = screenScraperSystemID
        self.igdbPlatformIDs = igdbPlatformIDs
    }

    /// Pseudo path used as the library item's ID, since there's no file.
    func itemPath(platformID: String) -> String {
        "command://\(platformID)/\(id.uuidString)"
    }
}

enum MultiDiscMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Launch disc 1 (or the chosen disc) directly.
    case firstDisc
    /// Write an .m3u playlist of every disc and pass that to the emulator.
    case m3uPlaylist

    var id: String { rawValue }

    var title: String {
        switch self {
        case .firstDisc: "Launch disc 1"
        case .m3uPlaylist: "Generate .m3u playlist"
        }
    }
}

struct LibraryFolder: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var path: String
    /// Mac app folders only: skip apps whose Info.plist is not in a games category.
    var onlyGameApps: Bool = true

    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }

    init(path: String, onlyGameApps: Bool = true) {
        self.path = path
        self.onlyGameApps = onlyGameApps
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        path = try container.decode(String.self, forKey: .path)
        onlyGameApps = try container.decodeIfPresent(Bool.self, forKey: .onlyGameApps) ?? true
    }
}

struct Platform: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var shortName: String
    var kind: PlatformKind
    var symbolName: String
    var fileExtensions: [String]
    var launchCommand: String
    var multiDiscMode: MultiDiscMode
    var screenScraperSystemID: Int?
    /// IGDB platform IDs to search within, best first (e.g. Mac games use [14, 6] for Mac, then PC).
    var igdbPlatformIDs: [Int] = []
    var wikipediaTitle: String?
    var folders: [LibraryFolder]
    /// Individually linked files or .app bundles, outside any scanned folder.
    var linkedPaths: [String]
    /// Files or apps inside scanned folders that the user hid from the library.
    var excludedPaths: [String] = []
    /// Games on a `.commands` platform.
    var commandGames: [CommandGameEntry] = []
    /// User-chosen logo image, used when ScreenScraper has none (or to replace it).
    var customLogoPath: String?
    /// User-chosen background artwork for the platform screen.
    var customBackgroundPath: String?
    /// In big screen, run this platform's games inside the launch panel rather than full screen.
    var playsInPanel = true
    /// `#RRGGBB` glow colour for the big screen bezel. Nil uses the default blue.
    var bezelColorHex: String?
    /// Bezel PNG for the big screen panel: nil matches a file by name automatically, "none" keeps the neon frame,
    /// anything else is a file name in the Bezels folder.
    var bezelImage: String?

    var customLogoURL: URL? { customLogoPath.map { URL(fileURLWithPath: $0) } }
    var customBackgroundURL: URL? { customBackgroundPath.map { URL(fileURLWithPath: $0) } }
    var sortOrder: Int
    var presetID: String?

    init(
        id: String = UUID().uuidString,
        name: String,
        shortName: String,
        kind: PlatformKind,
        symbolName: String = "gamecontroller",
        fileExtensions: [String],
        launchCommand: String,
        multiDiscMode: MultiDiscMode = .firstDisc,
        screenScraperSystemID: Int? = nil,
        igdbPlatformIDs: [Int] = [],
        wikipediaTitle: String? = nil,
        folders: [LibraryFolder] = [],
        linkedPaths: [String] = [],
        commandGames: [CommandGameEntry] = [],
        sortOrder: Int = 0,
        presetID: String? = nil
    ) {
        self.commandGames = commandGames
        self.id = id
        self.name = name
        self.shortName = shortName
        self.kind = kind
        self.symbolName = symbolName
        self.fileExtensions = fileExtensions
        self.launchCommand = launchCommand
        self.multiDiscMode = multiDiscMode
        self.screenScraperSystemID = screenScraperSystemID
        self.igdbPlatformIDs = igdbPlatformIDs
        self.wikipediaTitle = wikipediaTitle
        self.folders = folders
        self.linkedPaths = linkedPaths
        self.sortOrder = sortOrder
        self.presetID = presetID
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, shortName, kind, symbolName, fileExtensions, launchCommand, multiDiscMode
        case screenScraperSystemID, igdbPlatformIDs, wikipediaTitle, folders, linkedPaths, excludedPaths, commandGames, sortOrder, presetID
        case customLogoPath, customBackgroundPath, playsInPanel, bezelColorHex, bezelImage
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        shortName = try container.decodeIfPresent(String.self, forKey: .shortName) ?? name
        kind = try container.decodeIfPresent(PlatformKind.self, forKey: .kind) ?? .emulated
        symbolName = try container.decodeIfPresent(String.self, forKey: .symbolName) ?? "gamecontroller"
        fileExtensions = try container.decodeIfPresent([String].self, forKey: .fileExtensions) ?? []
        launchCommand = try container.decodeIfPresent(String.self, forKey: .launchCommand) ?? ""
        multiDiscMode = try container.decodeIfPresent(MultiDiscMode.self, forKey: .multiDiscMode) ?? .firstDisc
        screenScraperSystemID = try container.decodeIfPresent(Int.self, forKey: .screenScraperSystemID)
        wikipediaTitle = try container.decodeIfPresent(String.self, forKey: .wikipediaTitle)
        folders = try container.decodeIfPresent([LibraryFolder].self, forKey: .folders) ?? []
        linkedPaths = try container.decodeIfPresent([String].self, forKey: .linkedPaths) ?? []
        excludedPaths = try container.decodeIfPresent([String].self, forKey: .excludedPaths) ?? []
        commandGames = try container.decodeIfPresent([CommandGameEntry].self, forKey: .commandGames) ?? []
        customLogoPath = try container.decodeIfPresent(String.self, forKey: .customLogoPath)
        customBackgroundPath = try container.decodeIfPresent(String.self, forKey: .customBackgroundPath)
        sortOrder = try container.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        presetID = try container.decodeIfPresent(String.self, forKey: .presetID)
        playsInPanel = try container.decodeIfPresent(Bool.self, forKey: .playsInPanel) ?? true
        bezelColorHex = try container.decodeIfPresent(String.self, forKey: .bezelColorHex)
        bezelImage = try container.decodeIfPresent(String.self, forKey: .bezelImage)
        // Platforms saved before IGDB support pick up their preset's IGDB platforms.
        igdbPlatformIDs = try container.decodeIfPresent([Int].self, forKey: .igdbPlatformIDs)
            ?? PlatformPreset.igdbPlatformIDs(forPreset: presetID)
    }

    /// Width over height of the game picture, used to shape the big screen panel.
    var panelAspectRatio: CGFloat {
        switch screenScraperSystemID {
        case 15: 256.0 / 384.0 // Nintendo DS: two screens stacked
        case 61, 18, 19, 16, 45: 16.0 / 9.0 // PSP, Wii U, Switch, Wii, Xbox 360
        case 9, 10, 11, 21: 10.0 / 9.0 // Game Boy, Game Boy Color, Game Gear-like handhelds
        case 12: 3.0 / 2.0 // Game Boy Advance
        default: 4.0 / 3.0
        }
    }

    func commandGame(forItemPath path: String) -> CommandGameEntry? {
        commandGames.first { $0.itemPath(platformID: id) == path }
    }

    /// The platform as seen by the metadata scraper for one command game, with that game's system overrides applied.
    func scrapingContext(for entry: CommandGameEntry) -> Platform {
        var copy = self
        if let system = entry.screenScraperSystemID { copy.screenScraperSystemID = system }
        if let igdb = entry.igdbPlatformIDs { copy.igdbPlatformIDs = igdb }
        return copy
    }

    func contains(pathInFolder path: String) -> Bool {
        folders.contains { path.hasPrefix($0.path.hasSuffix("/") ? $0.path : $0.path + "/") }
    }

    var normalizedExtensions: Set<String> {
        Set(fileExtensions.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased() }.filter { !$0.isEmpty })
    }
}

/// Starting points for new platforms. Every field stays editable after creation.
struct PlatformPreset: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let shortName: String
    let kind: PlatformKind
    let symbolName: String
    let extensions: [String]
    let screenScraperSystemID: Int?
    let wikipediaTitle: String?
    let launchCommand: String
    let multiDiscMode: MultiDiscMode
    var commandGames: [CommandGameEntry] = []

    func makePlatform(sortOrder: Int) -> Platform {
        Platform(
            id: id == "custom" ? UUID().uuidString : "\(id)-\(UUID().uuidString.prefix(6).lowercased())",
            name: name,
            shortName: shortName,
            kind: kind,
            symbolName: symbolName,
            fileExtensions: extensions,
            launchCommand: launchCommand,
            multiDiscMode: multiDiscMode,
            screenScraperSystemID: screenScraperSystemID,
            igdbPlatformIDs: Self.igdbPlatformIDs(forPreset: id),
            wikipediaTitle: wikipediaTitle,
            // Fresh IDs so two platforms made from the same preset never share entries.
            commandGames: commandGames.map { entry in
                var copy = entry
                copy.id = UUID()
                return copy
            },
            sortOrder: sortOrder,
            presetID: id
        )
    }

    /// IGDB platform IDs for each preset.
    static func igdbPlatformIDs(forPreset presetID: String?) -> [Int] {
        let table: [String: [Int]] = [
            "mac": [14, 6],
            "psx": [7],
            "ps2": [8],
            "psp": [38],
            "ps3": [9],
            "switch": [130],
            "wiiu": [41],
            "wii": [5],
            "gc": [21],
            "n64": [4],
            "snes": [19],
            "nes": [18],
            "3ds": [37],
            "nds": [20],
            "gba": [24],
            "gbc": [22],
            "gb": [33],
            "megadrive": [29],
            "mastersystem": [64],
            "gamegear": [35],
            "segacd": [78],
            "saturn": [32],
            "dreamcast": [23],
            "xbox": [11],
            "pcengine": [86],
            "atari2600": [59],
            "arcade": [52]
        ]
        return presetID.flatMap { table[$0] } ?? []
    }

    private static func retroArch(_ core: String) -> String {
        #""/Applications/RetroArch.app/Contents/MacOS/RetroArch" -L "$HOME/Library/Application Support/RetroArch/cores/\#(core)_libretro.dylib" {file}"#
    }

    static let all: [PlatformPreset] = [
        PlatformPreset(
            id: "mac", name: "Mac Games", shortName: "Mac", kind: .macApps, symbolName: "macbook",
            extensions: ["app"], screenScraperSystemID: 138, wikipediaTitle: "macOS",
            launchCommand: "", multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "gen2recomped", name: "Gen2Recomped", shortName: "Pokémon", kind: .commands, symbolName: "sparkles",
            extensions: [], screenScraperSystemID: nil, wikipediaTitle: "Pokémon (video game series)",
            // POKEPORT_IMPORT_ROM=/dev/null triggers the no-click start path; the ROMs are already imported.
            launchCommand: #"POKEPORT_VERSION={value} POKEPORT_IMPORT_ROM=/dev/null "/Applications/Gen2Recomped.app/Contents/MacOS/love" "/Applications/Gen2Recomped.app/Contents/Resources/game.love""#,
            multiDiscMode: .firstDisc,
            commandGames: [
                CommandGameEntry(title: "Pokémon Red", value: "red", searchTitle: "Pokémon Red Version", screenScraperSystemID: 9, igdbPlatformIDs: [33]),
                CommandGameEntry(title: "Pokémon Blue", value: "blue", searchTitle: "Pokémon Blue Version", screenScraperSystemID: 9, igdbPlatformIDs: [33]),
                CommandGameEntry(title: "Pokémon Yellow", value: "yellow", searchTitle: "Pokémon Yellow", screenScraperSystemID: 9, igdbPlatformIDs: [33, 22]),
                CommandGameEntry(title: "Pokémon Gold", value: "gold", searchTitle: "Pokémon Gold Version", screenScraperSystemID: 10, igdbPlatformIDs: [22]),
                CommandGameEntry(title: "Pokémon Silver", value: "silver", searchTitle: "Pokémon Silver Version", screenScraperSystemID: 10, igdbPlatformIDs: [22]),
                CommandGameEntry(title: "Pokémon Crystal", value: "crystal", searchTitle: "Pokémon Crystal Version", screenScraperSystemID: 10, igdbPlatformIDs: [22]),
                CommandGameEntry(title: "Pokémon Prism", value: "prism", searchTitle: "Pokémon Prism", screenScraperSystemID: 10),
                CommandGameEntry(title: "Pokémon Polished Crystal", value: "polishedcrystal", searchTitle: "Pokémon Polished Crystal", screenScraperSystemID: 10),
                CommandGameEntry(title: "Pokémon Emerald", value: "emerald", searchTitle: "Pokémon Emerald Version", screenScraperSystemID: 12, igdbPlatformIDs: [24])
            ]
        ),
        PlatformPreset(
            id: "psx", name: "PlayStation", shortName: "PS1", kind: .emulated, symbolName: "opticaldisc",
            extensions: ["chd", "cue", "m3u", "pbp", "iso", "img", "ccd", "mds", "ecm"],
            screenScraperSystemID: 57, wikipediaTitle: "PlayStation (console)",
            launchCommand: #""/Applications/DuckStation.app/Contents/MacOS/DuckStation" -batch -- {file}"#,
            multiDiscMode: .m3uPlaylist
        ),
        PlatformPreset(
            id: "ps2", name: "PlayStation 2", shortName: "PS2", kind: .emulated, symbolName: "opticaldisc",
            extensions: ["iso", "chd", "cso", "gz", "cue"],
            screenScraperSystemID: 58, wikipediaTitle: "PlayStation 2",
            launchCommand: #""/Applications/PCSX2.app/Contents/MacOS/PCSX2" -batch -- {file}"#,
            multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "psp", name: "PSP", shortName: "PSP", kind: .emulated, symbolName: "rectangle.portrait.on.rectangle.portrait",
            extensions: ["iso", "cso", "chd", "pbp"],
            screenScraperSystemID: 61, wikipediaTitle: "PlayStation Portable",
            launchCommand: #""/Applications/PPSSPPSDL.app/Contents/MacOS/PPSSPPSDL" {file}"#,
            multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "ps3", name: "PlayStation 3", shortName: "PS3", kind: .emulated, symbolName: "opticaldisc",
            extensions: ["iso", "bin"],
            screenScraperSystemID: 59, wikipediaTitle: "PlayStation 3",
            launchCommand: #""/Applications/RPCS3.app/Contents/MacOS/rpcs3" --no-gui {file}"#,
            multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "switch", name: "Nintendo Switch", shortName: "Switch", kind: .emulated, symbolName: "formfitting.gamecontroller",
            extensions: ["nsp", "xci", "nca", "nro"],
            screenScraperSystemID: 225, wikipediaTitle: "Nintendo Switch",
            launchCommand: #""/Applications/Ryujinx.app/Contents/MacOS/Ryujinx" {file}"#,
            multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "wiiu", name: "Wii U", shortName: "Wii U", kind: .emulated, symbolName: "gamecontroller",
            extensions: ["wud", "wux", "wua", "rpx"],
            screenScraperSystemID: 18, wikipediaTitle: "Wii U",
            launchCommand: #""/Applications/Cemu.app/Contents/MacOS/Cemu" -g {file}"#,
            multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "wii", name: "Wii", shortName: "Wii", kind: .emulated, symbolName: "gamecontroller",
            extensions: ["iso", "wbfs", "rvz", "ciso", "wad"],
            screenScraperSystemID: 16, wikipediaTitle: "Wii",
            launchCommand: #""/Applications/Dolphin.app/Contents/MacOS/Dolphin" -b -e {file}"#,
            multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "gc", name: "GameCube", shortName: "GC", kind: .emulated, symbolName: "cube",
            extensions: ["iso", "rvz", "gcz", "ciso", "m3u"],
            screenScraperSystemID: 13, wikipediaTitle: "GameCube",
            launchCommand: #""/Applications/Dolphin.app/Contents/MacOS/Dolphin" -b -e {file}"#,
            multiDiscMode: .m3uPlaylist
        ),
        PlatformPreset(
            id: "n64", name: "Nintendo 64", shortName: "N64", kind: .emulated, symbolName: "gamecontroller",
            extensions: ["z64", "n64", "v64", "zip"],
            screenScraperSystemID: 14, wikipediaTitle: "Nintendo 64",
            launchCommand: retroArch("mupen64plus_next"), multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "snes", name: "Super Nintendo", shortName: "SNES", kind: .emulated, symbolName: "gamecontroller",
            extensions: ["sfc", "smc", "zip"],
            screenScraperSystemID: 4, wikipediaTitle: "Super Nintendo Entertainment System",
            launchCommand: retroArch("snes9x"), multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "nes", name: "NES", shortName: "NES", kind: .emulated, symbolName: "gamecontroller",
            extensions: ["nes", "fds", "unf", "zip"],
            screenScraperSystemID: 3, wikipediaTitle: "Nintendo Entertainment System",
            launchCommand: retroArch("mesen"), multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "3ds", name: "Nintendo 3DS", shortName: "3DS", kind: .emulated, symbolName: "rectangle.split.1x2",
            extensions: ["3ds", "cci", "cxi", "cia", "3dsx"],
            screenScraperSystemID: 17, wikipediaTitle: "Nintendo 3DS",
            launchCommand: #"open -a "Azahar" {file}"#, multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "nds", name: "Nintendo DS", shortName: "DS", kind: .emulated, symbolName: "rectangle.split.1x2",
            extensions: ["nds", "zip"],
            screenScraperSystemID: 15, wikipediaTitle: "Nintendo DS",
            launchCommand: #""/Applications/melonDS.app/Contents/MacOS/melonDS" {file}"#, multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "gba", name: "Game Boy Advance", shortName: "GBA", kind: .emulated, symbolName: "gamecontroller",
            extensions: ["gba", "zip"],
            screenScraperSystemID: 12, wikipediaTitle: "Game Boy Advance",
            launchCommand: #""/Applications/mGBA.app/Contents/MacOS/mGBA" {file}"#, multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "gbc", name: "Game Boy Color", shortName: "GBC", kind: .emulated, symbolName: "gamecontroller",
            extensions: ["gbc", "zip"],
            screenScraperSystemID: 10, wikipediaTitle: "Game Boy Color",
            launchCommand: #""/Applications/mGBA.app/Contents/MacOS/mGBA" {file}"#, multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "gb", name: "Game Boy", shortName: "GB", kind: .emulated, symbolName: "gamecontroller",
            extensions: ["gb", "zip"],
            screenScraperSystemID: 9, wikipediaTitle: "Game Boy",
            launchCommand: #""/Applications/mGBA.app/Contents/MacOS/mGBA" {file}"#, multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "megadrive", name: "Mega Drive / Genesis", shortName: "MD", kind: .emulated, symbolName: "gamecontroller",
            extensions: ["md", "gen", "smd", "bin", "zip"],
            screenScraperSystemID: 1, wikipediaTitle: "Sega Genesis",
            launchCommand: retroArch("genesis_plus_gx"), multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "mastersystem", name: "Master System", shortName: "SMS", kind: .emulated, symbolName: "gamecontroller",
            extensions: ["sms", "zip"],
            screenScraperSystemID: 2, wikipediaTitle: "Master System",
            launchCommand: retroArch("genesis_plus_gx"), multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "gamegear", name: "Game Gear", shortName: "GG", kind: .emulated, symbolName: "gamecontroller",
            extensions: ["gg", "zip"],
            screenScraperSystemID: 21, wikipediaTitle: "Game Gear",
            launchCommand: retroArch("genesis_plus_gx"), multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "segacd", name: "Mega-CD / Sega CD", shortName: "MCD", kind: .emulated, symbolName: "opticaldisc",
            extensions: ["chd", "cue", "m3u"],
            screenScraperSystemID: 20, wikipediaTitle: "Sega CD",
            launchCommand: retroArch("genesis_plus_gx"), multiDiscMode: .m3uPlaylist
        ),
        PlatformPreset(
            id: "saturn", name: "Saturn", shortName: "Saturn", kind: .emulated, symbolName: "opticaldisc",
            extensions: ["chd", "cue", "m3u", "ccd", "mds"],
            screenScraperSystemID: 22, wikipediaTitle: "Sega Saturn",
            launchCommand: retroArch("mednafen_saturn"), multiDiscMode: .m3uPlaylist
        ),
        PlatformPreset(
            id: "dreamcast", name: "Dreamcast", shortName: "DC", kind: .emulated, symbolName: "opticaldisc",
            extensions: ["chd", "cdi", "gdi", "m3u"],
            screenScraperSystemID: 23, wikipediaTitle: "Dreamcast",
            launchCommand: #""/Applications/Flycast.app/Contents/MacOS/Flycast" {file}"#, multiDiscMode: .m3uPlaylist
        ),
        PlatformPreset(
            id: "xbox", name: "Xbox", shortName: "Xbox", kind: .emulated, symbolName: "xbox.logo",
            extensions: ["iso", "xiso"],
            screenScraperSystemID: 32, wikipediaTitle: "Xbox (console)",
            launchCommand: #""/Applications/xemu.app/Contents/MacOS/xemu" -dvd_path {file}"#, multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "pcengine", name: "PC Engine / TurboGrafx-16", shortName: "PCE", kind: .emulated, symbolName: "gamecontroller",
            extensions: ["pce", "sgx", "zip"],
            screenScraperSystemID: 31, wikipediaTitle: "TurboGrafx-16",
            launchCommand: retroArch("mednafen_pce_fast"), multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "atari2600", name: "Atari 2600", shortName: "2600", kind: .emulated, symbolName: "gamecontroller",
            extensions: ["a26", "bin", "zip"],
            screenScraperSystemID: 26, wikipediaTitle: "Atari 2600",
            launchCommand: retroArch("stella"), multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "arcade", name: "Arcade (MAME)", shortName: "Arcade", kind: .emulated, symbolName: "arcade.stick",
            extensions: ["zip", "7z", "chd"],
            screenScraperSystemID: 75, wikipediaTitle: "MAME",
            launchCommand: "mame -rompath {dir} {name}", multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "custom", name: "Custom Platform", shortName: "Custom", kind: .emulated, symbolName: "gamecontroller",
            extensions: [], screenScraperSystemID: nil, wikipediaTitle: nil,
            launchCommand: #"open -a "YourEmulator" {file}"#, multiDiscMode: .firstDisc
        ),
        PlatformPreset(
            id: "custom-commands", name: "Custom Command Games", shortName: "Custom", kind: .commands, symbolName: "terminal",
            extensions: [], screenScraperSystemID: nil, wikipediaTitle: nil,
            launchCommand: #"MY_GAME={value} "/Applications/YourApp.app/Contents/MacOS/YourApp""#, multiDiscMode: .firstDisc
        )
    ]

    static func preset(id: String?) -> PlatformPreset? {
        guard let id else { return nil }
        return all.first { $0.id == id }
    }
}
