import Combine
import GameController
import SwiftUI

/// Live check of every controller input: which buttons register, what they do in Game Browser,
/// and how far the sticks and triggers travel compared with the deadzones.
@MainActor
final class ControllerTestModel: ObservableObject {
    struct Check: Identifiable {
        let id: String
        let name: String
        let mapsTo: String
        var seen = false
    }

    @Published private(set) var controllerName = "No controller connected"
    @Published private(set) var checks: [Check] = []
    @Published private(set) var leftStick = CGPoint.zero
    @Published private(set) var rightStick = CGPoint.zero
    @Published private(set) var leftTrigger: Float = 0
    @Published private(set) var rightTrigger: Float = 0
    @Published private(set) var restingDrift: Float = 0
    @Published private(set) var peakLeftTrigger: Float = 0
    @Published private(set) var peakRightTrigger: Float = 0
    @Published private(set) var actionsReceived: [String] = []
    @Published private(set) var holdToCloseProgress: Double = 0

    private var timer: Timer?
    private var driftSamples = 0
    private var circleHeldSince: Date?
    private var subscription: AnyCancellable?
    var onClose: (() -> Void)?

    private static let definitions: [(String, String, String)] = [
        ("cross", "✕ Cross (A)", "Select / Play"),
        ("circle", "○ Circle (B)", "Back / Close"),
        ("square", "□ Square (X)", "Details"),
        ("triangle", "△ Triangle (Y)", "Favorite"),
        ("options", "Options (Menu)", "Menu"),
        ("create", "Create (View)", "Random"),
        ("l1", "L1", "Page up"),
        ("r1", "R1", "Page down"),
        ("l2", "L2 (pull past 60%)", "Previous letter"),
        ("r2", "R2 (pull past 60%)", "Next letter"),
        ("dpadUp", "D-pad up", "Up"),
        ("dpadDown", "D-pad down", "Down"),
        ("dpadLeft", "D-pad left", "Left / previous platform"),
        ("dpadRight", "D-pad right", "Right / next platform"),
        ("leftUp", "Left stick up", "Up"),
        ("leftDown", "Left stick down", "Down"),
        ("leftLeft", "Left stick left", "Left"),
        ("leftRight", "Left stick right", "Right"),
        ("rightUp", "Right stick up", "Page up"),
        ("rightDown", "Right stick down", "Page down"),
        ("touchpad", "Touchpad click", "Toggle full screen")
    ]

    init(input: ConsoleInput) {
        checks = Self.definitions.map { Check(id: $0.0, name: $0.1, mapsTo: $0.2) }
        subscription = input.actions.sink { [weak self] action in
            self?.actionsReceived.insert("\(action)", at: 0)
            self?.actionsReceived = Array(self?.actionsReceived.prefix(6) ?? [])
            ConsoleRootView.appendInputLog("TEST ACTION \(action)")
        }
    }

    func start() {
        ConsoleRootView.appendInputLog("TEST START")
        timer?.invalidate()
        // Polling reads the controller without replacing the handlers Game Browser uses.
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        let missing = checks.filter { !$0.seen }.map(\.id)
        ConsoleRootView.appendInputLog("TEST STOP seen=\(checks.filter(\.seen).count)/\(checks.count) missing=\(missing.joined(separator: ",")) drift=\(restingDrift) peakL2=\(peakLeftTrigger) peakR2=\(peakRightTrigger)")
    }

    var allSeen: Bool {
        checks.allSatisfy(\.seen)
    }

    private func mark(_ id: String, _ condition: Bool) {
        guard condition, let index = checks.firstIndex(where: { $0.id == id }), !checks[index].seen else { return }
        checks[index].seen = true
        ConsoleRootView.appendInputLog("TEST SEEN \(id)")
        if allSeen {
            ConsoleRootView.appendInputLog("TEST ALL SEEN drift=\(restingDrift) peakL2=\(peakLeftTrigger) peakR2=\(peakRightTrigger)")
        }
    }

    private func poll() {
        guard let controller = GCController.controllers().first(where: { $0.extendedGamepad != nil }), let pad = controller.extendedGamepad else {
            controllerName = "No controller connected"
            return
        }
        controllerName = controller.vendorName ?? "Controller"

        leftStick = CGPoint(x: CGFloat(pad.leftThumbstick.xAxis.value), y: CGFloat(pad.leftThumbstick.yAxis.value))
        rightStick = CGPoint(x: CGFloat(pad.rightThumbstick.xAxis.value), y: CGFloat(pad.rightThumbstick.yAxis.value))
        leftTrigger = pad.leftTrigger.value
        rightTrigger = pad.rightTrigger.value
        peakLeftTrigger = max(peakLeftTrigger, leftTrigger)
        peakRightTrigger = max(peakRightTrigger, rightTrigger)

        // The first two seconds, before anyone touches the sticks, measure drift at rest.
        if driftSamples < 60 {
            driftSamples += 1
            let values = [pad.leftThumbstick.xAxis.value, pad.leftThumbstick.yAxis.value, pad.rightThumbstick.xAxis.value, pad.rightThumbstick.yAxis.value].map(abs)
            restingDrift = max(restingDrift, values.max() ?? 0)
            if driftSamples == 60 {
                ConsoleRootView.appendInputLog("TEST DRIFT \(restingDrift)")
            }
        }

        let press = AnalogStickState.pressThreshold
        mark("cross", pad.buttonA.isPressed)
        mark("circle", pad.buttonB.isPressed)
        mark("square", pad.buttonX.isPressed)
        mark("triangle", pad.buttonY.isPressed)
        mark("options", pad.buttonMenu.isPressed)
        mark("create", pad.buttonOptions?.isPressed ?? false)
        mark("l1", pad.leftShoulder.isPressed)
        mark("r1", pad.rightShoulder.isPressed)
        mark("l2", leftTrigger >= AnalogTriggerState.pressThreshold)
        mark("r2", rightTrigger >= AnalogTriggerState.pressThreshold)
        mark("dpadUp", pad.dpad.up.isPressed)
        mark("dpadDown", pad.dpad.down.isPressed)
        mark("dpadLeft", pad.dpad.left.isPressed)
        mark("dpadRight", pad.dpad.right.isPressed)
        mark("leftUp", pad.leftThumbstick.yAxis.value >= press)
        mark("leftDown", pad.leftThumbstick.yAxis.value <= -press)
        mark("leftLeft", pad.leftThumbstick.xAxis.value <= -press)
        mark("leftRight", pad.leftThumbstick.xAxis.value >= press)
        mark("rightUp", pad.rightThumbstick.yAxis.value >= press)
        mark("rightDown", pad.rightThumbstick.yAxis.value <= -press)
        if let dualSense = pad as? GCDualSenseGamepad {
            mark("touchpad", dualSense.touchpadButton.isPressed)
        } else if let index = checks.firstIndex(where: { $0.id == "touchpad" }), !checks[index].seen {
            checks[index].seen = true
        }

        // Hold ○ for two seconds to close, since a tap of ○ is one of the things being tested.
        if pad.buttonB.isPressed {
            let since = circleHeldSince ?? Date()
            circleHeldSince = since
            holdToCloseProgress = min(1, Date().timeIntervalSince(since) / 2)
            if holdToCloseProgress >= 1 {
                circleHeldSince = nil
                holdToCloseProgress = 0
                onClose?()
            }
        } else {
            circleHeldSince = nil
            holdToCloseProgress = 0
        }
    }
}

struct ControllerTestView: View {
    @ObservedObject var model: ControllerTestModel
    let close: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.75).ignoresSafeArea()

            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("CONTROLLER TEST")
                            .font(ConsoleTheme.display(34))
                            .foregroundStyle(ConsoleTheme.text)
                        Text("\(model.controllerName) · press every button, push each stick direction, pull both triggers")
                            .font(.callout)
                            .foregroundStyle(ConsoleTheme.secondaryText)
                    }
                    Spacer()
                    Text("\(model.checks.filter(\.seen).count) / \(model.checks.count)")
                        .font(ConsoleTheme.display(30))
                        .foregroundStyle(model.allSeen ? Color.green : ConsoleTheme.accent)
                }

                HStack(alignment: .top, spacing: 24) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 6) {
                        ForEach(model.checks) { check in
                            HStack(spacing: 8) {
                                Image(systemName: check.seen ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(check.seen ? Color.green : ConsoleTheme.tertiaryText)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(check.name)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(ConsoleTheme.text)
                                    Text(check.mapsTo)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(ConsoleTheme.tertiaryText)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(check.seen ? Color.green.opacity(0.08) : Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    .frame(maxWidth: 520)

                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 20) {
                            stickView("Left stick", model.leftStick)
                            stickView("Right stick", model.rightStick)
                        }
                        triggerBar("L2", value: model.leftTrigger, peak: model.peakLeftTrigger)
                        triggerBar("R2", value: model.rightTrigger, peak: model.peakRightTrigger)
                        Text(String(format: "Stick drift at rest: %.0f%% (ignored below %.0f%%)", model.restingDrift * 100, AnalogStickState.pressThreshold * 100))
                            .font(.caption)
                            .foregroundStyle(model.restingDrift < AnalogStickState.releaseThreshold ? ConsoleTheme.secondaryText : ConsoleTheme.accent)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("LAST ACTIONS")
                                .font(ConsoleTheme.label(11))
                                .foregroundStyle(ConsoleTheme.tertiaryText)
                            ForEach(Array(model.actionsReceived.enumerated()), id: \.offset) { _, action in
                                Text(action)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(ConsoleTheme.secondaryText)
                            }
                        }
                    }
                    .frame(width: 300, alignment: .topLeading)
                }

                HStack {
                    ProgressView(value: model.holdToCloseProgress)
                        .tint(ConsoleTheme.accent)
                        .frame(width: 120)
                        .opacity(model.holdToCloseProgress > 0 ? 1 : 0)
                    Text("Hold ○ for 2 seconds, or press Esc, to close")
                        .font(ConsoleTheme.label(12))
                        .foregroundStyle(ConsoleTheme.secondaryText)
                    Spacer()
                    Button("Close", action: close)
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(26)
            .frame(maxWidth: 900)
            .background(ConsoleTheme.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(ConsoleTheme.divider))
            .padding(30)
        }
        .onAppear {
            model.onClose = close
            model.start()
        }
        .onDisappear {
            model.stop()
        }
    }

    private func stickView(_ title: String, _ point: CGPoint) -> some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().strokeBorder(Color.white.opacity(0.15))
                // Press and release zones.
                Circle()
                    .strokeBorder(ConsoleTheme.accent.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3]))
                    .frame(width: 120 * CGFloat(AnalogStickState.pressThreshold), height: 120 * CGFloat(AnalogStickState.pressThreshold))
                Circle()
                    .fill(ConsoleTheme.text)
                    .frame(width: 12, height: 12)
                    .offset(x: point.x * 54, y: -point.y * 54)
            }
            .frame(width: 120, height: 120)
            Text(String(format: "%@  %.2f, %.2f", title, point.x, point.y))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(ConsoleTheme.tertiaryText)
        }
    }

    private func triggerBar(_ title: String, value: Float, peak: Float) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(ConsoleTheme.label(12))
                .foregroundStyle(ConsoleTheme.secondaryText)
                .frame(width: 22, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule().fill(value >= AnalogTriggerState.pressThreshold ? Color.green : ConsoleTheme.accent)
                        .frame(width: proxy.size.width * CGFloat(value))
                    Rectangle().fill(Color.white.opacity(0.6))
                        .frame(width: 1)
                        .offset(x: proxy.size.width * CGFloat(AnalogTriggerState.pressThreshold))
                }
            }
            .frame(height: 10)
            Text(String(format: "%3.0f%% (max %3.0f%%)", value * 100, peak * 100))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(ConsoleTheme.tertiaryText)
                .frame(width: 110, alignment: .trailing)
        }
    }
}
