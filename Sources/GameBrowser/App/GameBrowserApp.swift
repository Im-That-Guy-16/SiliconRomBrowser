import AppKit
import GameController
import SwiftUI

@MainActor
enum AppEnvironment {
    static let store = LibraryStore()
}

@main
enum GameBrowserMain {
    static func main() {
        // Started by the login agent: watch for controllers in the background instead of showing the app.
        if CommandLine.arguments.contains(ControllerWatcher.argument) {
            ControllerWatcher.run()
        }
        GameBrowserApp.main()
    }
}

struct GameBrowserApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AppEnvironment.store

    init() {
        Self.applyLaunchInterface()
    }

    var body: some Scene {
        WindowGroup("Game Browser") {
            ContentView()
                .environmentObject(store)
                .environmentObject(store.launcher)
                .frame(minWidth: 1100, minHeight: 680)
        }
        .defaultSize(width: 1560, height: 900)
        .commands {
            LibraryCommands(store: store)
        }

        Settings {
            SettingsView()
                .environmentObject(store)
        }
    }

    private static func applyLaunchInterface() {
        let launchInterface: InterfaceStyle = UserDefaults.standard.bool(forKey: BigScreenMode.launchArgumentKey) ? .console : .classic
        UserDefaults.standard.set(launchInterface.rawValue, forKey: "interfaceStyle")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var store: LibraryStore?
    private var controllerObserver: NSObjectProtocol?
    private let launchedAt = Date()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let store = AppEnvironment.store
        self.store = store
        GameStage.shared.install(store: store)
        GameQuitShortcut.shared.install(launcher: store.launcher)

        // `swift run` starts the binary without a bundle; make sure it still behaves like a regular app.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        if UserDefaults.standard.bool(forKey: BigScreenMode.launchArgumentKey) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                BigScreenMode.shared.enter()
            }
        }
        // Keep the login agent pointing at this copy of the app when the setting is on.
        ControllerWatcherAgent.sync(enabled: UserDefaults.standard.bool(forKey: ControllerAutomationPreferences.openOnConnectKey))

        // A controller joining switches to big screen, from either interface.
        controllerObserver = NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, BigScreenMode.shouldEnterOnControllerConnect(), !BigScreenMode.shared.isActive else { return }
                // Controllers already connected at launch are reported too; the window may not exist yet.
                let delay = Date().timeIntervalSince(self.launchedAt) < 2 ? 0.6 : 0
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    BigScreenMode.shared.enter()
                }
            }
        }
        // Starts controller discovery even when the classic view (which doesn't use controllers) is showing.
        _ = GCController.controllers()
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard UserDefaults.standard.bool(forKey: ControllerAutomationPreferences.disconnectOnQuitKey) else { return }
        // Leave the pad connected if a game launched from here is still running.
        if let launcher = store?.launcher, !launcher.sessions.isEmpty {
            ControllerWatcher.log("quit with a game running; controllers left connected")
            return
        }
        let names = BluetoothControllers.disconnectAll()
        ControllerWatcher.log("quit; disconnected \(names.isEmpty ? "nothing" : names.joined(separator: ", "))")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

struct LibraryCommands: Commands {
    @ObservedObject var store: LibraryStore
    @AppStorage("interfaceStyle") private var interfaceStyle = InterfaceStyle.console

    var body: some Commands {
        CommandGroup(before: .toolbar) {
            Picker("Interface", selection: $interfaceStyle) {
                Text("Console View").tag(InterfaceStyle.console)
                Text("Classic View").tag(InterfaceStyle.classic)
            }
            .pickerStyle(.inline)
            Button(interfaceStyle == .console ? "Switch to Classic View" : "Switch to Console View") {
                interfaceStyle = interfaceStyle == .console ? .classic : .console
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
            Divider()
        }

        CommandGroup(after: .newItem) {
            Button("Rescan Library") {
                store.rescan()
            }
            .keyboardShortcut("r", modifiers: [.command])
            .disabled(store.isScanning)

            Button("Fetch Missing Artwork") {
                store.scrape(platformID: store.selectedPlatform?.id)
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(store.isScraping)
        }

        CommandMenu("Game") {
            Button("Play") {
                if let game = store.game(id: store.selectedGameID) {
                    store.play(game)
                }
            }
            .keyboardShortcut(.return, modifiers: [.command])
            .disabled(store.selectedGameID == nil)

            Button("Toggle Favorite") {
                if let game = store.game(id: store.selectedGameID) {
                    store.toggleFavorite(game)
                }
            }
            .keyboardShortcut("f", modifiers: [.command, .option])
            .disabled(store.selectedGameID == nil)

            Button("Show in Finder") {
                if let item = store.game(id: store.selectedGameID)?.primaryItem {
                    store.reveal(item)
                }
            }
            .keyboardShortcut("r", modifiers: [.command, .option])
            .disabled(store.selectedGameID == nil)
        }
    }
}
