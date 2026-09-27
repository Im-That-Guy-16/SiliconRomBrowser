import Combine
import GameController
import XCTest
@testable import GameBrowser

/// Drives ConsoleInput with a simulated extended gamepad, which uses the same handlers a real DualSense does.
@MainActor
final class GameControllerTests: XCTestCase {
    private var input: ConsoleInput!
    private var controller: GCController!
    private var pad: GCExtendedGamepad!
    private var received: [ConsoleAction] = []
    private var subscription: AnyCancellable?

    override func setUp() async throws {
        input = ConsoleInput()
        controller = GCController.withExtendedGamepad()
        pad = try XCTUnwrap(controller.extendedGamepad)
        input.configure(controller)
        received = []
        subscription = input.actions.sink { [weak self] action in
            self?.received.append(action)
        }
    }

    override func tearDown() async throws {
        subscription = nil
        input = nil
    }

    private func tap(_ button: GCControllerButtonInput) {
        button.setValue(1)
        button.setValue(0)
    }

    private func wait(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    // MARK: - Buttons

    func testFaceButtonsShouldersAndMenu() async {
        tap(pad.buttonA)
        tap(pad.buttonB)
        tap(pad.buttonX)
        tap(pad.buttonY)
        tap(pad.buttonMenu)
        tap(pad.leftShoulder)
        tap(pad.rightShoulder)
        await wait(50)
        XCTAssertEqual(received, [.select, .back, .details, .favorite, .menu, .pageUp, .pageDown])
    }

    func testCreateButtonIsRandomWhenPresent() async throws {
        let options = try XCTUnwrap(pad.buttonOptions, "simulated gamepads include the Create/View button")
        tap(options)
        await wait(50)
        XCTAssertEqual(received, [.random])
    }

    func testReleasingAButtonDoesNotSendAnything() async {
        pad.buttonA.setValue(1)
        pad.buttonA.setValue(0.4)
        pad.buttonA.setValue(0)
        await wait(50)
        XCTAssertEqual(received, [.select])
    }

    // MARK: - D-pad

    func testDpadTapSendsOneActionPerDirection() async {
        for (x, y) in [(0, 1), (0, -1), (-1, 0), (1, 0)] as [(Float, Float)] {
            pad.dpad.setValueForXAxis(x, yAxis: y)
            pad.dpad.setValueForXAxis(0, yAxis: 0)
        }
        await wait(500)
        XCTAssertEqual(received, [.up, .down, .left, .right], "a quick tap never repeats")
    }

    func testHoldingDpadRepeats() async {
        pad.dpad.setValueForXAxis(0, yAxis: -1)
        await wait(700)
        pad.dpad.setValueForXAxis(0, yAxis: 0)
        let whileHeld = received.count
        await wait(300)

        XCTAssertTrue(received.allSatisfy { $0 == .down })
        // 1 immediately, then after 380ms one every 85ms: roughly 4 in 700ms.
        XCTAssertGreaterThanOrEqual(whileHeld, 3)
        XCTAssertEqual(received.count, whileHeld, "repeat stops as soon as the D-pad is released")
    }

    // MARK: - Sticks

    func testStickDriftAndLightTouchesAreIgnored() async {
        for value: Float in [0.08, -0.15, 0.3, -0.45, 0.55] {
            pad.leftThumbstick.setValueForXAxis(value / 2, yAxis: value)
            pad.rightThumbstick.setValueForXAxis(0, yAxis: value)
        }
        pad.leftThumbstick.setValueForXAxis(0, yAxis: 0)
        pad.rightThumbstick.setValueForXAxis(0, yAxis: 0)
        await wait(100)
        XCTAssertEqual(received, [])
    }

    func testStickPushSendsDirectionsAndRightStickPages() async {
        pad.leftThumbstick.setValueForXAxis(0, yAxis: 0.9)
        pad.leftThumbstick.setValueForXAxis(0, yAxis: 0)
        pad.leftThumbstick.setValueForXAxis(-0.95, yAxis: 0.1)
        pad.leftThumbstick.setValueForXAxis(0, yAxis: 0)
        pad.rightThumbstick.setValueForXAxis(0, yAxis: -0.9)
        pad.rightThumbstick.setValueForXAxis(0, yAxis: 0)
        pad.rightThumbstick.setValueForXAxis(0.9, yAxis: 0)
        pad.rightThumbstick.setValueForXAxis(0, yAxis: 0)
        await wait(50)
        XCTAssertEqual(received, [.up, .left, .pageDown], "right stick only pages vertically")
    }

    func testStickHysteresisDoesNotChatter() async {
        // Hovering around the press point must not fire again and again.
        for value: Float in [0.62, 0.5, 0.64, 0.4, 0.61, 0.58] {
            pad.leftThumbstick.setValueForXAxis(0, yAxis: -value)
        }
        pad.leftThumbstick.setValueForXAxis(0, yAxis: 0)
        await wait(50)
        XCTAssertEqual(received, [.down])
    }

    func testDiagonalPushFiresOnlyTheDominantDirection() async {
        pad.leftThumbstick.setValueForXAxis(0.7, yAxis: 0.66)
        pad.leftThumbstick.setValueForXAxis(0, yAxis: 0)
        await wait(50)
        XCTAssertEqual(received, [.right])
    }

    func testReleasingStickKeepsDpadRepeating() async {
        pad.dpad.setValueForXAxis(0, yAxis: -1)
        pad.leftThumbstick.setValueForXAxis(0, yAxis: -0.9)
        pad.leftThumbstick.setValueForXAxis(0, yAxis: 0)
        let afterStick = received.count
        await wait(600)
        XCTAssertGreaterThan(received.count, afterStick, "the D-pad is still held, so it keeps repeating")
        pad.dpad.setValueForXAxis(0, yAxis: 0)
        let final = received.count
        await wait(250)
        XCTAssertEqual(received.count, final)
        XCTAssertTrue(received.allSatisfy { $0 == .down })
    }

    // MARK: - Triggers

    func testTriggersNeedAFirmPullAndFireOncePerPull() async {
        for value: Float in [0.05, 0.2, 0.45, 0.59] {
            pad.leftTrigger.setValue(value)
        }
        await wait(50)
        XCTAssertEqual(received, [], "resting a finger on L2 does nothing")

        for value: Float in [0.7, 1, 0.5, 0.8, 0.3, 0.9] {
            pad.leftTrigger.setValue(value)
        }
        await wait(50)
        XCTAssertEqual(received, [.previousLetter], "wobbling while held doesn't fire again")

        pad.leftTrigger.setValue(0.1)
        pad.leftTrigger.setValue(0.75)
        pad.leftTrigger.setValue(0)
        pad.rightTrigger.setValue(1)
        pad.rightTrigger.setValue(0)
        await wait(50)
        XCTAssertEqual(received, [.previousLetter, .previousLetter, .nextLetter])
    }

    // MARK: - Hints

    func testControllerIsReportedForHints() {
        XCTAssertNotNil(input.controllerName)
        XCTAssertFalse(input.isDualSense, "the simulated pad is a generic extended gamepad")
    }

    func testAmbiguousSymbolsFallBackToNames() {
        let elements: [ConsoleAction: GCControllerElement] = [.menu: pad.buttonMenu, .random: pad.buttonOptions!, .select: pad.buttonA]
        let symbols = ConsoleInput.symbols(for: elements)
        if let menu = pad.buttonMenu.sfSymbolsName, menu == pad.buttonOptions?.sfSymbolsName {
            XCTAssertNil(symbols[.menu])
            XCTAssertNil(symbols[.random])
        }
        if let select = pad.buttonA.sfSymbolsName {
            XCTAssertEqual(symbols[.select], select)
        }
    }

    // MARK: - Quit shortcut

    func testQuitComboNeedsCreateAndOptionsTogether() {
        XCTAssertFalse(GameQuitShortcut.isComboHeld(on: pad))
        pad.buttonMenu.setValue(1)
        XCTAssertFalse(GameQuitShortcut.isComboHeld(on: pad), "Options alone opens menus in games")
        pad.buttonOptions?.setValue(1)
        XCTAssertTrue(GameQuitShortcut.isComboHeld(on: pad))
        pad.buttonMenu.setValue(0)
        XCTAssertFalse(GameQuitShortcut.isComboHeld(on: pad))
        pad.buttonOptions?.setValue(0)
    }

    func testHomeButtonAloneQuits() {
        XCTAssertTrue(GameQuitShortcut.isComboHeld(options: false, menu: false, home: true))
        XCTAssertFalse(GameQuitShortcut.isComboHeld(options: true, menu: false, home: false))
    }
}

final class AnalogStateTests: XCTestCase {
    func testStickStateMachine() {
        var stick = AnalogStickState()
        XCTAssertEqual(stick.update(x: 0, y: 0.59, allowHorizontal: true), .none)
        XCTAssertEqual(stick.update(x: 0, y: 0.6, allowHorizontal: true), .pressed(.up))
        XCTAssertEqual(stick.update(x: 0, y: 0.36, allowHorizontal: true), .none)
        XCTAssertEqual(stick.update(x: 0, y: 0.34, allowHorizontal: true), .released)
        XCTAssertEqual(stick.update(x: 0.2, y: -0.9, allowHorizontal: true), .pressed(.down))
        // Rolling straight round to the side without re-centring.
        XCTAssertEqual(stick.update(x: 0.95, y: -0.4, allowHorizontal: true), .pressed(.right))
        XCTAssertEqual(stick.update(x: 0.1, y: 0, allowHorizontal: true), .released)
        // Vertical-only sticks ignore sideways pushes.
        XCTAssertEqual(stick.update(x: 1, y: 0, allowHorizontal: false), .none)
    }

    func testTriggerStateMachine() {
        var trigger = AnalogTriggerState()
        XCTAssertFalse(trigger.update(0.5))
        XCTAssertTrue(trigger.update(0.6))
        XCTAssertFalse(trigger.update(0.3))
        XCTAssertFalse(trigger.update(0.9))
        XCTAssertFalse(trigger.update(0.2))
        XCTAssertTrue(trigger.update(0.61))
    }

}
