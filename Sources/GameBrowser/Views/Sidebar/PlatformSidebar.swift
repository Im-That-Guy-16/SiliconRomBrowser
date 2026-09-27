import SwiftUI

struct PlatformSidebar: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var router: SheetRouter
    @State private var platformPendingDelete: Platform?

    private var selection: Binding<LibraryFilter?> {
        Binding(
            get: { store.filter },
            set: { newValue in
                if let newValue {
                    store.filter = newValue
                }
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            List(selection: selection) {
                Section("Library") {
                    row("All Games", symbol: "square.grid.2x2", count: store.games.count)
                        .tag(LibraryFilter.allGames)
                    row("Favorites", symbol: "star", count: store.favoriteCount)
                        .tag(LibraryFilter.favorites)
                    row("Recently Played", symbol: "clock", count: nil)
                        .tag(LibraryFilter.recentlyPlayed)
                }

                Section("Platforms") {
                    ForEach(store.sortedPlatforms) { platform in
                        platformRow(platform)
                            .tag(LibraryFilter.platform(platform.id))
                            .contextMenu { platformMenu(platform) }
                    }
                    .onMove { source, destination in
                        store.movePlatforms(from: source, to: destination)
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()
            footer
        }
        .confirmationDialog(
            "Remove \(platformPendingDelete?.name ?? "platform")?",
            isPresented: Binding(get: { platformPendingDelete != nil }, set: { if !$0 { platformPendingDelete = nil } }),
            presenting: platformPendingDelete
        ) { platform in
            Button("Remove Platform", role: .destructive) {
                store.deletePlatform(platform)
            }
        } message: { _ in
            Text("Your game files are not touched. Scraped artwork stays cached in case you add the platform again.")
        }
    }

    private func row(_ title: String, symbol: String, count: Int?) -> some View {
        HStack {
            Label(title, systemImage: symbol)
            Spacer()
            if let count {
                Text("\(count)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func platformRow(_ platform: Platform) -> some View {
        let missing = store.missingFolders[platform.id] ?? []
        return HStack(spacing: 8) {
            PlatformIcon(platform: platform, info: store.platformInfo[platform.id])
                .frame(width: 22, height: 18)
            Text(platform.name)
                .lineLimit(1)
            Spacer(minLength: 4)
            if !missing.isEmpty {
                Image(systemName: "externaldrive.badge.exclamationmark")
                    .foregroundStyle(.orange)
                    .help("Offline: \(missing.joined(separator: ", "))")
            }
            Text("\(store.gameCount(platformID: platform.id))")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func platformMenu(_ platform: Platform) -> some View {
        Button("Add Game…") { router.sheet = .addGame(platform) }
        Button("Edit Platform…") { router.sheet = .editPlatform(platform) }
        Button("Platform Info") { router.sheet = .platformInfo(platform) }
        if platform.kind == .macApps {
            Button("Find Mac Games…") { router.sheet = .findMacGames(platform) }
        }
        Divider()
        Button("Rescan") { store.rescan(platformIDs: [platform.id]) }
        Button("Fetch Missing Artwork") { store.scrape(platformID: platform.id) }
        Button("Re-scrape Everything") { store.scrape(platformID: platform.id, force: true) }
        Divider()
        Button("Remove Platform…", role: .destructive) { platformPendingDelete = platform }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let progress = store.scrapeProgress {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Scraping \(progress.completed)/\(progress.total)")
                            .font(.caption.bold())
                        Spacer()
                        Button {
                            store.cancelScrape()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.borderless)
                        .help("Stop scraping")
                    }
                    ProgressView(value: progress.fraction)
                        .controlSize(.small)
                    Text(progress.currentTitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else if store.isScanning || !store.statusMessage.isEmpty {
                HStack(spacing: 6) {
                    if store.isScanning {
                        ProgressView()
                            .controlSize(.mini)
                    }
                    Text(store.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            HStack {
                Button {
                    router.sheet = .addPlatform
                } label: {
                    Label("Add Platform", systemImage: "plus")
                }
                .buttonStyle(.borderless)

                Spacer()

                SettingsLink {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.borderless)
                .help("Settings")
            }
        }
        .padding(12)
    }
}

struct PlatformIcon: View {
    let platform: Platform
    let info: PlatformInfo?

    var body: some View {
        if let custom = platform.customLogoURL {
            ArtworkImage(url: custom, contentMode: .fit, maxPixel: 96) {
                symbol
            }
        } else if let logo = info?.logoURL {
            ArtworkImage(url: logo, contentMode: .fit, maxPixel: 96) {
                symbol
            }
        } else {
            symbol
        }
    }

    private var symbol: some View {
        Image(systemName: NSImage(systemSymbolName: platform.symbolName, accessibilityDescription: nil) == nil ? "gamecontroller" : platform.symbolName)
            .foregroundStyle(Color.accentColor)
    }
}

struct AddPlatformSheet: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var router: SheetRouter
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private func presetCaption(_ preset: PlatformPreset) -> String {
        switch preset.kind {
        case .macApps: ".app bundles"
        case .commands: preset.commandGames.isEmpty ? "Games you list, launched by command" : "\(preset.commandGames.count) games, launched by command"
        case .emulated: preset.extensions.prefix(4).map { ".\($0)" }.joined(separator: " ")
        }
    }

    private var presets: [PlatformPreset] {
        let trimmed = query.trimmed
        guard !trimmed.isEmpty else { return PlatformPreset.all }
        return PlatformPreset.all.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed) || $0.shortName.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Add Platform")
                        .font(.title2.bold())
                    Text("Pick a starting point. Folders, file types, the launch command and the ScreenScraper system can all be changed next.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { dismiss() }
            }

            TextField("Filter platforms", text: $query)
                .textFieldStyle(.roundedBorder)

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 10)], spacing: 10) {
                    ForEach(presets) { preset in
                        Button {
                            let platform = store.addPlatform(from: preset)
                            router.sheet = .editPlatform(platform)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: NSImage(systemSymbolName: preset.symbolName, accessibilityDescription: nil) == nil ? "gamecontroller" : preset.symbolName)
                                    .font(.title3)
                                    .frame(width: 28)
                                    .foregroundStyle(Color.accentColor)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preset.name)
                                        .font(.callout.bold())
                                        .lineLimit(1)
                                    Text(presetCaption(preset))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.gray.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 680, height: 540)
    }
}
