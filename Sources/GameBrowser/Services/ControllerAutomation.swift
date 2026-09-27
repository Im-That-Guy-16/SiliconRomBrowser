import AppKit
import Foundation
import GameController
import IOBluetooth

/// Preferences for opening Game Browser when a controller connects and disconnecting controllers on quit.
/// Kept in UserDefaults so the background watcher (the same app, started by launchd) reads the same values.
enum ControllerAutomationPreferences {
    static let openOnConnectKey = "openOnControllerConnect"
    static let disconnectOnQuitKey = "disconnectControllersOnQuit"
}

/// Recognises game controllers among Bluetooth devices and disconnects them.
enum BluetoothControllers {
    /// Bluetooth "peripheral" major device class.
    static let peripheralMajorClass: UInt32 = 0x05

    /// Peripheral minor classes use the low four bits for the device type: 1 is a joystick, 2 a gamepad.
    /// Names catch controllers that advertise a generic class.
    static func isGameController(majorClass: UInt32, minorClass: UInt32, name: String?) -> Bool {
        if majorClass == peripheralMajorClass {
            let type = minorClass & 0x0F
            if type == 0x01 || type == 0x02 {
                return true
            }
        }
        let lowered = (name ?? "").lowercased()
        return ["dualsense", "dualshock", "wireless controller", "xbox", "pro controller", "gamepad", "joy-con", "8bitdo"]
            .contains { lowered.contains($0) }
    }

    static func isGameController(_ device: IOBluetoothDevice) -> Bool {
        isGameController(majorClass: UInt32(device.deviceClassMajor), minorClass: UInt32(device.deviceClassMinor), name: device.name)
    }

    static func connected() -> [IOBluetoothDevice] {
        let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        return paired.filter { $0.isConnected() && isGameController($0) }
    }

    /// Closes the Bluetooth connection to every connected controller. A DualSense turns itself off when this happens.
    @discardableResult
    static func disconnectAll() -> [String] {
        var names: [String] = []
        for device in connected() {
            let result = device.closeConnection()
            ControllerWatcher.log("disconnect \(device.name ?? device.addressString ?? "?") result=\(result)")
            if result == kIOReturnSuccess {
                names.append(device.name ?? "Controller")
            }
        }
        return names
    }
}

/// Runs in the background (started by a login agent) and opens Game Browser when a controller connects.
final class ControllerWatcher: NSObject {
    static let argument = "--controller-watcher"

    /// Controllers already connected when the watcher starts shouldn't open the app, e.g. at login.
    private let startedAt = Date()
    private let startupGrace: TimeInterval = 5
    private var lastOpened = Date.distantPast
    private var bluetoothNotification: IOBluetoothUserNotification?

    static func run() -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let watcher = ControllerWatcher()
        watcher.start()
        withExtendedLifetime(watcher) {
            app.run()
        }
        exit(0)
    }

    private func start() {
        Self.log("watcher started (pid \(getpid()))")
        bluetoothNotification = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(bluetoothDeviceConnected(_:device:)))
        // Covers USB controllers and anything the Bluetooth notification misses.
        GCController.shouldMonitorBackgroundEvents = true
        NotificationCenter.default.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] notification in
            let name = (notification.object as? GCController)?.vendorName
            self?.controllerConnected(source: "GameController", name: name)
        }
        GCController.startWirelessControllerDiscovery {}

        // Development hook: `GAMEBROWSER_WATCHER_SIMULATE_CONNECT=<seconds>` fakes a controller connecting.
        if let delay = ProcessInfo.processInfo.environment["GAMEBROWSER_WATCHER_SIMULATE_CONNECT"].flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.controllerConnected(source: "Simulated", name: "Test Controller")
            }
        }
    }

    @objc private func bluetoothDeviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard BluetoothControllers.isGameController(device) else { return }
        controllerConnected(source: "Bluetooth", name: device.name)
    }

    private func controllerConnected(source: String, name: String?) {
        let now = Date()
        guard now.timeIntervalSince(startedAt) > startupGrace else {
            Self.log("ignored \(source) \(name ?? "?") during startup")
            return
        }
        guard UserDefaults.standard.bool(forKey: ControllerAutomationPreferences.openOnConnectKey) else { return }
        // Both notifications usually fire for one connection.
        guard now.timeIntervalSince(lastOpened) > 10 else { return }
        lastOpened = now

        if let running = Self.runningGameBrowser() {
            Self.log("\(source) \(name ?? "?") connected; Game Browser already running")
            running.activate()
            return
        }
        Self.log("\(source) \(name ?? "?") connected; opening Game Browser")
        let configuration = NSWorkspace.OpenConfiguration()
        // The watcher is itself an instance of this bundle, so ask for a real new instance.
        configuration.createsNewApplicationInstance = true
        configuration.activates = true
        configuration.arguments = ["-\(BigScreenMode.launchArgumentKey)", "YES"]
        if let dataDirectory = ProcessInfo.processInfo.environment["GAMEBROWSER_DATA_DIR"] {
            configuration.environment = ["GAMEBROWSER_DATA_DIR": dataDirectory]
        }
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            if let error {
                Self.log("open failed: \(error.localizedDescription)")
            }
        }
    }

    /// Another Game Browser process that isn't a watcher.
    static func runningGameBrowser() -> NSRunningApplication? {
        guard let identifier = Bundle.main.bundleIdentifier else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first {
            $0.processIdentifier != getpid() && $0.activationPolicy == .regular
        }
    }

    static func log(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        let url = AppPaths.controllerLog
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}

/// Installs or removes the login agent that keeps the controller watcher running.
enum ControllerWatcherAgent {
    static var label: String { "\(Bundle.main.bundleIdentifier ?? "com.itsyourguy.GameBrowser").controller-watcher" }

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static func plist(label: String, executable: String) -> [String: Any] {
        [
            "Label": label,
            "ProgramArguments": [executable, ControllerWatcher.argument],
            "RunAtLoad": true,
            "KeepAlive": true,
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua",
        ]
    }

    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    /// The executable the installed agent runs, if any.
    static var installedExecutable: String? {
        guard let data = try? Data(contentsOf: plistURL),
              let dictionary = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let arguments = dictionary["ProgramArguments"] as? [String]
        else {
            return nil
        }
        return arguments.first
    }

    /// Only a real app bundle can be relaunched by the watcher.
    static var currentExecutable: String? {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        return Bundle.main.executableURL?.path
    }

    /// Makes the agent match the preference: installed and pointing at this copy of the app, or removed.
    static func sync(enabled: Bool) {
        // Only the real app manages the agent. Development runs (`swift run`, a data folder override, tests) have
        // their own preferences and would otherwise remove the agent the installed app set up.
        guard !AppPaths.isRunningTests,
              ProcessInfo.processInfo.environment["GAMEBROWSER_DATA_DIR"] == nil,
              let executable = currentExecutable
        else {
            return
        }
        if enabled {
            if installedExecutable != executable {
                install(executable: executable)
            }
        } else if isInstalled {
            uninstall()
        }
    }

    static func install(executable: String) {
        if isInstalled {
            uninstall()
        }
        do {
            try FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: plist(label: label, executable: executable), format: .xml, options: 0)
            try data.write(to: plistURL, options: .atomic)
            launchctl(["bootstrap", "gui/\(getuid())", plistURL.path])
            ControllerWatcher.log("agent installed for \(executable)")
        } catch {
            ControllerWatcher.log("agent install failed: \(error.localizedDescription)")
        }
    }

    static func uninstall() {
        launchctl(["bootout", "gui/\(getuid())/\(label)"])
        try? FileManager.default.removeItem(at: plistURL)
        ControllerWatcher.log("agent removed")
    }

    private static func launchctl(_ arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }
}
