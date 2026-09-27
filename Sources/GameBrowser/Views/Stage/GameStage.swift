import AppKit
import SwiftUI

/// Where everything sits on the stage, in the stage window's own top-left based points.
struct StageLayout: Equatable {
    let size: CGSize
    let aspectRatio: CGFloat
    /// A bezel PNG's transparent window, when the platform uses one; the panel then goes exactly there.
    var bezelOpening: CGRect? = nil

    var stripHeight: CGFloat {
        if let bezelOpening { return max(0, bezelOpening.minY) }
        return max(96, size.height * 0.14)
    }
    var sideMargin: CGFloat { max(32, size.width * 0.045) }
    var bottomMargin: CGFloat { max(28, size.height * 0.055) }
    var cornerRadius: CGFloat { bezelOpening == nil ? min(26, panel.height * 0.035) : 0 }
    /// Whether there's room above the panel for the logos and status. A bezel whose window runs nearly to the top
    /// leaves none, and the logos stay hidden.
    var showsStrip: Bool { stripHeight >= 64 }

    /// The biggest rectangle of the game's shape below the strip, centred left to right.
    var panel: CGRect {
        if let bezelOpening { return bezelOpening }
        let area = CGRect(x: sideMargin, y: stripHeight, width: size.width - sideMargin * 2, height: size.height - stripHeight - bottomMargin)
        return Self.fit(aspectRatio: aspectRatio, in: area)
    }

    static func fit(aspectRatio: CGFloat, in area: CGRect) -> CGRect {
        guard area.width > 0, area.height > 0, aspectRatio > 0 else { return .zero }
        var width = area.width
        var height = width / aspectRatio
        if height > area.height {
            height = area.height
            width = height * aspectRatio
        }
        return CGRect(x: area.midX - width / 2, y: area.minY, width: width, height: height)
    }

    /// The strip above the panel. At least wide enough for both logos and the status, so a narrow panel (like the
    /// DS's tall one) doesn't squeeze them; centred over the panel and kept inside the screen margins.
    var strip: CGRect {
        if bezelOpening != nil {
            return CGRect(x: sideMargin, y: 0, width: size.width - sideMargin * 2, height: stripHeight)
        }
        let width = min(max(panel.width, 1100), size.width - sideMargin * 2)
        let x = min(max(panel.midX - width / 2, sideMargin), size.width - sideMargin - width)
        return CGRect(x: x, y: 0, width: width, height: stripHeight)
    }

    /// Gap between the platform logo, the divider and the game logo.
    var stripSpacing: CGFloat { max(18, stripHeight * 0.2) }

    /// The platform logo's box at the start of the strip, for an image with `aspect` (width ÷ height).
    func platformLogoFrame(aspect: CGFloat) -> CGRect {
        let size = ArtworkLayout.fit(aspect: aspect, maxWidth: min(strip.width * 0.3, 320), maxHeight: stripHeight * 0.46)
        return CGRect(x: strip.minX, y: (stripHeight - size.height) / 2 + 4, width: size.width, height: size.height)
    }

    /// Scale and top-left point for a game logo box of `source` size when it sits in the strip, after the platform logo.
    func stripPlacement(for source: CGSize, after platformLogo: CGRect) -> (scale: CGFloat, origin: CGPoint) {
        let left = platformLogo.maxX + stripSpacing * 2
        let maxHeight = stripHeight * 0.64
        // Leaves room for the status text and the Quit Game button at the end of the strip.
        let maxWidth = max(strip.maxX - 560 - left, 180)
        let scale = min(maxHeight / max(source.height, 1), maxWidth / max(source.width, 1), 1.5)
        let height = source.height * scale
        return (scale, CGPoint(x: left, y: (stripHeight - height) / 2 + 4))
    }
}

/// The big screen launch sequence: the screen fades to black around the game's logo, the logo flies into a strip at
/// the top, a glowing border draws the game panel, and the emulator's window is pinned behind the panel's opening.
/// Quitting the game plays it backwards.
@MainActor
final class GameStage: ObservableObject {
    static let shared = GameStage()
    static let enabledKey = "playGamesInBigScreenPanel"

    // Animation state read by `GameStageView`.
    @Published var blackout = 0.0
    @Published var logoInStrip = false
    @Published var borderProgress: CGFloat = 0
    @Published var detailsVisible = false
    @Published var holeOpen = false
    @Published var platformLogoVisible = false
    /// The neon INSERT COIN text: shown during the intro, lit or dark as it flashes.
    @Published var coinVisible = false
    @Published var coinLit = false
    @Published var status = ""
    @Published private(set) var bezel = BezelColors(hex: nil)
    /// The platform's bezel PNG, fading in instead of the drawn neon frame.
    @Published private(set) var bezelArtwork: BezelArtwork?
    @Published private(set) var bezelFrame: CGRect = .zero
    @Published var bezelVisible = false
    @Published private(set) var platformLogoURL: URL?
    @Published private(set) var platformLogoFrame = CGRect(x: 0, y: 0, width: 160, height: 60)
    @Published private(set) var layout = StageLayout(size: CGSize(width: 1920, height: 1080), aspectRatio: 4 / 3)
    @Published private(set) var game: LibraryGame?
    @Published private(set) var platform: Platform?
    /// The logo's box on the game screen when Play was pressed, in stage coordinates.
    @Published private(set) var logoSource = CGRect(x: 0, y: 0, width: 520, height: 170)

    private weak var store: LibraryStore?
    private var window: StageWindow?
    /// The clickable Quit Game button. The stage itself lets every click through, so this is its own little window.
    private var quitButton: StageQuitButtonPanel?
    private var timeline: Task<Void, Never>?
    private var placement: Task<Void, Never>?
    private var introFinished = false
    private var windowPlaced = false
    private var emulatorPID: pid_t?
    private var reportedLogo: (gameID: String, frame: CGRect)?
    private var activationObserver: NSObjectProtocol?
    private var otherAppObserver: NSObjectProtocol?

    var isPresenting: Bool { window != nil }

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    func install(store: LibraryStore) {
        guard self.store == nil else { return }
        self.store = store
        store.presentLaunch = { [weak self] game, item, platform in
            self?.present(game: game, item: item, platform: platform) ?? false
        }
        store.launcher.onPanelSessionEnded = { [weak self] gameID in
            self?.sessionEnded(gameID: gameID)
        }
        // Clicking back into Game Browser mid-game would cover the panel; hand focus straight back to the game.
        activationObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.holeOpen, let pid = self.emulatorPID else { return }
                ExternalWindow.activate(pid: pid)
            }
        }
        // Switching to another app mid-game steps the stage aside so that app isn't framed inside the panel;
        // bringing the game back to the front restores it.
        otherAppObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
            let pid = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                self?.applicationActivated(pid: pid)
            }
        }
    }

    private func applicationActivated(pid: pid_t?) {
        guard let window, holeOpen, let emulatorPID, let pid else { return }
        // When the game quits, macOS briefly activates another app before the launcher notices; don't hide for that.
        if NSRunningApplication(processIdentifier: emulatorPID)?.isTerminated ?? true {
            return
        }
        if pid == emulatorPID || pid == getpid() {
            setStageVisible(true, window: window)
        } else {
            setStageVisible(false, window: window)
        }
    }

    private func setStageVisible(_ visible: Bool, window: NSWindow) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            window.animator().alphaValue = visible ? 1 : 0
            quitButton?.animator().alphaValue = visible ? 1 : 0
        }
    }

    /// Size of the Quit Game button at the right-hand end of the strip.
    static let quitButtonSize = CGSize(width: 150, height: 44)

    private func showQuitButton(screen: NSScreen) {
        guard window != nil else { return }
        let strip = layout.strip
        let size = Self.quitButtonSize
        // Stage coordinates are top-left based; AppKit windows are bottom-left based.
        // In the strip when there is one; otherwise tucked into the top-right corner, over the bezel art.
        let centerY = layout.showsStrip ? strip.height / 2 + 4 : 28 + size.height / 2
        let origin = NSPoint(
            x: screen.frame.minX + strip.maxX - size.width,
            y: screen.frame.maxY - centerY - size.height / 2
        )
        let panel = quitButton ?? StageQuitButtonPanel(size: size, stage: self)
        panel.setFrameOrigin(origin)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.4
            panel.animator().alphaValue = 1
        }
        quitButton = panel
    }

    private func hideQuitButton() {
        quitButton?.orderOut(nil)
        quitButton = nil
    }

    /// Stops the game in the panel; the ending animation follows when it has quit.
    func quitCurrentGame() {
        guard let game, let store, store.launcher.isRunning(game.id) else { return }
        status = "Quitting"
        store.launcher.stop(game.id, forceAfter: .seconds(2))
    }

    /// The game screen reports where its logo is drawn, in window coordinates.
    func reportLogoFrame(_ frame: CGRect, gameID: String) {
        reportedLogo = (gameID, frame)
    }

    // MARK: - Starting

    private func present(game: LibraryGame, item: LibraryItem?, platform: Platform) -> Bool {
        guard Self.isEnabled, BigScreenMode.shared.isActive, platform.kind != .macApps, platform.playsInPanel, window == nil,
              let store, let mainWindow = BigScreenMode.mainWindow, let screen = mainWindow.screen ?? NSScreen.main
        else {
            return false
        }
        guard ExternalWindow.isTrusted else {
            // Ask once; until it's granted, games launch the normal way.
            ExternalWindow.requestTrust()
            ControllerWatcher.log("panel launch skipped: Accessibility not granted")
            return false
        }

        layout = StageLayout(size: screen.frame.size, aspectRatio: platform.panelAspectRatio)
        bezelArtwork = BezelLibrary.file(for: platform, info: store.platformInfo[platform.id]).flatMap(BezelLibrary.load)
        bezelVisible = false
        if let bezelArtwork {
            let placement = BezelLibrary.placement(of: bezelArtwork, on: screen.frame.size)
            bezelFrame = placement.image
            layout = StageLayout(size: screen.frame.size, aspectRatio: platform.panelAspectRatio, bezelOpening: placement.opening)
            ControllerWatcher.log("panel: bezel \(bezelArtwork.url.lastPathComponent) opening \(bezelArtwork.opening)")
        }
        logoSource = sourceLogoFrame(gameID: game.id, window: mainWindow, screen: screen)
        bezel = BezelColors(hex: platform.bezelColorHex)
        platformLogoURL = store.platformLogo(for: platform)?.url
        let aspect = platformLogoURL.flatMap { NSImage(contentsOf: $0) }.flatMap(ArtworkLayout.aspect(of:))
            // Short names in display type are roughly this wide.
            ?? CGFloat(max(platform.shortName.count, 2)) * 0.55
        platformLogoFrame = layout.platformLogoFrame(aspect: aspect)
        platformLogoVisible = false
        coinVisible = false
        coinLit = false
        self.game = game
        self.platform = platform
        blackout = 0
        logoInStrip = false
        borderProgress = 0
        detailsVisible = false
        holeOpen = false
        introFinished = false
        windowPlaced = false
        emulatorPID = nil
        status = "Starting"

        let stageWindow = StageWindow(screen: screen)
        stageWindow.contentView = NSHostingView(rootView: GameStageView().environmentObject(self))
        stageWindow.orderFrontRegardless()
        window = stageWindow

        runIntro(game: game, item: item, platform: platform, screen: screen)
        return true
    }

    private func sourceLogoFrame(gameID: String, window: NSWindow, screen: NSScreen) -> CGRect {
        let fallback = CGRect(x: layout.size.width * 0.08, y: layout.size.height * 0.3, width: 520, height: 170)
        guard let reported = reportedLogo, reported.gameID == gameID, reported.frame.width > 1 else { return fallback }
        // Window content is top-left based; the stage covers the screen.
        let offsetX = window.frame.minX - screen.frame.minX
        let offsetY = screen.frame.maxY - window.frame.maxY
        return reported.frame.offsetBy(dx: offsetX, dy: offsetY)
    }

    /// Dark, logos into the strip, INSERT COIN flashes, then the bezel draws while the game starts behind it.
    private func runIntro(game: LibraryGame, item: LibraryItem?, platform: Platform, screen: NSScreen) {
        timeline?.cancel()
        timeline = Task { @MainActor [weak self] in
            guard let self else { return }
            func pause(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

            withAnimation(.easeInOut(duration: 0.55)) { self.blackout = 1 }
            await pause(420)
            withAnimation(.spring(response: 0.85, dampingFraction: 0.86)) { self.logoInStrip = true }
            await pause(260)
            withAnimation(.easeOut(duration: 0.5)) { self.platformLogoVisible = true }
            await pause(650)

            // INSERT COIN: a neon sign stuttering on, then a few steady flashes.
            self.coinVisible = true
            for (on, off) in [(70, 60), (50, 140), (420, 260), (420, 260), (420, 260), (520, 0)] {
                guard !Task.isCancelled else { return }
                self.coinLit = true
                await pause(on)
                self.coinLit = false
                await pause(off)
            }
            withAnimation(.easeOut(duration: 0.3)) { self.coinVisible = false }

            // Credit accepted: start the game while the bezel draws.
            guard !Task.isCancelled, let store = self.store else { return }
            self.status = "Starting"
            store.launch(game, item: item, platform: platform, windowed: true)
            guard store.launcher.isRunning(game.id) else {
                // The launcher reports the failure; fade the stage away.
                self.dismissKeepingGame()
                return
            }
            self.placeWindow(gameID: game.id, screen: screen)
            if self.bezelArtwork != nil {
                withAnimation(.easeInOut(duration: 1.1)) { self.bezelVisible = true }
                await pause(1100)
            } else {
                withAnimation(.easeInOut(duration: 1.15)) { self.borderProgress = 1 }
                await pause(1150)
            }
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.45)) { self.detailsVisible = true }
            self.showQuitButton(screen: screen)
            self.introFinished = true
            self.openPanelIfReady()
        }
    }

    /// Finds the emulator's window, pins its content area behind the panel opening, and keeps it there.
    private func placeWindow(gameID: String, screen: NSScreen) {
        guard let store, let shellPID = store.launcher.processIdentifier(for: gameID) else { return }
        // Under a bezel the game overlaps its window's edges a little, so no seam shows between art and picture.
        let panel = layout.bezelOpening.map { $0.insetBy(dx: -3, dy: -3) } ?? layout.panel
        // Accessibility uses global coordinates measured from the top of the main display.
        let mainHeight = NSScreen.screens.first?.frame.height ?? screen.frame.maxY
        let content = CGRect(
            x: screen.frame.minX + panel.minX,
            y: mainHeight - screen.frame.maxY + panel.minY,
            width: panel.width,
            height: panel.height
        )

        placement?.cancel()
        placement = Task { @MainActor [weak self] in
            let started = Date()
            var target: CGRect?
            while !Task.isCancelled, store.launcher.isRunning(gameID) {
                let pids = ExternalWindow.processTree(from: shellPID)
                if let found = ExternalWindow.mainWindow(ownedBy: pids) {
                    let insets = Self.windowInsets(forProcess: found.pid)
                    let frame = ExternalWindow.frame(forContent: content, titleBarHeight: insets.top, bottomInset: insets.bottom)
                    if !Self.roughlyEqual(found.bounds, frame) {
                        ExternalWindow.place(pid: found.pid, near: found.bounds, frame: frame)
                    }
                    if target == nil {
                        target = frame
                        ControllerWatcher.log("panel: placed \(found.pid) window \(found.bounds) → \(frame)")
                        self?.emulatorPID = found.pid
                        ExternalWindow.activate(pid: found.pid)
                        // Give the emulator a moment to redraw at its new size before revealing it.
                        try? await Task.sleep(for: .milliseconds(450))
                        self?.windowPlaced = true
                        self?.openPanelIfReady()
                    }
                } else if target == nil, Date().timeIntervalSince(started) > 45 {
                    ControllerWatcher.log("panel: no game window found; showing the game without the panel")
                    self?.dismissKeepingGame()
                    return
                }
                // Check often while the emulator settles (some resize themselves after loading), then relax.
                let interval = Date().timeIntervalSince(started) < 15 ? 150 : 1000
                try? await Task.sleep(for: .milliseconds(interval))
            }
        }
    }

    private func openPanelIfReady() {
        guard introFinished, windowPlaced, !holeOpen, window != nil else { return }
        status = "Now Playing"
        withAnimation(.easeOut(duration: 0.7)) { holeOpen = true }
        // If another app came forward during the intro, step aside now rather than framing that app.
        applicationActivated(pid: NSWorkspace.shared.frontmostApplication?.processIdentifier)
    }

    /// How much of an emulator's window sits above and below its picture: the title bar, plus any status bar.
    static func windowInsets(forProcess pid: pid_t) -> (top: CGFloat, bottom: CGFloat) {
        let name = NSRunningApplication(processIdentifier: pid)?.executableURL?.lastPathComponent ?? ""
        return windowInsets(forExecutable: name)
    }

    static func windowInsets(forExecutable name: String) -> (top: CGFloat, bottom: CGFloat) {
        let standard = NSWindow.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled, .closable, .miniaturizable, .resizable]).height - 100
        let extra = windowFurniture.first { name.lowercased().contains($0.key) }?.value ?? (top: 0, bottom: 0)
        return (standard + extra.top, extra.bottom)
    }

    /// Per-emulator window furniture beyond a standard title bar, measured on macOS 26.
    /// Checked with melonDS, RetroArch, Dolphin, PPSSPP, Flycast and PCSX2; only PCSX2 needs anything.
    static let windowFurniture: [String: (top: CGFloat, bottom: CGFloat)] = [
        "pcsx2": (0, 26), // status bar
    ]

    private static func roughlyEqual(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 2 && abs(a.minY - b.minY) < 2 && abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2
    }

    // MARK: - Ending

    private func sessionEnded(gameID: String) {
        guard gameID == game?.id, let window else { return }
        // Always play the ending on screen, even if the stage had stepped aside for another app.
        window.alphaValue = 1
        placement?.cancel()
        timeline?.cancel()
        emulatorPID = nil
        hideQuitButton()
        timeline = Task { @MainActor [weak self] in
            guard let self else { return }
            // Shut the opening fast: the game window is already gone, so Game Browser would show through.
            withAnimation(.easeIn(duration: 0.12)) {
                self.holeOpen = false
                self.detailsVisible = false
            }
            try? await Task.sleep(for: .milliseconds(300))
            withAnimation(.easeInOut(duration: 0.7)) {
                self.borderProgress = 0
                self.bezelVisible = false
            }
            try? await Task.sleep(for: .milliseconds(520))
            withAnimation(.easeIn(duration: 0.3)) { self.platformLogoVisible = false }
            withAnimation(.spring(response: 0.75, dampingFraction: 0.9)) { self.logoInStrip = false }
            try? await Task.sleep(for: .milliseconds(600))
            withAnimation(.easeInOut(duration: 0.5)) { self.blackout = 0 }
            try? await Task.sleep(for: .milliseconds(520))
            self.close()
        }
    }

    /// If the game window never shows up, don't leave a black screen over it.
    private func dismissKeepingGame() {
        timeline?.cancel()
        withAnimation(.easeInOut(duration: 0.4)) {
            blackout = 0
            platformLogoVisible = false
            logoInStrip = false
            coinVisible = false
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            self?.close()
        }
    }

    private func close() {
        placement?.cancel()
        hideQuitButton()
        window?.orderOut(nil)
        window = nil
        game = nil
        platform = nil
        holeOpen = false
    }
}

/// The Quit Game button's window: clickable, above the stage, and it never takes focus from the game.
final class StageQuitButtonPanel: NSPanel {
    init(size: CGSize, stage: GameStage) {
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = FirstClickHostingView(rootView: StageQuitButton().environmentObject(stage))
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Takes the click that would otherwise only bring the window forward.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct StageQuitButton: View {
    @EnvironmentObject private var stage: GameStage
    @State private var isHovering = false

    var body: some View {
        let bezel = stage.bezel
        Button {
            stage.quitCurrentGame()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .heavy))
                Text("QUIT GAME")
                    .font(ConsoleTheme.label(14))
                    .tracking(1)
            }
            .foregroundStyle(isHovering ? Color.black : bezel.core)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                Capsule().fill(isHovering ? bezel.glow : Color.black.opacity(0.6))
            )
            .overlay(Capsule().strokeBorder(bezel.glow.opacity(0.9), lineWidth: 1.5))
            .shadow(color: bezel.glow.opacity(isHovering ? 0.9 : 0.45), radius: isHovering ? 12 : 6)
            .padding(4)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovering)
        .help("Quit the game and return to Game Browser")
    }
}

/// A click-through window above everything, including the menu bar and Dock, that never takes focus.
final class StageWindow: NSWindow {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)))
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
