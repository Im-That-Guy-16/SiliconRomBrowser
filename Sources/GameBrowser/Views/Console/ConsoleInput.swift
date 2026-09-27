import AppKit
import Combine
import GameController
import SwiftUI

enum ConsoleAction: Hashable {
    case up
    case down
    case left
    case right
    case pageUp
    case pageDown
    case previousLetter
    case nextLetter
    case select
    case back
    case favorite
    case details
    case menu
    case random
    case toggleFullScreen
}

/// Turns game controller input (DualSense, Xbox, Switch Pro, MFi) into console actions.
/// Keyboard input is mapped by `consoleKeyboard` and sent through `send`.
@MainActor
final class ConsoleInput: ObservableObject {
    let actions = PassthroughSubject<ConsoleAction, Never>()
    /// Actions the root screen didn't use (no menu or sheet open, and the game list is showing).
    /// Routing through one place stops a single ○ press from both closing a menu and leaving the list.
    let gameListActions = PassthroughSubject<ConsoleAction, Never>()
    @Published private(set) var controllerName: String?
    @Published private(set) var isDualSense = false
    /// SF Symbol for each action's button on the connected controller, e.g. ✕ for select on a DualSense.
    @Published private(set) var buttonSymbols: [ConsoleAction: String] = [:]
    /// Shown briefly when a controller connects or disconnects.
    @Published private(set) var connectionMessage: String?

    private var repeatTask: Task<Void, Never>?
    private var heldDirection: ConsoleAction?
    private var messageTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
            guard let controller = note.object as? GCController else { return }
            MainActor.assumeIsolated {
                self?.configure(controller)
                self?.flash("\(controller.vendorName ?? "Controller") connected")
            }
        })
        observers.append(center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] note in
            let name = (note.object as? GCController)?.vendorName ?? "Controller"
            MainActor.assumeIsolated {
                self?.stopRepeat()
                if let next = GCController.controllers().first {
                    self?.configure(next)
                } else {
                    self?.controllerName = nil
                    self?.isDualSense = false
                    self?.buttonSymbols = [:]
                    self?.buttonNames = [:]
                }
                self?.flash("\(name) disconnected")
            }
        })
        GCController.controllers().forEach(configure)
    }

    func send(_ action: ConsoleAction) {
        actions.send(action)
    }

    func symbol(for action: ConsoleAction) -> String? {
        buttonSymbols[action]
    }

    private func flash(_ message: String) {
        connectionMessage = message
        messageTask?.cancel()
        messageTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.connectionMessage = nil
        }
    }

    /// Wires a controller's buttons to console actions. Internal so tests can attach a simulated gamepad.
    func configure(_ controller: GCController) {
        guard let pad = controller.extendedGamepad else { return }
        controllerName = controller.vendorName ?? "Controller"
        // Handlers run on the main queue, in order, so a press can never be processed after its release.
        controller.handlerQueue = .main

        // Controller input also arrives while a game is in front (for the quit shortcut), so the list only reacts
        // while Game Browser is the active app. Releases always go through so nothing stays held.
        func isForeground() -> Bool {
            NSApp?.isActive != false
        }

        func press(_ button: GCControllerButtonInput?, _ action: ConsoleAction) {
            button?.pressedChangedHandler = { [weak self] _, _, pressed in
                guard pressed else { return }
                MainActor.assumeIsolated {
                    guard isForeground() else { return }
                    self?.send(action)
                }
            }
        }

        func hold(_ button: GCControllerButtonInput, _ action: ConsoleAction, source: String) {
            button.pressedChangedHandler = { [weak self] _, _, pressed in
                MainActor.assumeIsolated {
                    if pressed {
                        guard isForeground() else { return }
                        self?.beginHold(action, source: source)
                    } else {
                        self?.endHold(source: source)
                    }
                }
            }
        }

        // Analog inputs use their own thresholds: Apple counts a stick as pressed at ~30% travel and a trigger at ~10%,
        // which makes stick drift or a resting finger move the list.
        func stick(_ input: GCControllerDirectionPad, source: String, vertical: (up: ConsoleAction, down: ConsoleAction), horizontal: (left: ConsoleAction, right: ConsoleAction)?) {
            var state = AnalogStickState()
            input.valueChangedHandler = { [weak self] _, x, y in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let change = state.update(x: x, y: y, allowHorizontal: horizontal != nil)
                    switch change {
                    case .none: break
                    case .released: self.endHold(source: source)
                    case .pressed where !isForeground(): break
                    case let .pressed(direction):
                        let action: ConsoleAction = switch direction {
                        case .up: vertical.up
                        case .down: vertical.down
                        case .left: horizontal?.left ?? vertical.up
                        case .right: horizontal?.right ?? vertical.down
                        }
                        self.beginHold(action, source: source)
                    }
                }
            }
        }

        func trigger(_ input: GCControllerButtonInput, _ action: ConsoleAction) {
            var state = AnalogTriggerState()
            input.valueChangedHandler = { [weak self] _, value, _ in
                MainActor.assumeIsolated {
                    if state.update(value), isForeground() {
                        self?.send(action)
                    }
                }
            }
        }

        hold(pad.dpad.up, .up, source: "dpad.up")
        hold(pad.dpad.down, .down, source: "dpad.down")
        hold(pad.dpad.left, .left, source: "dpad.left")
        hold(pad.dpad.right, .right, source: "dpad.right")
        stick(pad.leftThumbstick, source: "leftStick", vertical: (.up, .down), horizontal: (.left, .right))
        // Right stick scrolls a page at a time.
        stick(pad.rightThumbstick, source: "rightStick", vertical: (.pageUp, .pageDown), horizontal: nil)

        // Apple maps every controller to the same layout: buttonA is ✕ on a DualSense, A on Xbox.
        press(pad.buttonA, .select)
        press(pad.buttonB, .back)
        press(pad.buttonY, .favorite)
        press(pad.buttonX, .details)
        press(pad.buttonMenu, .menu)
        press(pad.buttonOptions, .random)
        press(pad.leftShoulder, .pageUp)
        press(pad.rightShoulder, .pageDown)
        trigger(pad.leftTrigger, .previousLetter)
        trigger(pad.rightTrigger, .nextLetter)

        var elements: [ConsoleAction: GCControllerElement] = [
            .select: pad.buttonA,
            .back: pad.buttonB,
            .favorite: pad.buttonY,
            .details: pad.buttonX,
            .menu: pad.buttonMenu,
            .up: pad.dpad,
            .pageUp: pad.leftShoulder,
            .previousLetter: pad.leftTrigger
        ]
        if let options = pad.buttonOptions {
            elements[.random] = options
        }

        if let dualSense = pad as? GCDualSenseGamepad {
            isDualSense = true
            press(dualSense.touchpadButton, .toggleFullScreen)
            elements[.toggleFullScreen] = dualSense.touchpadButton
            // Tint the light bar to match the interface.
            controller.light?.color = GCColor(red: 0.93, green: 0.36, blue: 0.24)
        } else {
            isDualSense = false
        }
        buttonSymbols = Self.symbols(for: elements)
        buttonNames = elements.compactMapValues { element in
            // "Options Button" → "OPTIONS"
            element.localizedName.map { $0.replacingOccurrences(of: " Button", with: "").uppercased() }
        }
    }

    /// Short button names ("OPTIONS", "CREATE") for hints whose symbol is ambiguous.
    @Published private(set) var buttonNames: [ConsoleAction: String] = [:]

    func buttonName(for action: ConsoleAction) -> String? {
        controllerName == nil ? nil : buttonNames[action]
    }

    /// SF Symbols for the hint bar. Buttons that share a symbol (a DualSense's Options and Create are both
    /// `capsule.portrait`) get no symbol, so the hint falls back to a text label instead of two identical icons.
    static func symbols(for elements: [ConsoleAction: GCControllerElement]) -> [ConsoleAction: String] {
        let named = elements.compactMapValues(\.sfSymbolsName)
        let counts = Dictionary(grouping: named.values, by: { $0 }).mapValues(\.count)
        return named.filter { counts[$0.value] == 1 }
    }

    // MARK: - Held directions

    private var holdSources: [String: ConsoleAction] = [:]
    private var activeHoldSource: String?

    /// Held directions repeat, like scrolling a long list on a console. The most recent source wins, and letting go of
    /// one source (say the D-pad) doesn't stop a direction still held on another (the stick).
    private func beginHold(_ action: ConsoleAction, source: String) {
        holdSources[source] = action
        activeHoldSource = source
        heldDirection = action
        send(action)
        startRepeat(action)
    }

    private func endHold(source: String) {
        holdSources[source] = nil
        guard activeHoldSource == source else { return }
        stopRepeat()
        if let (other, action) = holdSources.first {
            activeHoldSource = other
            heldDirection = action
            startRepeat(action)
        }
    }

    private func startRepeat(_ action: ConsoleAction) {
        repeatTask?.cancel()
        repeatTask = Task { [weak self] in
            try? await Task.sleep(for: Self.repeatDelay)
            while !Task.isCancelled {
                self?.send(action)
                try? await Task.sleep(for: Self.repeatInterval)
            }
        }
    }

    private func stopRepeat() {
        repeatTask?.cancel()
        repeatTask = nil
        heldDirection = nil
        activeHoldSource = nil
    }

    static let repeatDelay = Duration.milliseconds(380)
    static let repeatInterval = Duration.milliseconds(85)
}

/// Turns a thumbstick's position into discrete directions with a deadzone and hysteresis.
struct AnalogStickState {
    enum Direction: Equatable {
        case up, down, left, right
    }

    enum Change: Equatable {
        case none
        case pressed(Direction)
        case released
    }

    /// Travel needed to register a direction, and the travel below which it lets go.
    static let pressThreshold: Float = 0.6
    static let releaseThreshold: Float = 0.35

    private(set) var current: Direction?

    mutating func update(x: Float, y: Float, allowHorizontal: Bool) -> Change {
        let magnitudeX = allowHorizontal ? abs(x) : 0
        let magnitudeY = abs(y)

        if let active = current {
            let travel = (active == .up || active == .down) ? magnitudeY : magnitudeX
            if travel < Self.releaseThreshold {
                current = nil
                return .released
            }
            // Switching straight to another direction without passing through the centre.
            if let next = Self.direction(x: x, y: y, magnitudeX: magnitudeX, magnitudeY: magnitudeY), next != active {
                current = next
                return .pressed(next)
            }
            return .none
        }

        guard let next = Self.direction(x: x, y: y, magnitudeX: magnitudeX, magnitudeY: magnitudeY) else { return .none }
        current = next
        return .pressed(next)
    }

    /// The dominant axis only, so a slightly diagonal push doesn't fire two directions.
    private static func direction(x: Float, y: Float, magnitudeX: Float, magnitudeY: Float) -> Direction? {
        if magnitudeY >= pressThreshold && magnitudeY >= magnitudeX {
            return y > 0 ? .up : .down
        }
        if magnitudeX >= pressThreshold && magnitudeX > magnitudeY {
            return x > 0 ? .right : .left
        }
        return nil
    }
}

/// Fires once per trigger pull: past 60% to fire, back under 25% before it can fire again.
struct AnalogTriggerState {
    static let pressThreshold: Float = 0.6
    static let releaseThreshold: Float = 0.25

    private(set) var isPressed = false

    /// Returns true when this value completes a new pull.
    mutating func update(_ value: Float) -> Bool {
        if isPressed {
            if value < Self.releaseThreshold {
                isPressed = false
            }
            return false
        }
        if value >= Self.pressThreshold {
            isPressed = true
            return true
        }
        return false
    }
}

/// Keyboard mapping shared by the console screens.
extension View {
    func consoleKeyboard(_ input: ConsoleInput, isEnabled: Bool) -> some View {
        self
            .focusable(isEnabled)
            .focusEffectDisabled()
            .onKeyPress(phases: [.down, .repeat]) { press in
                guard isEnabled, press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
                guard let action = ConsoleKeyMap.action(for: press.key, characters: press.characters) else { return .ignored }
                input.send(action)
                return .handled
            }
    }
}

enum ConsoleKeyMap {
    static func action(for key: KeyEquivalent, characters: String) -> ConsoleAction? {
        switch key {
        case .upArrow: return .up
        case .downArrow: return .down
        case .leftArrow: return .left
        case .rightArrow: return .right
        case .pageUp: return .pageUp
        case .pageDown: return .pageDown
        case .return, .space: return .select
        case .escape, .delete: return .back
        case .tab: return .menu
        default: break
        }
        switch characters.lowercased() {
        case "f": return .favorite
        case "i": return .details
        case "m": return .menu
        case "r": return .random
        case "[": return .previousLetter
        case "]": return .nextLetter
        default: return nil
        }
    }
}
