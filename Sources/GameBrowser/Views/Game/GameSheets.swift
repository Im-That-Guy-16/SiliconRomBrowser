import SwiftUI
import UniformTypeIdentifiers

struct GameDetailSheet: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var launcher: GameLauncher
    @EnvironmentObject private var router: SheetRouter
    @Environment(\.dismiss) private var dismiss
    let gameID: String
    @State private var customTitle = ""
    @State private var launchOverride = ""
    @State private var hasLoaded = false

    var body: some View {
        if let game = store.game(id: gameID) {
            content(game)
                .onAppear {
                    guard !hasLoaded else { return }
                    hasLoaded = true
                    customTitle = game.userData.customTitle ?? ""
                    launchOverride = game.userData.launchCommandOverride ?? ""
                }
        } else {
            ContentUnavailableView("Game not found", systemImage: "questionmark")
                .frame(width: 400, height: 300)
        }
    }

    private func content(_ game: LibraryGame) -> some View {
        let platform = store.platform(id: game.platformID)
        let metadata = game.metadata

        return VStack(spacing: 0) {
            HStack {
                Text(game.displayTitle)
                    .font(.title2.bold())
                    .lineLimit(1)
                Spacer()
                if launcher.isRunning(game.id) {
                    Button("Stop") { launcher.stop(game.id) }
                        .tint(.red)
                } else {
                    Button {
                        store.play(game)
                    } label: {
                        Label("Play", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .disabled(!game.isAvailable)
                }
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ZStack(alignment: .bottomLeading) {
                        ArtworkImage(url: game.heroImageURL, contentMode: .fill, maxPixel: 1800) {
                            Rectangle().fill(Color.gray.opacity(0.2))
                        }
                        .frame(height: 240)
                        .clipped()
                        LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                        HStack(alignment: .bottom, spacing: 18) {
                            GameCover(game: game, maxWidth: 190, maxHeight: 168, reservesBox: false, style: ArtworkStyle(cornerRadius: 6, shadowRadius: 10))
                            if let logo = game.logoImageURL {
                                ArtworkImage(url: logo, contentMode: .fit, maxPixel: 800) { EmptyView() }
                                    .frame(maxWidth: 360, maxHeight: 90, alignment: .leading)
                            }
                        }
                        .padding(18)
                    }
                    .frame(height: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    if let summary = metadata?.summary {
                        Text(summary)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }

                    HStack(alignment: .top, spacing: 14) {
                        DetailSection(title: "Details") {
                            DetailRow(label: "Platform", value: platform?.name)
                            DetailRow(label: "Released", value: metadata?.releaseDate)
                            DetailRow(label: "Players", value: metadata?.players)
                            DetailRow(label: "Rating", value: metadata?.formattedScore)
                            DetailRow(label: "Age rating", value: metadata?.ageRating)
                            DetailRow(label: "Genres", value: metadata?.genres.joined(separator: ", "))
                            DetailRow(label: "Developer", value: metadata?.developers.joined(separator: ", "))
                            DetailRow(label: "Publisher", value: metadata?.publishers.joined(separator: ", "))
                        }
                        DetailSection(title: "Scraper") {
                            DetailRow(label: "Status", value: statusText(game))
                            DetailRow(label: "Matched as", value: metadata?.matchedTitle)
                            DetailRow(label: "Matched by", value: metadata?.matchedBy)
                            DetailRow(label: "Sources", value: metadata.map { data in
                                (data.sourceIDs ?? [data.provider: data.providerID])
                                    .sorted { $0.key < $1.key }
                                    .map { "\($0.key) #\($0.value)" }
                                    .joined(separator: ", ")
                            })
                            HStack {
                                Button("Fix Match…") { router.sheet = .manualMatch(game.id) }
                                Button("Scrape Again") { store.scrape(games: [game]) }
                                Button("Clear", role: .destructive) { store.clearMetadata(for: game) }
                                    .disabled(game.lookupState == nil)
                            }
                            .controlSize(.small)
                            .padding(.top, 4)
                        }
                        DetailSection(title: "Play History") {
                            DetailRow(label: "Last played", value: game.userData.lastPlayed?.formatted(date: .abbreviated, time: .shortened) ?? "Never")
                            DetailRow(label: "Sessions", value: "\(game.userData.playCount)")
                            DetailRow(label: "Time played", value: game.userData.playTimeSeconds >= 60 ? FeaturedGamePanel.formatDuration(game.userData.playTimeSeconds) : "—")
                        }
                    }

                    DetailSection(title: "Customise") {
                        LabeledContent("Display title") {
                            HStack {
                                TextField(game.title, text: $customTitle)
                                    .textFieldStyle(.roundedBorder)
                                Button("Save") { store.setCustomTitle(customTitle, for: game) }
                            }
                        }
                        LabeledContent("Launch command") {
                            VStack(alignment: .leading, spacing: 4) {
                                let inherited = inheritedCommand(game, platform: platform)
                                TextEditor(text: $launchOverride)
                                    .font(.system(.body, design: .monospaced))
                                    .frame(minHeight: 44, maxHeight: 80)
                                    .overlay(alignment: .topLeading) {
                                        if launchOverride.isEmpty {
                                            Text(inherited ?? "Opens the app")
                                                .font(.system(.body, design: .monospaced))
                                                .foregroundStyle(.tertiary)
                                                .padding(.horizontal, 5)
                                                .allowsHitTesting(false)
                                        }
                                    }
                                HStack {
                                    Button("Save") { store.setLaunchOverride(launchOverride, for: game) }
                                    Button("Use Default") {
                                        launchOverride = ""
                                        store.setLaunchOverride(nil, for: game)
                                    }
                                    .disabled(game.userData.launchCommandOverride == nil)
                                    if let problem = launchOverride.trimmed.isEmpty ? nil : LaunchCommandBuilder.executableProblem(in: launchOverride) {
                                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.orange)
                                    }
                                }
                                Text(game.userData.launchCommandOverride == nil
                                     ? "Using the \(game.primaryItem?.kind == .command ? "game's entry or platform" : "platform") command shown above. Type a command here to override it for this game only."
                                     : "This game's own command overrides the platform's. Placeholders: {file} {dir} {name} {filename} {title} {value}.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Button("Custom Artwork…") { router.sheet = .artwork(game.id) }
                    }

                    DetailSection(title: "Files") {
                        ForEach(game.items) { item in
                            HStack(spacing: 8) {
                                Image(systemName: item.kind == .app ? "app" : (item.kind == .command ? "terminal" : "doc"))
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.displayName)
                                        .font(.callout.bold())
                                    if item.kind != .command {
                                        Text(item.url.deletingLastPathComponent().path)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                }
                                Spacer()
                                if item.kind != .command {
                                    if !item.tags.isEmpty {
                                        Text(item.tags.joined(separator: ", "))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Button {
                                        store.reveal(item)
                                    } label: {
                                        Image(systemName: "magnifyingglass")
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Show in Finder")
                                }
                            }
                        }
                    }
                }
                .padding(20)
            }
        }
        .frame(width: 960, height: 760)
    }

    /// What the game would run without its own override.
    private func inheritedCommand(_ game: LibraryGame, platform: Platform?) -> String? {
        guard let platform else { return nil }
        var withoutOverride = game
        withoutOverride.userData.launchCommandOverride = nil
        return GameLauncher.effectiveCommand(game: withoutOverride, item: game.primaryItem, platform: platform)
    }

    private func statusText(_ game: LibraryGame) -> String {
        switch game.lookupState {
        case .success: "Matched"
        case .noMatch: "No match found"
        case .failed: "Failed"
        case nil: "Not scraped"
        }
    }
}

struct DetailSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color.gray.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct DetailRow: View {
    let label: String
    let value: String?

    var body: some View {
        if let value = value?.trimmed.nilIfEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(label)
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                    .frame(width: 80, alignment: .leading)
                Text(value)
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct ManualMatchSheet: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    let gameID: String
    @State private var query = ""
    @State private var matches: [GameMetadataMatch] = []
    @State private var message = ""
    @State private var isSearching = false
    @State private var applyingID: String?
    @State private var provider: MetadataProvider = .igdb

    var body: some View {
        let game = store.game(id: gameID)
        let platform = store.platform(id: game?.platformID)
        let active = store.settings.activeProviders

        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Fix Match")
                        .font(.title2.bold())
                    Text("Search \(provider.title) for \(platform?.name ?? "this platform") and pick the right entry for \(game?.title ?? "this game").")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            Picker("Source", selection: $provider) {
                ForEach(MetadataProvider.allCases) { option in
                    Text(active.contains(option) ? option.title : "\(option.title) (not set up)").tag(option)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: provider) { _, _ in
                matches = []
                search(game)
            }

            HStack {
                TextField("Title", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { search(game) }
                Button {
                    search(game)
                } label: {
                    Label("Search", systemImage: "magnifyingglass")
                }
                .disabled(isSearching || query.trimmed.isEmpty)
            }

            if isSearching {
                ProgressView("Searching…")
            } else if !message.isEmpty {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(matches) { match in
                        HStack(alignment: .top, spacing: 12) {
                            if match.provider == .igdb {
                                ArtworkImage(url: match.previewImageURL, contentMode: .fit, maxPixel: 200) {
                                    Image(systemName: "photo")
                                        .foregroundStyle(.secondary)
                                }
                                .frame(width: 54, height: 72)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                Text(match.title)
                                    .font(.headline)
                                Text([match.platformName, match.releaseDate, match.genres.prefix(3).joined(separator: ", ")]
                                    .compactMap { $0?.trimmed.nilIfEmpty }
                                    .joined(separator: " • "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if let summary = match.summary {
                                    Text(summary)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(3)
                                }
                            }
                            Spacer()
                            Button {
                                apply(match, game: game)
                            } label: {
                                if applyingID == match.id {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Label("Use", systemImage: "checkmark.circle")
                                }
                            }
                            .disabled(applyingID != nil)
                        }
                        .padding(12)
                        .background(Color.gray.opacity(0.1), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 720, height: 560)
        .onAppear {
            if query.isEmpty {
                query = game.map { store.suggestedSearchTitle(for: $0) } ?? ""
                // Start where a match is most likely: ScreenScraper for ROMs, IGDB for Mac games.
                let preferred: MetadataProvider = platform?.kind == .macApps ? .igdb : .screenScraper
                let other: MetadataProvider = preferred == .igdb ? .screenScraper : .igdb
                let start = active.contains(preferred) || !active.contains(other) ? preferred : other
                if provider == start {
                    search(game)
                } else {
                    provider = start
                }
            }
        }
    }

    private func search(_ game: LibraryGame?) {
        guard let game, !query.trimmed.isEmpty else { return }
        isSearching = true
        message = ""
        Task {
            defer { isSearching = false }
            do {
                matches = try await store.searchMatches(query: query.trimmed, for: game, provider: provider)
                message = matches.isEmpty ? "No results. Try a shorter title or a different spelling." : "\(matches.count) result\(matches.count == 1 ? "" : "s")."
            } catch {
                matches = []
                message = error.localizedDescription
            }
        }
    }

    private func apply(_ match: GameMetadataMatch, game: LibraryGame?) {
        guard let game else { return }
        applyingID = match.id
        Task {
            defer { applyingID = nil }
            do {
                try await store.applyMatch(match, to: game)
                dismiss()
            } catch {
                message = error.localizedDescription
            }
        }
    }
}

struct ArtworkEditorSheet: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    let gameID: String
    @State private var urlStrings: [CustomArtworkKind: String] = [:]
    @State private var errorMessage = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Custom Artwork")
                        .font(.title2.bold())
                    Text("Your own images override scraped artwork. Choose a file, drop one on a slot, or paste an image URL.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            if let game = store.game(id: gameID) {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(CustomArtworkKind.allCases) { kind in
                        slot(kind, game: game)
                    }
                }
            }

            if !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(.red)
            }
        }
        .padding(20)
        .frame(width: 820)
    }

    private func slot(_ kind: CustomArtworkKind, game: LibraryGame) -> some View {
        let custom: URL? = switch kind {
        case .cover: game.userData.customCoverURL
        case .hero: game.userData.customHeroURL
        case .logo: game.userData.customLogoURL
        }
        let current: URL? = switch kind {
        case .cover: game.coverImageURL
        case .hero: game.heroImageURL
        case .logo: game.logoImageURL
        }

        return VStack(alignment: .leading, spacing: 8) {
            Text(kind.title)
                .font(.headline)
            ArtworkImage(url: current, contentMode: .fit, maxPixel: 600) {
                Image(systemName: "photo.badge.plus")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 240, height: 180)
            .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                _ = providers.first?.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in set(kind, from: url, game: game) }
                }
                return true
            }

            HStack {
                Button("Choose…") { choose(kind, game: game) }
                Button("Reset") { store.clearCustomArtwork(kind, for: game) }
                    .disabled(custom == nil)
            }
            HStack {
                TextField("Image URL", text: Binding(get: { urlStrings[kind] ?? "" }, set: { urlStrings[kind] = $0 }))
                    .textFieldStyle(.roundedBorder)
                Button("Use") {
                    guard let url = URL(string: urlStrings[kind]?.trimmed ?? ""), url.scheme?.hasPrefix("http") == true else {
                        errorMessage = "Enter a full http(s) image URL."
                        return
                    }
                    set(kind, from: url, game: game)
                }
            }
        }
        .frame(width: 240)
    }

    private func choose(_ kind: CustomArtworkKind, game: LibraryGame) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        set(kind, from: url, game: game)
    }

    private func set(_ kind: CustomArtworkKind, from url: URL, game: LibraryGame) {
        do {
            try store.setCustomArtwork(kind, from: url, for: game)
            errorMessage = ""
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
