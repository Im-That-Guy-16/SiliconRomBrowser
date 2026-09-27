import AppKit
import Combine
import GameController
import SwiftUI

/// Quits the running game when the controller holds Create + Options (View + Menu on Xbox pads), or the home button,
/// for a moment. Works whichever app is in front, because many emulators have no controller shortcut of their own.
@MainActor
final class GameQuitShortcut: ObservableObject {
    static let shared = GameQuitShortcut()
    static let holdDuration: TimeInterval = 1.5

    /// How far through the hold the player is, 0…1.
    @Published private(set) var progress: Double = 0
    @Published private(set) var isQuitting = false

    private weak var launcher: GameLauncher?
    private var sessionsObserver: AnyCancellable?
    private var timer: Timer?
    private var heldSince: Date?
    private var hud: QuitHUDWindow?

    func install(launcher: GameLauncher) {
        guard self.launcher == nil else { return }
        self.launcher = launcher
        // Controller input keeps arriving while an emulator is in front; ConsoleInput ignores it unless we're active.
        GCController.shouldMonitorBackgroundEvents = true
        sessionsObserver = launcher.$sessions.sink { [weak self] sessions in
            // Delivered before the value changes, so look at the new value directly.
            MainActor.assumeIsolated {
                sessions.isEmpty ? self?.stopWatching() : self?.startWatching()
            }
        }
    }

    /// Create + Options together, or home on its own.
    nonisolated static func isComboHeld(options: Bool, menu: Bool, home: Bool) -> Bool {
        (options && menu) || home
    }

    static func isComboHeld(on pad: GCExtendedGamepad) -> Bool {
        isComboHeld(options: pad.buttonOptions?.isPressed ?? false, menu: pad.buttonMenu.isPressed, home: pad.buttonHome?.isPressed ?? false)
    }

    private func startWatching() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopWatching() {
        timer?.invalidate()
        timer = nil
        heldSince = nil
        isQuitting = false
        setProgress(0)
    }

    private func tick() {
        guard let launcher, !launcher.sessions.isEmpty, !isQuitting else { return }
        let held = GCController.controllers().contains { controller in
            controller.extendedGamepad.map(Self.isComboHeld(on:)) ?? false
        }
        guard held else {
            heldSince = nil
            setProgress(0)
            return
        }
        let since = heldSince ?? Date()
        heldSince = since
        let value = min(1, Date().timeIntervalSince(since) / Self.holdDuration)
        setProgress(value)
        if value >= 1 {
            quit()
        }
    }

    private func quit() {
        guard let launcher else { return }
        isQuitting = true
        ControllerWatcher.log("controller quit shortcut: stopping \(launcher.sessions.keys.joined(separator: ", "))")
        for gameID in launcher.sessions.keys {
            // Emulators that ignore a polite quit are force-quit sooner than usual; the player asked twice already.
            launcher.stop(gameID, forceAfter: .seconds(2))
        }
        // Leave "Quitting" up briefly, then reset for the next game.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            self?.isQuitting = false
            self?.heldSince = nil
            self?.setProgress(0)
        }
    }

    private func setProgress(_ value: Double) {
        guard value != progress else { return }
        progress = value
        if value > 0.04 || isQuitting {
            showHUD()
        } else {
            hud?.orderOut(nil)
        }
    }

    private func showHUD() {
        if hud == nil {
            hud = QuitHUDWindow(shortcut: self)
        }
        hud?.show()
    }
}

/// A small click-through pill at the top of the screen showing the hold-to-quit progress, above any game.
final class QuitHUDWindow: NSPanel {
    init(shortcut: GameQuitShortcut) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 320, height: 64), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)) + 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        contentView = NSHostingView(rootView: QuitHUDView().environmentObject(shortcut))
    }

    func show() {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        if let frame = screen?.frame {
            setFrameOrigin(NSPoint(x: frame.midX - self.frame.width / 2, y: frame.maxY - self.frame.height - 36))
        }
        orderFrontRegardless()
    }
}

private struct QuitHUDView: View {
    @EnvironmentObject private var shortcut: GameQuitShortcut

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.18), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: shortcut.isQuitting ? 1 : shortcut.progress)
                    .stroke(ConsoleTheme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: "power")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 30, height: 30)
            Text(shortcut.isQuitting ? "QUITTING GAME" : "HOLD TO QUIT GAME")
                .font(ConsoleTheme.label(15))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.82), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14)))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
