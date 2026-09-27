import XCTest
@testable import GameBrowser

final class EmulatorFullScreenTests: XCTestCase {
    func testAddsTheFlagRightAfterTheExecutable() {
        let duck = #""/Applications/DuckStation.app/Contents/MacOS/DuckStation" -batch -- {file}"#
        XCTAssertNil(EmulatorFullScreen.state(in: duck))
        let on = EmulatorFullScreen.setting(true, in: duck)
        XCTAssertEqual(on, #""/Applications/DuckStation.app/Contents/MacOS/DuckStation" -fullscreen -batch -- {file}"#)
        XCTAssertEqual(EmulatorFullScreen.state(in: on), true)

        let off = EmulatorFullScreen.setting(false, in: on)
        XCTAssertEqual(off, #""/Applications/DuckStation.app/Contents/MacOS/DuckStation" -nofullscreen -batch -- {file}"#)
        XCTAssertEqual(EmulatorFullScreen.state(in: off), false)
        XCTAssertEqual(EmulatorFullScreen.setting(true, in: off), on, "switching back doesn't pile up flags")
    }

    func testEmulatorsWithoutAWindowedSwitchJustLoseTheFlag() {
        let melon = #""/Applications/melonDS.app/Contents/MacOS/melonDS" -f {file}"#
        XCTAssertEqual(EmulatorFullScreen.state(in: melon), true)
        XCTAssertEqual(EmulatorFullScreen.setting(false, in: melon), #""/Applications/melonDS.app/Contents/MacOS/melonDS" {file}"#)
        XCTAssertNil(EmulatorFullScreen.state(in: EmulatorFullScreen.setting(false, in: melon)))
    }

    func testMultiWordSwitches() {
        let dolphin = #""/Applications/Dolphin.app/Contents/MacOS/Dolphin" -b -C Dolphin.Display.Fullscreen=True -e {file}"#
        XCTAssertEqual(EmulatorFullScreen.state(in: dolphin), true)
        XCTAssertEqual(EmulatorFullScreen.setting(false, in: dolphin), #""/Applications/Dolphin.app/Contents/MacOS/Dolphin" -C Dolphin.Display.Fullscreen=False -b -e {file}"#)

        let flycast = #""/Applications/Flycast.app/Contents/MacOS/Flycast" {file}"#
        XCTAssertEqual(EmulatorFullScreen.setting(true, in: flycast), #""/Applications/Flycast.app/Contents/MacOS/Flycast" -config window:fullscreen=yes {file}"#)
    }

    func testOnlyWholeArgumentsCount() {
        // "-f" inside another argument or in the path isn't the full screen switch.
        let retro = #""/Applications/RetroArch.app/Contents/MacOS/RetroArch" -L "$HOME/cores/mupen64plus_next-f.dylib" {file}"#
        XCTAssertNil(EmulatorFullScreen.state(in: retro))
        let on = EmulatorFullScreen.setting(true, in: retro)
        XCTAssertEqual(on, #""/Applications/RetroArch.app/Contents/MacOS/RetroArch" -f -L "$HOME/cores/mupen64plus_next-f.dylib" {file}"#)
        XCTAssertEqual(EmulatorFullScreen.setting(false, in: on), retro)
    }

    func testEnvironmentAssignmentsAndUnknownEmulators() {
        XCTAssertNil(EmulatorFullScreen.flags(for: #"POKEPORT_VERSION={value} "/Applications/Gen2Recomped.app/Contents/MacOS/love" game.love"#))
        let cemu = #"MVK_CONFIG_LOG_LEVEL=0 "/Applications/Cemu.app/Contents/MacOS/Cemu" -g {file}"#
        XCTAssertEqual(EmulatorFullScreen.setting(true, in: cemu), #"MVK_CONFIG_LOG_LEVEL=0 "/Applications/Cemu.app/Contents/MacOS/Cemu" -f -g {file}"#)
        XCTAssertEqual(EmulatorFullScreen.flags(for: "mednafen {file}"), nil)
        XCTAssertEqual(EmulatorFullScreen.setting(true, in: "mednafen {file}"), "mednafen {file}")
    }
}
