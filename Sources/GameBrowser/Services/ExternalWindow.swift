import AppKit
import ApplicationServices
import Darwin

/// Finds a launched emulator's window and pins it to a rectangle on screen, using the Accessibility API.
/// Coordinates are global and top-left based, as used by both Core Graphics window lists and Accessibility.
enum ExternalWindow {
    struct Found: Equatable {
        let pid: pid_t
        let windowID: CGWindowID
        let bounds: CGRect
    }

    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// Shows the system prompt that sends the user to Privacy & Security → Accessibility.
    @discardableResult
    static func requestTrust() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// The process and everything it started: games run as `zsh -c`, which may exec the emulator or start it as a child.
    static func processTree(from root: pid_t) -> Set<pid_t> {
        var result: Set<pid_t> = [root]
        var queue = [root]
        while let pid = queue.popLast() {
            var buffer = [pid_t](repeating: 0, count: 128)
            let count = proc_listchildpids(pid, &buffer, Int32(buffer.count * MemoryLayout<pid_t>.size))
            guard count > 0 else { continue }
            for child in buffer.prefix(Int(count)) where child > 0 && result.insert(child).inserted {
                queue.append(child)
            }
        }
        return result
    }

    /// The largest ordinary on-screen window belonging to any of the processes.
    static func mainWindow(ownedBy pids: Set<pid_t>, minimumSize: CGSize = CGSize(width: 160, height: 120)) -> Found? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        var best: Found?
        for info in list {
            guard let owner = info[kCGWindowOwnerPID as String] as? pid_t, pids.contains(owner),
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let boundsDictionary = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDictionary),
                  bounds.width >= minimumSize.width, bounds.height >= minimumSize.height,
                  let number = info[kCGWindowNumber as String] as? CGWindowID
            else {
                continue
            }
            if best == nil || bounds.width * bounds.height > best!.bounds.width * best!.bounds.height {
                best = Found(pid: owner, windowID: number, bounds: bounds)
            }
        }
        return best
    }

    /// The frame a titled window needs so its content area lands exactly on `content`.
    /// `bottomInset` hides window furniture below the picture, like a status bar, under the panel's lower edge.
    static func frame(forContent content: CGRect, titleBarHeight: CGFloat, bottomInset: CGFloat = 0) -> CGRect {
        CGRect(x: content.minX, y: content.minY - titleBarHeight, width: content.width, height: content.height + titleBarHeight + bottomInset)
    }

    /// Moves and resizes the app's window closest to `near`. Returns the frame the window ended up with.
    @discardableResult
    static func place(pid: pid_t, near: CGRect, frame target: CGRect) -> CGRect? {
        guard let window = axWindow(pid: pid, near: near) else { return nil }
        // Size, then position, then size again: some apps clamp the size to the screen they're currently on.
        setSize(target.size, of: window)
        setPosition(target.origin, of: window)
        setSize(target.size, of: window)
        return frame(of: window)
    }

    static func currentFrame(pid: pid_t, near: CGRect) -> CGRect? {
        axWindow(pid: pid, near: near).flatMap(frame(of:))
    }

    /// Brings the app forward. macOS only lets the active app hand over focus, so yield it first.
    @MainActor
    static func activate(pid: pid_t) {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        NSApp.yieldActivation(to: app)
        app.activate()
    }

    // MARK: - Accessibility helpers

    private static func axWindow(pid: pid_t, near: CGRect) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement], !windows.isEmpty
        else {
            return nil
        }
        // The window whose frame is nearest the one Core Graphics reported (or, once placed, the target).
        return windows.min { lhs, rhs in
            distance(frame(of: lhs), near) < distance(frame(of: rhs), near)
        }
    }

    private static func distance(_ frame: CGRect?, _ target: CGRect) -> CGFloat {
        guard let frame else { return .greatestFiniteMagnitude }
        return abs(frame.minX - target.minX) + abs(frame.minY - target.minY) + abs(frame.width - target.width) + abs(frame.height - target.height)
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionValue, let sizeValue
        else {
            return nil
        }
        var point = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(positionValue as! AXValue, .cgPoint, &point)
        AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }

    private static func setPosition(_ point: CGPoint, of window: AXUIElement) {
        var point = point
        if let value = AXValueCreate(.cgPoint, &point) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        }
    }

    private static func setSize(_ size: CGSize, of window: AXUIElement) {
        var size = size
        if let value = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value)
        }
    }
}
