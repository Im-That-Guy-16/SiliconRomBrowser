import SwiftUI
import UniformTypeIdentifiers

struct PlatformEditorSheet: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var launcher: GameLauncher
    @EnvironmentObject private var router: SheetRouter
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Platform
    @State private var extensionsText: String
    @State private var testGameID: String?
    @State private var isLoadingSystems = false
    @State private var systemsError: String?
    @State private var systemQuery = ""

    init(platform: Platform) {
        _draft = State(initialValue: platform)
        _extensionsText = State(initialValue: platform.fileExtensions.joined(separator: ", "))
    }

    private var platformGames: [LibraryGame] {
        store.games.filter { $0.platformID == draft.id }.sorted { $0.title < $1.title }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: draft.symbolName)
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                Text(draft.name.isEmpty ? "Platform" : draft.name)
                    .font(.title2.bold())
                Spacer()
            }
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 10)

            Form {
                generalSection
                artworkSection
                if draft.kind == .commands {
                    launchSection
                    commandGamesSection
                } else {
                    librarySection
                    if draft.kind == .emulated {
                        launchSection
                    }
                }
                screenScraperSection
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") { save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.name.trimmed.isEmpty)
            }
            .padding(16)
        }
        .frame(width: 760, height: 820)
    }

    // MARK: - Sections

    private var generalSection: some View {
        Section("General") {
            TextField("Name", text: $draft.name)
            TextField("Short name", text: $draft.shortName)
            Picker("Type", selection: $draft.kind) {
                ForEach(PlatformKind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            TextField("Sidebar icon (SF Symbol)", text: $draft.symbolName)
        }
    }

    private var artworkSection: some View {
        Section {
            artworkRow(.logo, title: "Logo", current: store.platform(id: draft.id).flatMap { store.platformLogo(for: $0) }?.url, isCustom: store.platform(id: draft.id)?.customLogoPath != nil)
            artworkRow(.background, title: "Background", current: store.platform(id: draft.id).flatMap { store.platformBackgroundURL(for: $0) }, isCustom: store.platform(id: draft.id)?.customBackgroundPath != nil)
        } header: {
            Text("Artwork")
        } footer: {
            Text("Custom images replace scraped ones. Use them for custom platforms or when ScreenScraper has no logo. A PNG with a transparent background works best for logos.")
        }
    }

    private func artworkRow(_ kind: LibraryStore.PlatformArtworkKind, title: String, current: URL?, isCustom: Bool) -> some View {
        HStack(spacing: 12) {
            FittedArtwork(
                url: current,
                maxWidth: kind == .logo ? 120 : 160,
                maxHeight: kind == .logo ? 44 : 64,
                placeholderAspect: kind == .logo ? 2.5 : 16 / 9,
                maxPixel: 400,
                style: .plain
            ) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.gray.opacity(0.15))
                    .overlay(Image(systemName: "photo").foregroundStyle(.secondary))
            }
            .padding(6)
            // Dark backing so white and black logos are both visible.
            .background(Color.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(isCustom ? "Custom image" : (current == nil ? "None yet" : "From ScreenScraper"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Choose…") { chooseArtwork(kind) }
            if isCustom {
                Button("Remove") {
                    store.clearPlatformArtwork(kind, for: draft.id)
                    // Keep the draft in step so Save doesn't bring the old path back.
                    switch kind {
                    case .logo: draft.customLogoPath = nil
                    case .background: draft.customBackgroundPath = nil
                    }
                }
            }
        }
    }

    private func chooseArtwork(_ kind: LibraryStore.PlatformArtworkKind) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Save the rest of the edits first so the artwork change doesn't overwrite them, or get overwritten.
        store.updatePlatform(draft)
        do {
            try store.setPlatformArtwork(kind, from: url, for: draft.id)
            if let updated = store.platform(id: draft.id) {
                draft.customLogoPath = updated.customLogoPath
                draft.customBackgroundPath = updated.customBackgroundPath
            }
        } catch {
            store.alert = LaunchFailure(title: "Couldn't use that image", message: error.localizedDescription)
        }
    }

    private var librarySection: some View {
        Section {
            ForEach($draft.folders) { $folder in
                HStack(spacing: 10) {
                    let exists = FileManager.default.fileExists(atPath: folder.path)
                    Image(systemName: exists ? "folder.fill" : "externaldrive.badge.exclamationmark")
                        .foregroundStyle(exists ? Color.accentColor : .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(folder.path)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if !exists {
                            Text("Not reachable right now. Games found here before stay listed as offline.")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                    Spacer()
                    if draft.kind == .macApps {
                        Toggle("Games only", isOn: $folder.onlyGameApps)
                            .toggleStyle(.checkbox)
                            .help("Only include apps that look like games (Games category, Unity, Steam, FMOD…). Turn off to include every app in the folder.")
                    }
                    Button {
                        store.reveal(path: folder.path)
                    } label: {
                        Image(systemName: "arrow.up.forward.app")
                    }
                    .buttonStyle(.borderless)
                    .disabled(!exists)
                    Button(role: .destructive) {
                        draft.folders.removeAll { $0.id == folder.id }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                }
            }

            ForEach(draft.linkedPaths, id: \.self) { path in
                HStack(spacing: 10) {
                    if path.hasSuffix(".app") {
                        Image(nsImage: ArtworkCache.shared.appIcon(for: URL(fileURLWithPath: path)))
                            .resizable()
                            .frame(width: 18, height: 18)
                    } else {
                        Image(systemName: "link")
                            .foregroundStyle(.secondary)
                    }
                    Text(path)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button(role: .destructive) {
                        draft.linkedPaths.removeAll { $0 == path }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                }
            }

            if !draft.excludedPaths.isEmpty {
                HStack {
                    Label("\(draft.excludedPaths.count) hidden item\(draft.excludedPaths.count == 1 ? "" : "s")", systemImage: "eye.slash")
                        .foregroundStyle(.secondary)
                        .help(draft.excludedPaths.joined(separator: "\n"))
                    Spacer()
                    Button("Unhide All") { draft.excludedPaths = [] }
                }
            }

            HStack {
                Button("Add Folder…") { addFolder() }
                Button(draft.kind == .macApps ? "Link Apps…" : "Link Files…") { linkFiles() }
                if draft.kind == .macApps {
                    Button("Find Mac Games…") {
                        store.updatePlatform(draft)
                        router.sheet = .findMacGames(draft)
                    }
                }
            }

            if draft.kind == .emulated {
                TextField("File types", text: $extensionsText, prompt: Text("chd, cue, iso"))
                    .onChange(of: extensionsText) { _, newValue in
                        draft.fileExtensions = newValue
                            .split(whereSeparator: { $0 == "," || $0 == " " })
                            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased() }
                            .filter { !$0.isEmpty }
                    }
            }
        } header: {
            Text("Library")
        } footer: {
            Text(draft.kind == .macApps
                 ? "Folders are scanned for .app bundles. Linked apps are always included."
                 : "Folders are scanned recursively. Discs with the same title (\"Game (Disc 1)\", \"Game (Disc 2)\") become one game, and .bin files next to a .cue are skipped.")
        }
    }

    /// The bezel PNG for the big screen panel: automatic by name, a specific file, or the drawn neon frame.
    private var bezelImageRow: some View {
        let files = BezelLibrary.availableFiles()
        let automatic = BezelLibrary.automaticMatch(for: draft, info: store.platformInfo[draft.id], files: files)
        let current = BezelLibrary.file(for: draft, info: store.platformInfo[draft.id], files: files)
        let artwork = current.flatMap(BezelLibrary.load)

        return VStack(alignment: .leading, spacing: 10) {
            Picker("Bezel", selection: $draft.bezelImage) {
                Text(automatic.map { "Automatic (\($0.lastPathComponent))" } ?? "Automatic (no matching file)").tag(String?.none)
                Text("Neon frame").tag(Optional(BezelLibrary.neonOnly))
                if !files.isEmpty {
                    Divider()
                    ForEach(files, id: \.lastPathComponent) { file in
                        Text(file.lastPathComponent).tag(Optional(file.lastPathComponent))
                    }
                }
                // Keep a chosen file that has since been removed selectable, so the picker isn't blank.
                if let chosen = draft.bezelImage, chosen != BezelLibrary.neonOnly, !files.contains(where: { $0.lastPathComponent == chosen }) {
                    Text("\(chosen) (missing)").tag(Optional(chosen))
                }
            }

            if let current {
                if let artwork {
                    HStack(alignment: .top, spacing: 12) {
                        BezelPreview(artwork: artwork)
                            .frame(width: 192, height: 108)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Game window \(Int(artwork.opening.width)) × \(Int(artwork.opening.height)) px (\(BezelLibrary.aspectDescription(width: artwork.opening.width, height: artwork.opening.height)))")
                            Text("Image \(Int(artwork.pixelSize.width)) × \(Int(artwork.pixelSize.height)) px")
                            let expected = draft.panelAspectRatio
                            if abs(artwork.openingAspectRatio - expected) / expected > 0.04 {
                                Label("\(draft.name) games are \(BezelLibrary.aspectDescription(width: expected, height: 1)); the picture will have black bars.", systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                } else {
                    Label("\(current.lastPathComponent) has no transparent game window in the middle, so the neon frame is used.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            HStack {
                Button("Open Bezels Folder") {
                    BezelLibrary.ensureFolder()
                    NSWorkspace.shared.open(BezelLibrary.folder)
                }
                .controlSize(.small)
                Text("Name a PNG \"\(draft.name).png\" to match automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(!draft.playsInPanel)
    }

    /// The glow colour of the big screen panel's bezel and INSERT COIN text for this platform.
    private var bezelColorRow: some View {
        let colors = BezelColors(hex: draft.bezelColorHex)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Bezel colour")
                Spacer()
                // A little neon sample of the current colour.
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(colors.core.opacity(0.85), lineWidth: 1)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(colors.core, lineWidth: 1.5)
                        .padding(4)
                }
                .shadow(color: colors.glow, radius: 4)
                .shadow(color: colors.glow.opacity(0.7), radius: 10)
                .frame(width: 58, height: 34)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                ColorPicker("", selection: Binding(
                    get: { colors.glow },
                    set: { draft.bezelColorHex = NSColor($0).hexString }
                ), supportsOpacity: false)
                .labelsHidden()
            }
            HStack(spacing: 8) {
                ForEach(BezelColors.presets, id: \.hex) { preset in
                    let isSelected = (draft.bezelColorHex ?? BezelColors.defaultHex).caseInsensitiveCompare(preset.hex) == .orderedSame
                    Button {
                        draft.bezelColorHex = preset.hex == BezelColors.defaultHex ? nil : preset.hex
                    } label: {
                        Circle()
                            .fill(Color(nsColor: NSColor(hex: preset.hex) ?? .systemBlue))
                            .frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(Color.primary, lineWidth: isSelected ? 2 : 0).padding(-3))
                    }
                    .buttonStyle(.plain)
                    .help(preset.name)
                }
                Spacer()
                if draft.bezelColorHex != nil {
                    Button("Default") { draft.bezelColorHex = nil }
                        .controlSize(.small)
                }
            }
        }
        .disabled(!draft.playsInPanel)
    }

    /// Full screen for this platform's games, written into the command as the emulator's own switch.
    @ViewBuilder
    private var fullScreenRow: some View {
        if let flags = EmulatorFullScreen.flags(for: draft.launchCommand) {
            let state = EmulatorFullScreen.state(in: draft.launchCommand)
            Toggle(isOn: Binding(
                get: { state == true },
                set: { draft.launchCommand = EmulatorFullScreen.setting($0, in: draft.launchCommand) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Open games full screen")
                    Text(state == nil
                         ? "Not set in the command, so \(flags.name)'s own setting applies."
                         : state == true
                            ? "Adds \(flags.on) for \(flags.name)."
                            : flags.off.map { "Adds \($0) for \(flags.name)." } ?? "\(flags.name) opens in a window.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } else if !draft.launchCommand.trimmed.isEmpty {
            LabeledContent("Open games full screen") {
                Text("Add the emulator's full screen option to the command")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var launchSection: some View {
        Section {
            TextEditor(text: $draft.launchCommand)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 60)
                .scrollContentBackground(.hidden)

            if let problem = LaunchCommandBuilder.executableProblem(in: draft.launchCommand) {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            } else if draft.kind == .emulated, !LaunchCommandBuilder.usesFilePlaceholder(draft.launchCommand) {
                Label("The command doesn't include {file}, so the emulator won't be told which game to open.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            } else if draft.kind == .commands, !draft.launchCommand.contains("{value}") {
                Label("The command doesn't include {value}, so every game will launch the same thing unless it has its own command.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }

            if draft.kind != .macApps {
                Toggle(isOn: $draft.playsInPanel) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Play inside the big screen panel")
                        Text("In big screen, games run windowed inside the glowing panel. Turn off to use the full screen setting below.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                bezelImageRow
                bezelColorRow
                fullScreenRow
            }

            HStack(spacing: 6) {
                ForEach(LaunchCommandBuilder.placeholders.filter { draft.kind == .commands ? ["{title}", "{value}"].contains($0.token) : $0.token != "{value}" }, id: \.token) { placeholder in
                    Button(placeholder.token) {
                        draft.launchCommand += (draft.launchCommand.hasSuffix(" ") || draft.launchCommand.isEmpty ? "" : " ") + placeholder.token
                    }
                    .controlSize(.small)
                    .help(placeholder.description)
                }
            }

            HStack {
                Button("Choose Emulator App…") { chooseEmulator() }
                Spacer()
                Picker("Test with", selection: $testGameID) {
                    Text("Choose a game").tag(String?.none)
                    ForEach(platformGames) { game in
                        Text(game.displayTitle).tag(Optional(game.id))
                    }
                }
                .frame(maxWidth: 280)
                Button("Test Launch") { testLaunch() }
                    .disabled(testGameID == nil)
            }

            if draft.kind == .emulated {
                Picker("Multi-disc games", selection: $draft.multiDiscMode) {
                    ForEach(MultiDiscMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
            }
        } header: {
            Text("Launch Command")
        } footer: {
            Text("Runs in a login shell (/bin/zsh -l -c), so Homebrew tools like `mame` work. Placeholders are quoted for you. A game's own command (below, or in its Details) overrides this one. Output goes to ~/Library/Application Support/GameBrowser/Logs/launch.log.")
        }
    }

    private var commandGamesSection: some View {
        Section {
            ForEach($draft.commandGames) { $entry in
                CommandGameEditorRow(entry: $entry, systems: store.systems) {
                    draft.commandGames.removeAll { $0.id == entry.id }
                }
            }
            .onMove { source, destination in
                draft.commandGames.move(fromOffsets: source, toOffset: destination)
            }

            Button {
                draft.commandGames.append(CommandGameEntry(title: "New Game", value: ""))
            } label: {
                Label("Add Game", systemImage: "plus")
            }
        } header: {
            Text("Games")
        } footer: {
            Text("Each game fills {value} in the command above. Give a game its own command to override the platform's. Search title and systems help ScreenScraper and IGDB find the right artwork.")
        }
    }

    private var screenScraperSection: some View {
        Section {
            if store.systems.isEmpty {
                HStack {
                    Text("ScreenScraper system")
                    Spacer()
                    Text(draft.screenScraperSystemID.map { "#\($0)" } ?? "None")
                        .foregroundStyle(.secondary)
                    Button(isLoadingSystems ? "Loading…" : "Load Systems") { loadSystems() }
                        .disabled(isLoadingSystems || !store.hasScreenScraperAccount)
                }
            } else {
                Picker("ScreenScraper system", selection: $draft.screenScraperSystemID) {
                    Text("None").tag(Int?.none)
                    ForEach(store.systems) { system in
                        Text("\(system.name)\(system.company.map { " — \($0)" } ?? "")").tag(Optional(system.id))
                    }
                }
            }
            if let systemsError {
                Text(systemsError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            TextField(
                "IGDB platform IDs",
                text: Binding(
                    get: { draft.igdbPlatformIDs.map(String.init).joined(separator: ", ") },
                    set: { draft.igdbPlatformIDs = $0.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) } }
                ),
                prompt: Text("7")
            )
            .help("IGDB's numeric platform IDs, best first. For example PlayStation is 7, Mac is 14, PC is 6. Leave empty to search every platform.")
            TextField("Wikipedia article", text: Binding(get: { draft.wikipediaTitle ?? "" }, set: { draft.wikipediaTitle = $0.nilIfEmpty }), prompt: Text("PlayStation (console)"))
            HStack {
                Button(store.fetchingPlatformInfo.contains(draft.id) ? "Fetching…" : "Fetch Platform Info") {
                    store.updatePlatform(draft)
                    store.fetchPlatformInfo(draft)
                }
                .disabled(store.fetchingPlatformInfo.contains(draft.id))
                Button("Scrape Missing Artwork") {
                    store.updatePlatform(draft)
                    store.scrape(platformID: draft.id)
                }
                .disabled(!store.hasMetadataProvider || store.isScraping)
            }
        } header: {
            Text("Metadata")
        } footer: {
            if !store.hasMetadataProvider {
                Text("Add a ScreenScraper or IGDB account in Settings to scrape artwork. Platform info artwork needs ScreenScraper.")
            } else if draft.kind == .macApps {
                Text("Mac games are matched by name on IGDB first, then ScreenScraper fills in anything missing, like logos.")
            } else {
                Text("ScreenScraper matches by file hash (small files), file name, then title. IGDB is asked when ScreenScraper has no match or is missing artwork.")
            }
        }
    }

    // MARK: - Actions

    private func save() {
        draft.name = draft.name.trimmed
        draft.shortName = draft.shortName.trimmed.isEmpty ? draft.name : draft.shortName.trimmed
        store.updatePlatform(draft)
        dismiss()
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add Folder"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !draft.folders.contains(where: { $0.path == url.path }) {
            draft.folders.append(LibraryFolder(path: url.path, onlyGameApps: draft.kind == .macApps))
        }
    }

    private func linkFiles() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.treatsFilePackagesAsDirectories = false
        panel.prompt = "Link"
        if draft.kind == .macApps {
            panel.allowedContentTypes = [.application]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
        }
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !draft.linkedPaths.contains(url.path) {
            draft.linkedPaths.append(url.path)
        }
    }

    private func chooseEmulator() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Use Emulator"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let plist = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
        let executable = plist?["CFBundleExecutable"] as? String ?? url.deletingPathExtension().lastPathComponent
        let binary = url.appendingPathComponent("Contents/MacOS/\(executable)").path

        // Keep any arguments after the old executable so presets like DuckStation's `-batch --` survive.
        var arguments = " {file}"
        let current = draft.launchCommand.trimmed
        if current.hasPrefix("\""), let end = current.dropFirst().firstIndex(of: "\"") {
            let rest = String(current[current.index(after: end)...]).trimmed
            if !rest.isEmpty { arguments = " " + rest }
        }
        draft.launchCommand = "\"\(binary)\"\(arguments)"
    }

    private func testLaunch() {
        guard let game = store.game(id: testGameID), let item = game.primaryItem else { return }
        if item.kind == .command {
            guard let entry = draft.commandGame(forItemPath: item.path) else { return }
            let command = entry.launchCommand?.trimmed.nilIfEmpty ?? draft.launchCommand
            launcher.test(command: command, file: nil, title: game.displayTitle, value: entry.value)
        } else {
            launcher.test(command: draft.launchCommand, file: item.url, title: game.displayTitle)
        }
    }

    private func loadSystems() {
        isLoadingSystems = true
        systemsError = nil
        Task {
            defer { isLoadingSystems = false }
            do {
                try await store.refreshSystems()
            } catch {
                systemsError = error.localizedDescription
            }
        }
    }
}

/// One editable game on a command platform.
private struct CommandGameEditorRow: View {
    @Binding var entry: CommandGameEntry
    let systems: [ScreenScraperSystem]
    let remove: () -> Void
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Title", text: $entry.title)
                TextField("Value ({value})", text: $entry.value, prompt: Text("gold"))
                    .font(.system(.body, design: .monospaced))
                TextField(
                    "Own launch command",
                    text: Binding(get: { entry.launchCommand ?? "" }, set: { entry.launchCommand = $0.nilIfEmpty }),
                    prompt: Text("Leave empty to use the platform command")
                )
                .font(.system(.body, design: .monospaced))
                TextField(
                    "Search title",
                    text: Binding(get: { entry.searchTitle ?? "" }, set: { entry.searchTitle = $0.nilIfEmpty }),
                    prompt: Text(entry.title)
                )
                if systems.isEmpty {
                    TextField(
                        "ScreenScraper system ID",
                        text: Binding(
                            get: { entry.screenScraperSystemID.map(String.init) ?? "" },
                            set: { entry.screenScraperSystemID = Int($0.trimmed) }
                        ),
                        prompt: Text("10")
                    )
                } else {
                    Picker("ScreenScraper system", selection: $entry.screenScraperSystemID) {
                        Text("Platform default").tag(Int?.none)
                        ForEach(systems) { system in
                            Text(system.name).tag(Optional(system.id))
                        }
                    }
                }
                TextField(
                    "IGDB platform IDs",
                    text: Binding(
                        get: { entry.igdbPlatformIDs?.map(String.init).joined(separator: ", ") ?? "" },
                        set: { value in
                            let ids = value.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
                            entry.igdbPlatformIDs = ids.isEmpty ? nil : ids
                        }
                    ),
                    prompt: Text("Platform default")
                )
                Button("Remove Game", role: .destructive, action: remove)
            }
            .padding(.vertical, 4)
        } label: {
            HStack {
                Text(entry.title.isEmpty ? "Untitled" : entry.title)
                Spacer()
                Text(entry.value)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                if entry.launchCommand != nil {
                    Image(systemName: "terminal")
                        .foregroundStyle(.secondary)
                        .help("Has its own launch command")
                }
            }
        }
    }
}

/// A small picture of a bezel on black with its detected game window outlined.
private struct BezelPreview: View {
    let artwork: BezelArtwork

    var body: some View {
        GeometryReader { proxy in
            let placement = BezelLibrary.placement(of: artwork, on: proxy.size)
            ZStack(alignment: .topLeading) {
                Color.black
                Image(decorative: artwork.image, scale: 1)
                    .resizable()
                    .interpolation(.medium)
                    .frame(width: placement.image.width, height: placement.image.height)
                    .offset(x: placement.image.minX, y: placement.image.minY)
                Rectangle()
                    .strokeBorder(Color.green, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    .frame(width: placement.opening.width, height: placement.opening.height)
                    .offset(x: placement.opening.minX, y: placement.opening.minY)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(0.15)))
    }
}
