import SwiftUI

struct PlatformInfoSheet: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var router: SheetRouter
    @Environment(\.dismiss) private var dismiss
    let platformID: String

    var body: some View {
        if let platform = store.platform(id: platformID) {
            content(platform)
        } else {
            ContentUnavailableView("Platform removed", systemImage: "questionmark")
                .frame(width: 400, height: 300)
        }
    }

    private func content(_ platform: Platform) -> some View {
        let info = store.platformInfo[platform.id]
        let isFetching = store.fetchingPlatformInfo.contains(platform.id)
        let games = store.games.filter { $0.platformID == platform.id }

        return VStack(spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                ArtworkImage(url: info?.fanartURL ?? info?.illustrationURL, contentMode: .fill, maxPixel: 2000) {
                    LinearGradient(colors: [Color(white: 0.2), Color(white: 0.05)], startPoint: .top, endPoint: .bottom)
                }
                .frame(height: 230)
                .clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)

                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 10) {
                        if let wheel = info?.wheelURL {
                            ArtworkImage(url: wheel, contentMode: .fit, maxPixel: 900) { EmptyView() }
                                .frame(maxWidth: 320, maxHeight: 90, alignment: .leading)
                        } else {
                            Text(platform.name)
                                .font(.system(size: 36, weight: .heavy, design: .rounded))
                        }
                        if let names = info?.names, names.count > 1 {
                            Text("Also known as " + names.dropFirst().prefix(4).joined(separator: ", "))
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.7))
                        }
                    }
                    Spacer()
                    if let photo = info?.photoURL {
                        ArtworkImage(url: photo, contentMode: .fit, maxPixel: 900) { EmptyView() }
                            .frame(width: 260, height: 170)
                            .shadow(color: .black.opacity(0.6), radius: 20, y: 10)
                    }
                }
                .padding(22)
                .foregroundStyle(.white)

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            .frame(height: 230)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if info == nil {
                        ContentUnavailableView {
                            Label("No platform info yet", systemImage: "info.circle")
                        } description: {
                            Text(store.hasScreenScraperAccount
                                 ? "Fetch the console's details, photo and logo from ScreenScraper, plus a Wikipedia summary."
                                 : "Only the Wikipedia summary can be fetched until you add a ScreenScraper account in Settings.")
                        } actions: {
                            Button(isFetching ? "Fetching…" : "Fetch Platform Info") { store.fetchPlatformInfo(platform) }
                                .buttonStyle(.borderedProminent)
                                .disabled(isFetching)
                        }
                    }

                    if let info {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                            fact("Manufacturer", info.company)
                            fact("Years", info.yearsText)
                            fact("Type", info.type)
                            fact("Media", info.mediaType)
                            fact("Your games", "\(games.count)")
                            fact("On disk", ByteCountFormatter.string(fromByteCount: Int64(games.reduce(0) { $0 + $1.totalSize }), countStyle: .file))
                            fact("Scraped", "\(games.filter { $0.lookupState == .success }.count) of \(games.count)")
                            fact("ScreenScraper ID", info.systemID.map { "#\($0)" })
                        }

                        if let summary = info.summary {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("About")
                                    .font(.headline)
                                Text(summary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let url = info.wikipediaURL {
                                    Link("Read more on Wikipedia", destination: url)
                                }
                            }
                        }

                        if let controller = info.controllerURL {
                            imageCard("Controller", controller)
                        }

                        if !info.extensions.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Known file types")
                                    .font(.headline)
                                Text(info.extensions.map { ".\($0)" }.joined(separator: "  "))
                                    .font(.system(.callout, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }

                        HStack {
                            Text("Updated \(info.fetchedAt.formatted(.relative(presentation: .named)))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Edit Platform…") { router.sheet = .editPlatform(platform) }
                            Button(isFetching ? "Fetching…" : "Refresh") { store.fetchPlatformInfo(platform) }
                                .disabled(isFetching)
                        }
                    }
                }
                .padding(22)
            }
        }
        .frame(width: 820, height: 720)
    }

    @ViewBuilder
    private func fact(_ label: String, _ value: String?) -> some View {
        if let value = value?.trimmed.nilIfEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(label.uppercased())
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.callout.bold())
                    .lineLimit(2)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)
            .background(Color.gray.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func imageCard(_ title: String, _ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
            ArtworkImage(url: url, contentMode: .fit, maxPixel: 800) { ProgressView() }
                .frame(width: 240, height: 150)
                .padding(8)
                .background(Color.gray.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

struct FindMacGamesSheet: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    let platformID: String
    @State private var apps: [MacAppInspector.AppInfo] = []
    @State private var selected = Set<String>()
    @State private var isLoading = true
    @State private var showAll = false

    private var platform: Platform? {
        store.platform(id: platformID)
    }

    /// Apps already in the library (through a folder scan or a link).
    private var libraryPaths: Set<String> {
        Set(store.games.filter { $0.platformID == platformID }.flatMap(\.items).map(\.path))
    }

    private var shownApps: [MacAppInspector.AppInfo] {
        showAll ? apps : apps.filter { $0.looksLikeGame || libraryPaths.contains($0.path) || selected.contains($0.path) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Find Mac Games")
                        .font(.title2.bold())
                    Text("Apps in /Applications, ~/Applications and Steam that look like games are ticked. Tick anything else you want to link, like Battle.net games.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Show all apps", isOn: $showAll)
                    .toggleStyle(.switch)
            }

            if isLoading {
                ProgressView("Looking through your apps…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(shownApps) { app in
                    HStack(spacing: 10) {
                        Toggle("", isOn: Binding(
                            get: { selected.contains(app.path) },
                            set: { isOn in
                                if isOn { selected.insert(app.path) } else { selected.remove(app.path) }
                            }
                        ))
                        .toggleStyle(.checkbox)
                        .labelsHidden()

                        Image(nsImage: ArtworkCache.shared.appIcon(for: URL(fileURLWithPath: app.path)))
                            .resizable()
                            .frame(width: 28, height: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.name)
                                .font(.callout.bold())
                            Text(app.path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        if !app.gameSignals.isEmpty {
                            Text(app.gameSignals.joined(separator: " • "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            HStack {
                Text("\(selected.count) selected")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Update Library") { apply() }
                    .buttonStyle(.borderedProminent)
                    .disabled(isLoading)
            }
        }
        .padding(20)
        .frame(width: 760, height: 640)
        .task {
            let found = await store.discoverMacApps(additionalFolders: platform?.folders.map(\.path) ?? [])
            let existing = libraryPaths.union(platform?.linkedPaths ?? [])
            apps = found
            selected = Set(found.filter { existing.contains($0.path) || ($0.looksLikeGame && existing.isEmpty) }.map(\.path))
            isLoading = false
        }
    }

    private func apply() {
        guard var platform else { return }
        let listed = Set(apps.map(\.path))
        let foundByFolders = libraryPaths.subtracting(platform.linkedPaths)

        // Ticked apps that a folder scan doesn't already find become links.
        let newLinks = apps.map(\.path).filter { selected.contains($0) && !foundByFolders.contains($0) }
        platform.linkedPaths = platform.linkedPaths.filter { !listed.contains($0) } + newLinks

        // Unticked apps inside a scanned folder are hidden so the next scan doesn't bring them back.
        let newlyHidden = apps.map(\.path).filter { !selected.contains($0) && platform.contains(pathInFolder: $0) }
        platform.excludedPaths = platform.excludedPaths.filter { !listed.contains($0) } + newlyHidden

        store.updatePlatform(platform)
        dismiss()
    }
}
