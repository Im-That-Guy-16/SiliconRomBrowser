import AppKit
import XCTest
@testable import GameBrowser

final class GameStageTests: XCTestCase {
    func testPanelTakesTheGamesShapeBelowTheStrip() {
        let layout = StageLayout(size: CGSize(width: 1920, height: 1080), aspectRatio: 4 / 3)
        let panel = layout.panel
        XCTAssertEqual(panel.width / panel.height, 4 / 3, accuracy: 0.001)
        XCTAssertEqual(panel.minY, layout.stripHeight, accuracy: 0.001, "panel starts right under the logo strip")
        XCTAssertEqual(panel.midX, 960, accuracy: 0.001, "centred left to right")
        XCTAssertLessThanOrEqual(panel.maxY, 1080 - layout.bottomMargin + 0.001)
    }

    func testWidePanelsAreLimitedByWidth() {
        let layout = StageLayout(size: CGSize(width: 1280, height: 1080), aspectRatio: 16 / 9)
        XCTAssertEqual(layout.panel.width, 1280 - layout.sideMargin * 2, accuracy: 0.001)
        XCTAssertEqual(layout.panel.width / layout.panel.height, 16 / 9, accuracy: 0.001)
    }

    func testLogoLandsInTheStripAlignedWithThePanel() {
        let layout = StageLayout(size: CGSize(width: 1920, height: 1080), aspectRatio: 4 / 3)
        let platformLogo = layout.platformLogoFrame(aspect: 3)
        XCTAssertEqual(platformLogo.minX, layout.strip.minX, accuracy: 0.001, "platform logo first, at the strip's left edge")
        XCTAssertEqual(platformLogo.width / platformLogo.height, 3, accuracy: 0.02)

        let placement = layout.stripPlacement(for: CGSize(width: 520, height: 170), after: platformLogo)
        XCTAssertGreaterThan(placement.origin.x, platformLogo.maxX, "game logo after the platform logo")
        XCTAssertLessThanOrEqual(170 * placement.scale, layout.stripHeight)
        XCTAssertGreaterThan(placement.origin.y, 0)
    }

    @MainActor
    func testEmulatorWindowFrameHidesTitleAndStatusBars() {
        let content = CGRect(x: 100, y: 200, width: 800, height: 600)
        let frame = ExternalWindow.frame(forContent: content, titleBarHeight: 32, bottomInset: 26)
        XCTAssertEqual(frame, CGRect(x: 100, y: 168, width: 800, height: 658))

        let pcsx2 = GameStage.windowInsets(forExecutable: "PCSX2")
        let melon = GameStage.windowInsets(forExecutable: "melonDS")
        XCTAssertEqual(pcsx2.bottom, 26)
        XCTAssertEqual(melon.bottom, 0)
        XCTAssertEqual(pcsx2.top, melon.top, "same standard title bar")
    }

    func testPanelShapesPerPlatform() {
        func platform(_ system: Int?) -> Platform {
            Platform(name: "P", shortName: "P", kind: .emulated, fileExtensions: [], launchCommand: "", screenScraperSystemID: system)
        }
        XCTAssertEqual(platform(15).panelAspectRatio, 256.0 / 384.0, accuracy: 0.001, "DS screens stacked")
        XCTAssertEqual(platform(61).panelAspectRatio, 16.0 / 9.0, accuracy: 0.001, "PSP")
        XCTAssertEqual(platform(57).panelAspectRatio, 4.0 / 3.0, accuracy: 0.001, "PlayStation")
        XCTAssertEqual(platform(nil).panelAspectRatio, 4.0 / 3.0, accuracy: 0.001)
    }

    func testLaunchingWindowedSwapsTheFullScreenSwitch() {
        let command = #""/Applications/melonDS.app/Contents/MacOS/melonDS" -f {file}"#
        XCTAssertNil(EmulatorFullScreen.state(in: EmulatorFullScreen.setting(false, in: command)))
    }

    func testStripStaysWideOverNarrowPanels() {
        let ds = StageLayout(size: CGSize(width: 1800, height: 1169), aspectRatio: 256.0 / 384.0)
        XCTAssertLessThan(ds.panel.width, 700)
        XCTAssertEqual(ds.strip.width, 1100, accuracy: 0.001)
        XCTAssertEqual(ds.strip.midX, ds.panel.midX, accuracy: 0.001)

        let wide = StageLayout(size: CGSize(width: 1800, height: 1169), aspectRatio: 16.0 / 9.0)
        XCTAssertEqual(wide.strip.minX, wide.panel.minX, accuracy: 0.001, "wide panels line the strip up with their edges")
        XCTAssertGreaterThanOrEqual(wide.strip.minX, wide.sideMargin - 0.001)
    }

    func testBezelColoursFromHex() {
        XCTAssertEqual(NSColor(hex: "#FF3B3B")?.hexString, "#FF3B3B")
        XCTAssertEqual(NSColor(hex: "4dff7a")?.hexString, "#4DFF7A")
        XCTAssertNil(NSColor(hex: "#12345"))
        XCTAssertNil(NSColor(hex: "not a colour"))
        XCTAssertEqual(BezelColors(hex: "garbage"), BezelColors(hex: nil), "bad values fall back to the default blue")
    }

    func testOldPlatformsPlayInThePanelByDefault() throws {
        let json = #"{"id":"psx","name":"PlayStation","kind":"emulated","launchCommand":"x {file}"}"#
        XCTAssertTrue(try JSONDecoder().decode(Platform.self, from: Data(json.utf8)).playsInPanel)
    }
}
