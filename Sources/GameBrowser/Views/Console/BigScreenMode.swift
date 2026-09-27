import AppKit
import GameController
import ObjectiveC
import SwiftUI

/// Cinema-style full screen for the TV: the window covers the whole display with no title bar or window buttons, and
/// the menu bar, Dock and cursor are hidden. Unlike macOS full screen there's no separate Space or animation, and
/// hover never slides the menu bar down. Emulators launched from here still take over the screen as normal, because
/// the hidden menu bar and Dock only apply while Game Browser is the active app.
@MainActor
final class BigScreenMode: ObservableObject {
    static let shared = BigScreenMode()

    nonisolated static let onControllerConnectKey = "bigScreenOnControllerConnect"
    /// Launch argument (`-bigScreen YES`) the controller watcher uses when it opens the app.
    nonisolated static let launchArgumentKey = "bigScreen"

    @Published private(set) var isActive = false

    private struct SavedWindow {
        let frame: NSRect
        let styleMask: NSWindow.StyleMask
        let titleVisibility: NSWindow.TitleVisibility
        let titlebarAppearsTransparent: Bool
        let isMovable: Bool
        let collectionBehavior: NSWindow.CollectionBehavior
    }

    private weak var window: NSWindow?
    private var saved: SavedWindow?
    private var observers: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.fitToScreen() }
        })
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isActive else { return }
                // Coming back from a game: cover the screen again and get the cursor out of the way.
                self.fitToScreen()
                NSCursor.setHiddenUntilMouseMoves(true)
            }
        })
    }

    static var mainWindow: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.canBecomeMain && !($0 is NSPanel) }
    }

    func toggle() {
        isActive ? exit() : enter()
    }

    func enter(window requested: NSWindow? = nil) {
        guard let window = requested ?? Self.mainWindow else { return }
        // Big screen only makes sense for the console view.
        UserDefaults.standard.set(InterfaceStyle.console.rawValue, forKey: "interfaceStyle")

        if window.styleMask.contains(.fullScreen) {
            // Leave macOS full screen first; enter once the window is back on the desktop.
            var token: NSObjectProtocol?
            token = NotificationCenter.default.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                if let token { NotificationCenter.default.removeObserver(token) }
                MainActor.assumeIsolated { self?.enter(window: window) }
            }
            window.toggleFullScreen(nil)
            return
        }

        if !isActive {
            saved = SavedWindow(
                frame: window.frame,
                styleMask: window.styleMask,
                titleVisibility: window.titleVisibility,
                titlebarAppearsTransparent: window.titlebarAppearsTransparent,
                isMovable: window.isMovable,
                collectionBehavior: window.collectionBehavior
            )
        }
        self.window = window
        isActive = true
        Self.allowFocusWhileBorderless(windowClass: type(of: window))
        Self.borderlessWindow = window

        NSApp.setActivationPolicy(.regular)
        // Borderless: no rounded corners, frame or title bar area, and the window may cover the menu bar region.
        window.styleMask = [.borderless, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovable = false
        window.collectionBehavior.insert(.fullScreenNone)
        setWindowButtonsHidden(true, in: window)
        NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        fitToScreen()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NSCursor.setHiddenUntilMouseMoves(true)
    }

    /// For the development input log.
    var debugDescription: String {
        guard let window = window ?? Self.mainWindow else { return "no-window" }
        return "windows=\(NSApp.windows.filter(\.isVisible).count) active=\(isActive) key=\(window.isKeyWindow) canKey=\(window.canBecomeKey) frame=\(Int(window.frame.width))x\(Int(window.frame.height))@\(Int(window.frame.minY)) screen=\(Int(window.screen?.frame.width ?? 0))x\(Int(window.screen?.frame.height ?? 0))"
    }

    func exit() {
        guard isActive else { return }
        isActive = false
        Self.borderlessWindow = nil
        NSApp.presentationOptions = []
        guard let window, let saved else { return }
        setWindowButtonsHidden(false, in: window)
        window.styleMask = saved.styleMask
        window.titleVisibility = saved.titleVisibility
        window.titlebarAppearsTransparent = saved.titlebarAppearsTransparent
        window.isMovable = saved.isMovable
        window.collectionBehavior = saved.collectionBehavior
        window.setFrame(saved.frame, display: true, animate: false)
        self.saved = nil
    }

    /// Hides the pointer again after controller input, so it never sits over the artwork.
    func noteControllerInput() {
        if isActive {
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }

    private func fitToScreen() {
        guard isActive, let window, let screen = window.screen ?? NSScreen.main else { return }
        if window.frame != screen.frame {
            window.setFrame(screen.frame, display: true, animate: false)
        }
    }

    private func setWindowButtonsHidden(_ hidden: Bool, in window: NSWindow) {
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(type)?.isHidden = hidden
        }
    }

    /// The window currently in big screen. Read from the focus override, which AppKit calls on the main thread.
    nonisolated(unsafe) private static weak var borderlessWindow: NSWindow?
    nonisolated(unsafe) private static var patchedClasses = Set<ObjectIdentifier>()

    /// Borderless windows normally refuse key and main status, which would stop the keyboard (and focus after a game)
    /// working. SwiftUI owns the window class, so teach that class to accept focus while one of its windows is in big
    /// screen; every other window keeps its normal behaviour.
    private static func allowFocusWhileBorderless(windowClass: AnyClass) {
        guard patchedClasses.insert(ObjectIdentifier(windowClass)).inserted else { return }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
        for selector in [#selector(getter: NSWindow.canBecomeKey), #selector(getter: NSWindow.canBecomeMain)] {
            guard let inherited = class_getInstanceMethod(windowClass, selector) else { continue }
            let original = unsafeBitCast(method_getImplementation(inherited), to: Getter.self)
            let block: @convention(block) (AnyObject) -> Bool = { object in
                if let window = object as? NSWindow, window === borderlessWindow {
                    return true
                }
                return original(object, selector)
            }
            let implementation = imp_implementationWithBlock(block)
            // Add an override on this class only; if it already has its own, replace that one.
            if !class_addMethod(windowClass, selector, implementation, method_getTypeEncoding(inherited)) {
                method_setImplementation(inherited, implementation)
            }
        }
    }

    /// Decides whether a newly connected controller should switch on big screen.
    static func shouldEnterOnControllerConnect(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: onControllerConnectKey) as? Bool ?? true
    }

}
