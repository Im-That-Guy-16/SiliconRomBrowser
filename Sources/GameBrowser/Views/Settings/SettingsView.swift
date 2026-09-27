import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            ScreenScraperSettingsView()
                .tabItem { Label("ScreenScraper", systemImage: "photo.on.rectangle.angled") }
            IGDBSettingsView()
                .tabItem { Label("IGDB", systemImage: "gamecontroller") }
            LibrarySettingsView()
                .tabItem { Label("Library", systemImage: "books.vertical") }
        }
        .frame(width: 560)
    }
}

private struct ScreenScraperSettingsView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var credentials = ScreenScraperCredentials()
    @State private var testMessage: String?
    @State private var testFailed = false
    @State private var isTesting = false
    @State private var showAdvanced = false

    var body: some View {
        Form {
            Section {
                Toggle("Use ScreenScraper for artwork and details", isOn: Binding(
                    get: { store.settings.screenScraperEnabled },
                    set: { isOn in
                        var settings = store.settings
                        settings.screenScraperEnabled = isOn
                        store.saveSettings(settings)
                    }
                ))
            } footer: {
                Text("Best for ROMs: matches by file hash and name, and has logos, box art, gameplay clips and manuals.")
            }

            Section {
                TextField("Username", text: $credentials.memberUsername)
                SecureField("Password", text: $credentials.memberPassword)
            } header: {
                Text("Your account")
            } footer: {
                Text("Free at screenscraper.fr. Logging in raises your daily limit and the number of games scraped at once.")
            }

            Section {
                DisclosureGroup("Developer credentials", isExpanded: $showAdvanced) {
                    TextField("Dev username", text: $credentials.devUsername)
                    SecureField("Dev password", text: $credentials.devPassword)
                    TextField("Software name", text: $credentials.softwareName)
                }
            } footer: {
                Text("ScreenScraper's API needs developer credentials as well as your login. Request them on the ScreenScraper forum; the software name must match the one you registered.")
            }

            if SwitchLoaderImport.isAvailable {
                Section {
                    HStack {
                        Text("Found ScreenScraper credentials saved by SwitchLoader.")
                        Spacer()
                        Button("Import") {
                            if let imported = SwitchLoaderImport.credentials() {
                                credentials = imported
                                showAdvanced = true
                                testMessage = "Imported. Press Save to use them."
                                testFailed = false
                            }
                        }
                    }
                }
            }

            Section {
                HStack {
                    Button(isTesting ? "Testing…" : "Test Connection") { test() }
                        .disabled(isTesting || !credentials.trimmedCopy.isUsable)
                    Spacer()
                    Button("Save") { save() }
                        .buttonStyle(.borderedProminent)
                }
                if let testMessage {
                    Text(testMessage)
                        .font(.callout)
                        .foregroundStyle(testFailed ? .red : .secondary)
                        .textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 520)
        .onAppear {
            credentials = store.settings.screenScraper
            showAdvanced = !credentials.hasDeveloperCredentials
        }
    }

    private func save() {
        var settings = store.settings
        settings.screenScraper = credentials
        store.saveSettings(settings)
        testMessage = "Saved."
        testFailed = false
    }

    private func test() {
        isTesting = true
        testMessage = nil
        Task {
            defer { isTesting = false }
            do {
                testMessage = try await store.testScreenScraper(credentials.trimmedCopy)
                testFailed = false
            } catch {
                testMessage = error.localizedDescription
                testFailed = true
            }
        }
    }
}

private struct IGDBSettingsView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var credentials = IGDBCredentials()
    @State private var testMessage: String?
    @State private var testFailed = false
    @State private var isTesting = false

    var body: some View {
        Form {
            Section {
                Toggle("Use IGDB for artwork and details", isOn: Binding(
                    get: { store.settings.igdbEnabled },
                    set: { isOn in
                        var settings = store.settings
                        settings.igdbEnabled = isOn
                        store.saveSettings(settings)
                    }
                ))
            } footer: {
                Text("Best for PC and Mac games and newer releases: covers, artwork, screenshots and trailers. Used first for Mac games, and as a fallback for ROMs ScreenScraper can't match.")
            }

            Section {
                TextField("Client ID", text: $credentials.clientID)
                SecureField("Client Secret", text: $credentials.clientSecret)
            } header: {
                Text("Twitch developer app")
            } footer: {
                Text("IGDB is run by Twitch. Register a free app at dev.twitch.tv/console/apps (any OAuth redirect URL, e.g. http://localhost) and paste its Client ID and a Client Secret here.")
            }

            if SwitchLoaderImport.igdbCredentials() != nil {
                Section {
                    HStack {
                        Text("Found IGDB credentials saved by SwitchLoader.")
                        Spacer()
                        Button("Import") {
                            if let imported = SwitchLoaderImport.igdbCredentials() {
                                credentials = imported
                                testMessage = "Imported. Press Save to use them."
                                testFailed = false
                            }
                        }
                    }
                }
            }

            Section {
                HStack {
                    Button(isTesting ? "Testing…" : "Test Connection") { test() }
                        .disabled(isTesting || !credentials.trimmedCopy.isUsable)
                    Spacer()
                    Button("Save") { save() }
                        .buttonStyle(.borderedProminent)
                }
                if let testMessage {
                    Text(testMessage)
                        .font(.callout)
                        .foregroundStyle(testFailed ? .red : .secondary)
                        .textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 520)
        .onAppear {
            credentials = store.settings.igdb ?? IGDBCredentials()
        }
    }

    private func save() {
        var settings = store.settings
        settings.igdb = credentials.trimmedCopy
        store.saveSettings(settings)
        testMessage = "Saved. Unmatched games will be tried on IGDB after the next scan, or use Scrape → Fetch Missing Artwork now."
        testFailed = false
    }

    private func test() {
        isTesting = true
        testMessage = nil
        Task {
            defer { isTesting = false }
            do {
                testMessage = try await store.testIGDB(credentials.trimmedCopy)
                testFailed = false
            } catch {
                testMessage = error.localizedDescription
                testFailed = true
            }
        }
    }
}

private struct LibrarySettingsView: View {
    @EnvironmentObject private var store: LibraryStore
    @AppStorage("interfaceStyle") private var interfaceStyle = InterfaceStyle.console
    @AppStorage("videoSnapSound") private var videoSnapSound = false
    @AppStorage(ControllerAutomationPreferences.openOnConnectKey) private var openOnControllerConnect = false
    @AppStorage(BigScreenMode.onControllerConnectKey) private var bigScreenOnControllerConnect = true
    @AppStorage(GameStage.enabledKey) private var playsInPanel = true
    @State private var accessibilityTrusted = ExternalWindow.isTrusted
    @State private var bezelMessage: String?
    @AppStorage(ControllerAutomationPreferences.disconnectOnQuitKey) private var disconnectControllersOnQuit = false
    @State private var controllerStatus = ""

    private var settings: Binding<AppSettings> {
        Binding(get: { store.settings }, set: { store.saveSettings($0) })
    }

    private func refreshControllerStatus() {
        let connected = BluetoothControllers.connected().compactMap(\.name)
        let agent = ControllerWatcherAgent.isInstalled ? "watcher on" : "watcher off"
        controllerStatus = (connected.isEmpty ? "No controller connected" : connected.joined(separator: ", ")) + " · " + agent
    }

    var body: some View {
        Form {
            Section("Scraping") {
                Picker("Preferred region", selection: settings.preferredRegion) {
                    ForEach(MediaRegion.allCases) { region in
                        Text(region.title).tag(region)
                    }
                }
                Stepper(value: settings.hashLimitMegabytes, in: 0...4096, step: 16) {
                    LabeledContent("Hash files up to", value: "\(store.settings.hashLimitMegabytes) MB")
                }
                .help("Hashing finds exact matches but reads the whole file. Cartridge ROMs are tiny; disc images are matched by file name instead.")
                Toggle("Fetch artwork for new games automatically", isOn: settings.autoScrapeNewGames)
                Toggle("Download screenshots", isOn: settings.downloadScreenshots)
                Toggle("Download video snaps", isOn: settings.downloadVideoSnaps)
                    .help("Short gameplay clips from ScreenScraper, played on the console game screen. A few MB per game.")
                Toggle("Play video snaps with sound", isOn: $videoSnapSound)
                LabeledContent("Existing games") {
                    Button("Refresh Artwork & Videos") { store.refreshAllMedia() }
                        .help("Reloads every matched game's media from the sources it was matched on, picking up video snaps and new artwork.")
                }
            }

            Section("Controller") {
                Toggle("Open Game Browser when a controller connects", isOn: $openOnControllerConnect)
                    .help("Turn on your pad and Game Browser opens. A small background helper watches for controllers while Game Browser is closed.")
                    .onChange(of: openOnControllerConnect) { _, enabled in
                        if enabled { _ = BluetoothControllers.connected() }
                        ControllerWatcherAgent.sync(enabled: enabled)
                        refreshControllerStatus()
                    }
                Toggle("Switch to big screen when a controller connects", isOn: $bigScreenOnControllerConnect)
                    .help("Big screen covers the whole display: no window, menu bar, Dock or cursor. Click the DualSense touchpad or press ⌃⌘F to leave it.")
                Toggle("Disconnect Bluetooth controllers when Game Browser quits", isOn: $disconnectControllersOnQuit)
                    .help("Turns a DualSense off when you quit. Controllers stay connected while a game launched from Game Browser is still running.")
                    .onChange(of: disconnectControllersOnQuit) { _, enabled in
                        // Asks for Bluetooth access now rather than silently at quit.
                        if enabled { _ = BluetoothControllers.connected() }
                        refreshControllerStatus()
                    }
                LabeledContent("Status") {
                    HStack {
                        Text(controllerStatus)
                            .foregroundStyle(.secondary)
                        Button("Disconnect Now") {
                            let names = BluetoothControllers.disconnectAll()
                            controllerStatus = names.isEmpty ? "No Bluetooth controllers to disconnect" : "Disconnected \(names.joined(separator: ", "))"
                        }
                    }
                }
                .onAppear(perform: refreshControllerStatus)
            }

            Section {
                LabeledContent("Bezels folder") {
                    HStack {
                        Button("Open in Finder") {
                            BezelLibrary.ensureFolder()
                            NSWorkspace.shared.open(BezelLibrary.folder)
                        }
                        Button("Create Templates") {
                            do {
                                let written = try BezelLibrary.writeTemplates(for: store.sortedPlatforms)
                                bezelMessage = "Made \(written.count) template\(written.count == 1 ? "" : "s") in Bezels/Templates."
                                NSWorkspace.shared.activateFileViewerSelecting(written)
                            } catch {
                                bezelMessage = error.localizedDescription
                            }
                        }
                        .help("A guide PNG per platform with the game window cut out at the right size, to give to a bezel designer.")
                    }
                }
                let files = BezelLibrary.availableFiles()
                LabeledContent("Bezels found", value: files.isEmpty ? "None yet" : "\(files.count)")
                if let bezelMessage {
                    Text(bezelMessage)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Bezels")
            } footer: {
                Text("PNG bezels replace the neon frame in the big screen panel. Name a file after a platform (\"Nintendo DS.png\", \"PlayStation 2.png\") to use it automatically, or pick one in Edit Platform. The game window is the transparent area in the middle.")
            }

            Section("Library") {
                Picker("Interface", selection: $interfaceStyle) {
                    Text("Console (big screen)").tag(InterfaceStyle.console)
                    Text("Classic").tag(InterfaceStyle.classic)
                }
                Toggle("Play games inside the big screen panel", isOn: $playsInPanel)
                    .help("In big screen, the game's logo moves into a strip at the top and the game runs inside a glowing panel. Mac games still open full screen. Turn off per platform in Edit Platform.")
                if playsInPanel {
                    LabeledContent("Accessibility") {
                        HStack {
                            Text(accessibilityTrusted ? "Allowed" : "Needed to place the game in the panel")
                                .foregroundStyle(accessibilityTrusted ? Color.secondary : Color.orange)
                            if !accessibilityTrusted {
                                Button("Allow…") {
                                    ExternalWindow.requestTrust()
                                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                                }
                            }
                        }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                        accessibilityTrusted = ExternalWindow.isTrusted
                    }
                }
                Toggle("Rescan folders on launch", isOn: settings.rescanOnLaunch)
                LabeledContent("Data folder") {
                    Button("Show in Finder") {
                        try? FileManager.default.createDirectory(at: AppPaths.root, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(AppPaths.root)
                    }
                }
                LabeledContent("Launch log") {
                    Button("Open") {
                        if FileManager.default.fileExists(atPath: AppPaths.launchLog.path) {
                            NSWorkspace.shared.open(AppPaths.launchLog)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 460)
    }
}
