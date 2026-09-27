import SwiftUI
import UniformTypeIdentifiers

/// Adds a single game to a platform: a ROM file, a Mac app, or a named command game.
struct AddGameSheet: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    let platformID: String

    @State private var files: [URL] = []
    @State private var title = ""
    @State private var value = ""
    @State private var command = ""
    @State private var searchTitle = ""
    @State private var screenScraperSystemID: Int?
    @State private var igdbIDs = ""

    private var platform: Platform? {
        store.platform(id: platformID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Add Game to \(platform?.name ?? "Platform")")
                        .font(.title2.bold())
                    Text(subtitle)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }

            if let platform {
                switch platform.kind {
                case .emulated, .macApps:
                    fileForm(platform)
                case .commands:
                    commandForm(platform)
                }
            }

            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Add Game") { add() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canAdd)
            }
        }
        .padding(22)
        .frame(width: 560)
        .onAppear {
            if platform?.kind != .commands, files.isEmpty {
                chooseFiles()
            }
        }
    }

    private var subtitle: String {
        switch platform?.kind {
        case .macApps: "Pick one or more game apps. They're added even if they live outside this platform's folders."
        case .commands: "Give the game a name and the value that goes into {value} in the platform's command."
        default: "Pick one or more game files. They're added even if they live outside this platform's folders."
        }
    }

    private var canAdd: Bool {
        switch platform?.kind {
        case .commands: !title.trimmed.isEmpty && (!value.trimmed.isEmpty || !command.trimmed.isEmpty)
        default: !files.isEmpty
        }
    }

    @ViewBuilder
    private func fileForm(_ platform: Platform) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(files, id: \.self) { file in
                HStack(spacing: 8) {
                    if file.pathExtension.lowercased() == "app" {
                        Image(nsImage: ArtworkCache.shared.appIcon(for: file))
                            .resizable()
                            .frame(width: 20, height: 20)
                    } else {
                        Image(systemName: "doc")
                            .foregroundStyle(.secondary)
                    }
                    Text(file.lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button {
                        files.removeAll { $0 == file }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                }
            }

            Button(files.isEmpty ? "Choose…" : "Choose More…") { chooseFiles() }

            if files.count == 1 {
                TextField("Display title (optional)", text: $title, prompt: Text(suggestedTitle(for: files[0])))
                    .textFieldStyle(.roundedBorder)
            }

            if platform.kind == .emulated, let file = files.first(where: { !platform.normalizedExtensions.contains($0.pathExtension.lowercased()) }) {
                Label(".\(file.pathExtension) isn't in this platform's file types, but it will still be added.", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func commandForm(_ platform: Platform) -> some View {
        Form {
            TextField("Title", text: $title, prompt: Text("Pokémon Gold"))
            TextField("Value", text: $value, prompt: Text("gold"))
                .font(.system(.body, design: .monospaced))
            TextField("Own launch command (optional)", text: $command, prompt: Text(platform.launchCommand))
                .font(.system(.body, design: .monospaced))
            TextField("Search title (optional)", text: $searchTitle, prompt: Text(title.isEmpty ? "Used to find artwork" : title))
            if store.systems.isEmpty {
                TextField("ScreenScraper system ID (optional)", text: Binding(
                    get: { screenScraperSystemID.map(String.init) ?? "" },
                    set: { screenScraperSystemID = Int($0.trimmed) }
                ))
            } else {
                Picker("ScreenScraper system", selection: $screenScraperSystemID) {
                    Text("Platform default").tag(Int?.none)
                    ForEach(store.systems) { system in
                        Text(system.name).tag(Optional(system.id))
                    }
                }
            }
            TextField("IGDB platform IDs (optional)", text: $igdbIDs, prompt: Text("22"))
        }
        .formStyle(.grouped)
        .frame(height: 300)
    }

    private func suggestedTitle(for file: URL) -> String {
        if file.pathExtension.lowercased() == "app" {
            return MacAppInspector.inspect(appAt: file)?.name ?? file.deletingPathExtension().lastPathComponent
        }
        return TitleParser.parse(fileName: file.lastPathComponent).title
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.treatsFilePackagesAsDirectories = false
        panel.prompt = "Add"
        if platform?.kind == .macApps {
            panel.allowedContentTypes = [.application]
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
        } else if let folder = platform?.folders.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            panel.directoryURL = folder.url
        }
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !files.contains(url) {
            files.append(url)
        }
    }

    private func add() {
        guard let platform else { return }
        switch platform.kind {
        case .commands:
            let ids = igdbIDs.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            store.addCommandGame(
                CommandGameEntry(
                    title: title.trimmed,
                    value: value.trimmed,
                    launchCommand: command.trimmed.nilIfEmpty,
                    searchTitle: searchTitle.trimmed.nilIfEmpty,
                    screenScraperSystemID: screenScraperSystemID,
                    igdbPlatformIDs: ids.isEmpty ? nil : ids
                ),
                to: platform.id
            )
        case .emulated, .macApps:
            if files.count == 1 {
                store.addGameFile(files[0], to: platform.id, title: title)
            } else {
                store.linkPaths(files, to: platform.id)
            }
        }
        dismiss()
    }
}
