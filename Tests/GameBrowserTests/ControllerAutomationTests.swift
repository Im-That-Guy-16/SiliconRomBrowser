import XCTest
@testable import GameBrowser

final class ControllerAutomationTests: XCTestCase {
    func testGamepadsAreRecognisedByBluetoothClass() {
        // A DualSense advertises class of device 0x002508: peripheral (5), gamepad (minor 0x02).
        XCTAssertTrue(BluetoothControllers.isGameController(majorClass: 0x05, minorClass: 0x02, name: "DualSense Wireless Controller"))
        XCTAssertTrue(BluetoothControllers.isGameController(majorClass: 0x05, minorClass: 0x01, name: nil), "joystick")
        XCTAssertFalse(BluetoothControllers.isGameController(majorClass: 0x05, minorClass: 0x10, name: "Magic Keyboard"), "keyboard")
        XCTAssertFalse(BluetoothControllers.isGameController(majorClass: 0x05, minorClass: 0x20, name: "Magic Mouse"), "mouse")
        XCTAssertFalse(BluetoothControllers.isGameController(majorClass: 0x04, minorClass: 0x06, name: "AirPods Pro"), "headphones")
    }

    func testControllersWithGenericClassesAreRecognisedByName() {
        XCTAssertTrue(BluetoothControllers.isGameController(majorClass: 0x1F, minorClass: 0, name: "Xbox Wireless Controller"))
        XCTAssertTrue(BluetoothControllers.isGameController(majorClass: 0x1F, minorClass: 0, name: "Pro Controller"))
        XCTAssertFalse(BluetoothControllers.isGameController(majorClass: 0x1F, minorClass: 0, name: "Test iPhone"))
    }

    func testLoginAgentRunsTheWatcherAndKeepsItAlive() {
        let plist = ControllerWatcherAgent.plist(label: "com.example.watcher", executable: "/Applications/Game Browser.app/Contents/MacOS/GameBrowser")
        XCTAssertEqual(plist["Label"] as? String, "com.example.watcher")
        XCTAssertEqual(plist["ProgramArguments"] as? [String], ["/Applications/Game Browser.app/Contents/MacOS/GameBrowser", "--controller-watcher"])
        XCTAssertEqual(plist["RunAtLoad"] as? Bool, true)
        XCTAssertEqual(plist["KeepAlive"] as? Bool, true)
        XCTAssertNoThrow(try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0))
    }
}
