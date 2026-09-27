import SwiftUI

enum ActiveSheet: Identifiable {
    case addPlatform
    case addGame(Platform)
    case editPlatform(Platform)
    case platformInfo(Platform)
    case findMacGames(Platform)
    case gameDetails(String)
    case manualMatch(String)
    case artwork(String)
    case video(title: String, url: URL)
    case trailer(title: String, url: URL)

    var id: String {
        switch self {
        case .addPlatform: "add"
        case let .addGame(platform): "add-game-\(platform.id)"
        case let .editPlatform(platform): "edit-\(platform.id)"
        case let .platformInfo(platform): "info-\(platform.id)"
        case let .findMacGames(platform): "find-\(platform.id)"
        case let .gameDetails(id): "details-\(id)"
        case let .manualMatch(id): "match-\(id)"
        case let .artwork(id): "art-\(id)"
        case let .video(_, url): "video-\(url.absoluteString)"
        case let .trailer(_, url): "trailer-\(url.absoluteString)"
        }
    }
}

final class SheetRouter: ObservableObject {
    @Published var sheet: ActiveSheet?
}

struct ContentView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var launcher: GameLauncher
    @StateObject private var router = SheetRouter()
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @AppStorage("interfaceStyle") private var interfaceStyle = InterfaceStyle.console

    var body: some View {
        Group {
            switch interfaceStyle {
            case .console:
                ConsoleRootView()
                    .ignoresSafeArea()
                    // No title text over the full-bleed console screens.
                    .navigationTitle("")
            case .classic:
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    PlatformSidebar()
                        .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 320)
                } detail: {
                    LibraryView()
                }
            }
        }
        .background(TransparentTitleBar(isEnabled: interfaceStyle == .console))
        .toolbarBackground(interfaceStyle == .console ? .hidden : .automatic, for: .windowToolbar)
        .environmentObject(router)
        .sheet(item: $router.sheet) { sheet in
            sheetContent(sheet)
                .environmentObject(store)
                .environmentObject(launcher)
                .environmentObject(router)
        }
        .task {
            openDebugSheetIfRequested()
        }
        .alert(item: $store.alert) { failure in
            Alert(title: Text(failure.title), message: Text(failure.message), dismissButton: .default(Text("OK")))
        }
        .alert(item: $launcher.lastFailure) { failure in
            Alert(title: Text(failure.title), message: Text(failure.message), dismissButton: .default(Text("OK")))
        }
    }

    /// Development hook: `-debugSheet editPlatform|platformInfo|gameDetails|manualMatch|addPlatform`.
    private func openDebugSheetIfRequested() {
        guard let name = UserDefaults.standard.string(forKey: "debugSheet") else { return }
        let platform = store.selectedPlatform ?? store.sortedPlatforms.first
        let gameID = store.visibleGames.first?.id
        switch name {
        case "editPlatform": router.sheet = platform.map { .editPlatform($0) }
        case "platformInfo": router.sheet = platform.map { .platformInfo($0) }
        case "gameDetails": router.sheet = gameID.map { .gameDetails($0) }
        case "manualMatch": router.sheet = gameID.map { .manualMatch($0) }
        case "addPlatform": router.sheet = .addPlatform
        default: break
        }
    }

    @ViewBuilder
    private func sheetContent(_ sheet: ActiveSheet) -> some View {
        switch sheet {
        case .addPlatform:
            AddPlatformSheet()
        case let .addGame(platform):
            AddGameSheet(platformID: platform.id)
        case let .editPlatform(platform):
            PlatformEditorSheet(platform: platform)
        case let .platformInfo(platform):
            PlatformInfoSheet(platformID: platform.id)
        case let .findMacGames(platform):
            FindMacGamesSheet(platformID: platform.id)
        case let .gameDetails(id):
            GameDetailSheet(gameID: id)
        case let .manualMatch(id):
            ManualMatchSheet(gameID: id)
        case let .artwork(id):
            ArtworkEditorSheet(gameID: id)
        case let .video(title, url):
            VideoPreviewSheet(title: title, remoteURL: url) { remote in
                try await store.downloadMedia(remote)
            }
        case let .trailer(title, url):
            if let trailer = YouTubeTrailer(title: title, url: url) {
                TrailerPlayerSheet(trailer: trailer)
            } else {
                ContentUnavailableView("Trailer unavailable", systemImage: "play.slash")
                    .frame(width: 400, height: 240)
            }
        }
    }
}
