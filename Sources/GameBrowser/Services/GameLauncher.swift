import AppKit
import Foundation

/// Fills `{file}`-style placeholders in a platform's launch command with shell-quoted values.
enum LaunchCommandBuilder {
    static let placeholders: [(token: String, description: String)] = [
        ("{file}", "Full path to the game file (or generated .m3u)"),
        ("{dir}", "Folder containing the file"),
        ("{name}", "File name without extension"),
        ("{filename}", "File name with extension"),
        ("{ext}", "File extension"),
        ("{title}", "Game title"),
        ("{value}", "Command games: the game's value, e.g. gold")
    ]

    /// `file` is nil for command games, whose file placeholders become empty strings.
    static func build(template: String, file: URL?, title: String, value: String? = nil) -> String {
        let values: [String: String] = [
            "file": file?.path ?? "",
            "dir": file?.deletingLastPathComponent().path ?? "",
            "name": file?.deletingPathExtension().lastPathComponent ?? "",
            "filename": file?.lastPathComponent ?? "",
            "ext": file?.pathExtension ?? "",
            "title": title,
            "value": value ?? ""
        ]

        var command = template
        for (key, value) in values {
            let quoted = shellQuote(value)
            // Users often wrap placeholders in quotes themselves; swap the whole quoted token so quoting isn't doubled.
            command = command
                .replacingOccurrences(of: "\"{\(key)}\"", with: quoted)
                .replacingOccurrences(of: "'{\(key)}'", with: quoted)
                .replacingOccurrences(of: "{\(key)}", with: quoted)
        }
        return command
    }

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    static func usesFilePlaceholder(_ template: String) -> Bool {
        ["{file}", "{dir}", "{name}", "{filename}"].contains { template.contains($0) }
    }

    /// Best-effort check that the program the command starts with exists.
    static func executableProblem(in template: String) -> String? {
        var trimmed = template.trimmed
        guard !trimmed.isEmpty else { return "Enter a launch command." }

        // Skip leading environment assignments like `POKEPORT_VERSION={value} FOO="bar baz"`.
        let assignment = try! NSRegularExpression(pattern: #"^[A-Za-z_][A-Za-z0-9_]*=("[^"]*"|'[^']*'|\S*)\s+"#)
        while let match = assignment.firstMatch(in: trimmed, range: NSRange(location: 0, length: (trimmed as NSString).length)) {
            trimmed = (trimmed as NSString).substring(from: match.range.length).trimmed
        }
        guard !trimmed.isEmpty else { return "The command only sets variables; add the program to run." }

        let executable: String
        if trimmed.hasPrefix("\"") {
            let rest = trimmed.dropFirst()
            guard let end = rest.firstIndex(of: "\"") else { return "The command has an unclosed quote." }
            executable = String(rest[..<end])
        } else {
            executable = String(trimmed.split(separator: " ").first ?? "")
        }

        let expanded = executable.replacingOccurrences(of: "$HOME", with: NSHomeDirectory())
        if expanded.hasPrefix("/") || expanded.hasPrefix("~") {
            let path = (expanded as NSString).expandingTildeInPath
            return FileManager.default.isExecutableFile(atPath: path) ? nil : "Not found: \(path)"
        }
        return nil
    }
}

struct LaunchFailure: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let message: String
}

@MainActor
final class GameLauncher: ObservableObject {
    struct Session {
        let gameID: String
        let startedAt: Date
        let process: Process?
        let application: NSRunningApplication?
    }

    @Published private(set) var sessions: [String: Session] = [:]
    @Published var lastFailure: LaunchFailure?

    /// Called with the game ID and seconds played when a session ends.
    var onSessionEnded: ((String, TimeInterval) -> Void)?
    /// Also called when a session ends, for the big screen launch panel.
    var onPanelSessionEnded: ((String) -> Void)?

    /// The shell process running a game's command, if it was launched that way.
    func processIdentifier(for gameID: String) -> pid_t? {
        guard let process = sessions[gameID]?.process, process.isRunning else { return nil }
        return process.processIdentifier
    }

    private var terminationObserver: NSObjectProtocol?

    init() {
        terminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let pid = app.processIdentifier
            MainActor.assumeIsolated {
                self?.applicationTerminated(pid: pid)
            }
        }
    }

    func isRunning(_ gameID: String) -> Bool {
        sessions[gameID] != nil
    }

    /// `windowed` asks the emulator for a window (for the big screen panel) by swapping its full screen switch.
    func launch(game: LibraryGame, item explicitItem: LibraryItem?, platform: Platform, windowed: Bool = false) {
        guard sessions[game.id] == nil else { return }
        guard let item = explicitItem ?? game.primaryItem else {
            fail("Nothing to launch", "\(game.displayTitle) has no files.")
            return
        }
        let commandEntry = item.kind == .command ? platform.commandGame(forItemPath: item.path) : nil
        if item.kind == .command, commandEntry == nil {
            fail("Game not found", "\(game.displayTitle) is no longer listed in \(platform.name). Check Edit Platform.")
            return
        }
        guard item.kind == .command || FileManager.default.fileExists(atPath: item.path) else {
            fail("Game is offline", "\(item.path) could not be found. If it lives on an external drive, connect the drive and try again.")
            return
        }

        let template = Self.effectiveCommand(game: game, item: item, platform: platform)
            .map { windowed && EmulatorFullScreen.flags(for: $0) != nil ? EmulatorFullScreen.setting(false, in: $0) : $0 }
        if item.kind == .app, template == nil {
            launchApplication(game: game, item: item)
            return
        }
        guard let template else {
            fail("No launch command", "Set a launch command for \(platform.name) in Edit Platform, or for this game in its Details.")
            return
        }

        if let commandEntry {
            runShellCommand(LaunchCommandBuilder.build(template: template, file: nil, title: game.displayTitle, value: commandEntry.value), game: game)
            return
        }

        var fileURL = item.url
        if explicitItem == nil, platform.multiDiscMode == .m3uPlaylist, game.isMultiDisc, item.kind != .playlist {
            do {
                fileURL = try writePlaylist(for: game)
            } catch {
                fail("Couldn't create playlist", error.localizedDescription)
                return
            }
        }

        let command = LaunchCommandBuilder.build(template: template, file: fileURL, title: game.displayTitle)
        runShellCommand(command, game: game)
    }

    /// The command a game will run: its own override, then its command-game entry's command, then the platform's.
    /// Nil means there's nothing to run (Mac apps then open directly).
    static func effectiveCommand(game: LibraryGame, item: LibraryItem?, platform: Platform) -> String? {
        if let override = game.userData.launchCommandOverride?.trimmed.nilIfEmpty {
            return override
        }
        if let item, item.kind == .command, let entryCommand = platform.commandGame(forItemPath: item.path)?.launchCommand?.trimmed.nilIfEmpty {
            return entryCommand
        }
        if item?.kind == .app {
            return nil
        }
        return platform.launchCommand.trimmed.nilIfEmpty
    }

    /// Asks the game to quit, then force-quits it if it's still running a few seconds later.
    /// Some emulators (DuckStation, for one) ignore a polite quit while showing an error.
    func stop(_ gameID: String, forceAfter delay: Duration = .seconds(4)) {
        guard let session = sessions[gameID] else { return }
        if let process = session.process, process.isRunning {
            let pid = process.processIdentifier
            Self.signalChildren(of: pid, signal: SIGTERM)
            process.terminate()
            Task { @MainActor in
                try? await Task.sleep(for: delay)
                guard process.isRunning else { return }
                Self.signalChildren(of: pid, signal: SIGKILL)
                kill(pid, SIGKILL)
            }
        } else if let application = session.application {
            application.terminate()
            Task { @MainActor in
                try? await Task.sleep(for: delay)
                if !application.isTerminated {
                    application.forceTerminate()
                }
            }
        } else {
            endSession(gameID)
        }
    }

    /// Commands like `open -a X && sleep 5` run as children of the shell, so they need signalling too.
    private static func signalChildren(of pid: pid_t, signal: Int32) {
        let pkill = Process()
        pkill.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        pkill.arguments = ["-\(signal)", "-P", String(pid)]
        pkill.standardOutput = FileHandle.nullDevice
        pkill.standardError = FileHandle.nullDevice
        try? pkill.run()
        pkill.waitUntilExit()
    }

    /// Runs a command once with a sample file so the platform editor can test it.
    func test(command template: String, file: URL?, title: String, value: String? = nil) {
        let game = LibraryGame(
            id: "test::\(UUID().uuidString)",
            platformID: "test",
            title: title,
            items: [],
            isAvailable: true,
            userData: GameUserData()
        )
        runShellCommand(LaunchCommandBuilder.build(template: template, file: file, title: title, value: value), game: game)
    }

    private func runShellCommand(_ command: String, game: LibraryGame) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        // A login shell picks up Homebrew and other PATH entries from the user's profile.
        process.arguments = ["-l", "-c", command]
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser

        let logHandle = Self.openLog(header: "\(Date()) — \(game.displayTitle)\n$ \(command)")
        if let logHandle {
            process.standardOutput = logHandle
            process.standardError = logHandle
        } else {
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
        }

        let gameID = game.id
        let title = game.displayTitle
        process.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            try? logHandle?.close()
            Task { @MainActor in
                self?.processEnded(gameID: gameID, title: title, status: status)
            }
        }

        do {
            try process.run()
            sessions[gameID] = Session(gameID: gameID, startedAt: Date(), process: process, application: nil)
        } catch {
            try? logHandle?.close()
            fail("Launch failed", error.localizedDescription)
        }
    }

    private func launchApplication(game: LibraryGame, item: LibraryItem) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let gameID = game.id
        let startedAt = Date()
        sessions[gameID] = Session(gameID: gameID, startedAt: startedAt, process: nil, application: nil)

        NSWorkspace.shared.openApplication(at: item.url, configuration: configuration) { [weak self] application, error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.sessions[gameID] = nil
                    self.fail("Couldn't open \(game.displayTitle)", error.localizedDescription)
                } else if let application {
                    self.sessions[gameID] = Session(gameID: gameID, startedAt: startedAt, process: nil, application: application)
                }
            }
        }
    }

    private func applicationTerminated(pid: pid_t) {
        guard let session = sessions.values.first(where: { $0.application?.processIdentifier == pid }) else { return }
        endSession(session.gameID)
    }

    private func processEnded(gameID: String, title: String, status: Int32) {
        let duration = sessions[gameID].map { Date().timeIntervalSince($0.startedAt) } ?? 0
        endSession(gameID)
        // A quick non-zero exit usually means a bad path or emulator error rather than the player quitting.
        if status != 0, status != 15, duration < 8 {
            fail("\(title) exited with code \(status)", Self.logTail())
        }
    }

    private func endSession(_ gameID: String) {
        guard let session = sessions.removeValue(forKey: gameID) else { return }
        guard !gameID.hasPrefix("test::") else { return }
        onPanelSessionEnded?(gameID)
        onSessionEnded?(gameID, Date().timeIntervalSince(session.startedAt))
    }

    private func fail(_ title: String, _ message: String) {
        lastFailure = LaunchFailure(title: title, message: message)
    }

    private func writePlaylist(for game: LibraryGame) throws -> URL {
        var seenDiscs = Set<Int>()
        let discPaths = game.discs.filter { seenDiscs.insert($0.discNumber ?? 0).inserted }.map(\.path)
        let url = AppPaths.playlists.appendingPathComponent("\(Slug.make(game.id)).m3u")
        try FileManager.default.createDirectory(at: AppPaths.playlists, withIntermediateDirectories: true)
        try (discPaths.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private static func openLog(header: String) -> FileHandle? {
        let url = AppPaths.launchLog
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: AppPaths.logs, withIntermediateDirectories: true)
        if !fileManager.fileExists(atPath: url.path) {
            fileManager.createFile(atPath: url.path, contents: nil)
        }
        // Keep the log from growing forever.
        if let size = try? fileManager.attributesOfItem(atPath: url.path)[.size] as? Int, size > 2_000_000 {
            try? Data().write(to: url)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return nil }
        handle.seekToEndOfFile()
        handle.write(Data("\n\n=== \(header)\n".utf8))
        return handle
    }

    static func logTail(lines: Int = 12) -> String {
        guard let text = try? String(contentsOf: AppPaths.launchLog, encoding: .utf8) else {
            return "No output was captured."
        }
        let tail = text.split(separator: "\n", omittingEmptySubsequences: false).suffix(lines).joined(separator: "\n").trimmed
        return tail.isEmpty ? "No output was captured." : tail
    }
}
