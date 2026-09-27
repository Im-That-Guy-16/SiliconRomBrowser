import AppKit
import XCTest
@testable import GameBrowser

final class BezelLibraryTests: XCTestCase {
    /// An opaque image with a clear rectangle cut out, with rounded corners when `radius` > 0.
    private func bezelImage(size: CGSize, opening: CGRect, radius: CGFloat = 0) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.1, blue: 0.3, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        // Contexts draw from the bottom; openings are given from the top.
        let flipped = CGRect(x: opening.minX, y: size.height - opening.maxY, width: opening.width, height: opening.height)
        context.setBlendMode(.clear)
        context.addPath(CGPath(roundedRect: flipped, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.fillPath()
        return try XCTUnwrap(context.makeImage())
    }

    func testFindsTheTransparentWindowMeasuredFromTheTop() throws {
        // Deliberately off-centre vertically, so an upside-down reading would fail.
        let opening = CGRect(x: 400, y: 150, width: 1120, height: 840)
        let image = try bezelImage(size: CGSize(width: 1920, height: 1080), opening: opening)
        XCTAssertEqual(BezelLibrary.detectOpening(in: image), opening)
    }

    func testRoundedCornersDontShrinkTheWindow() throws {
        let opening = CGRect(x: 480, y: 120, width: 960, height: 900)
        let image = try bezelImage(size: CGSize(width: 1920, height: 1080), opening: opening, radius: 40)
        XCTAssertEqual(BezelLibrary.detectOpening(in: image), opening)
    }

    func testNoWindowInTheMiddleMeansNoBezel() throws {
        let image = try bezelImage(size: CGSize(width: 1920, height: 1080), opening: CGRect(x: 10, y: 10, width: 200, height: 200))
        XCTAssertNil(BezelLibrary.detectOpening(in: image))
    }

    func testFilesMatchPlatformsByName() {
        let files = ["Nintendo DS.png", "playstation-2.png", "psp.png", "Wii U.png"].map { URL(fileURLWithPath: "/Bezels/\($0)") }
        func platform(_ name: String, short: String, id: String) -> Platform {
            Platform(id: id, name: name, shortName: short, kind: .emulated, fileExtensions: [], launchCommand: "")
        }
        XCTAssertEqual(BezelLibrary.automaticMatch(for: platform("Nintendo DS", short: "NDS", id: "nds-1"), info: nil, files: files)?.lastPathComponent, "Nintendo DS.png")
        XCTAssertEqual(BezelLibrary.automaticMatch(for: platform("PlayStation 2", short: "PS2", id: "ps2-1"), info: nil, files: files)?.lastPathComponent, "playstation-2.png")
        XCTAssertEqual(BezelLibrary.automaticMatch(for: platform("Sony PSP", short: "PSP", id: "psp-1"), info: nil, files: files)?.lastPathComponent, "psp.png")
        XCTAssertNil(BezelLibrary.automaticMatch(for: platform("GameCube", short: "GC", id: "gc-1"), info: nil, files: files))
    }

    func testPlatformChoiceOverridesAutomaticMatching() {
        let files = ["Nintendo DS.png", "Pink DS.png"].map { URL(fileURLWithPath: "/Bezels/\($0)") }
        var ds = Platform(id: "nds-1", name: "Nintendo DS", shortName: "NDS", kind: .emulated, fileExtensions: [], launchCommand: "")
        XCTAssertEqual(BezelLibrary.file(for: ds, info: nil, files: files)?.lastPathComponent, "Nintendo DS.png")
        ds.bezelImage = "Pink DS.png"
        XCTAssertEqual(BezelLibrary.file(for: ds, info: nil, files: files)?.lastPathComponent, "Pink DS.png")
        ds.bezelImage = BezelLibrary.neonOnly
        XCTAssertNil(BezelLibrary.file(for: ds, info: nil, files: files))
    }

    func testBezelIsFittedToTheScreenWithItsWindow() throws {
        let image = try bezelImage(size: CGSize(width: 3840, height: 2160), opening: CGRect(x: 640, y: 120, width: 2560, height: 1920))
        let artwork = BezelArtwork(url: URL(fileURLWithPath: "/b.png"), image: image, pixelSize: CGSize(width: 3840, height: 2160), opening: CGRect(x: 640, y: 120, width: 2560, height: 1920))

        let tv = BezelLibrary.placement(of: artwork, on: CGSize(width: 1920, height: 1080))
        XCTAssertEqual(tv.image, CGRect(x: 0, y: 0, width: 1920, height: 1080))
        XCTAssertEqual(tv.opening, CGRect(x: 320, y: 60, width: 1280, height: 960))

        // A taller Mac display letterboxes the bezel top and bottom.
        let mac = BezelLibrary.placement(of: artwork, on: CGSize(width: 1920, height: 1200))
        XCTAssertEqual(mac.image.minY, 60, accuracy: 0.001)
        XCTAssertEqual(mac.opening.minY, 120, accuracy: 0.001)
    }

    func testTemplatesHaveADetectableWindowOfThePlatformsShape() throws {
        let ds = Platform(name: "Nintendo DS", shortName: "NDS", kind: .emulated, fileExtensions: [], launchCommand: "", screenScraperSystemID: 15)
        let data = try XCTUnwrap(BezelLibrary.templatePNG(for: ds))
        // Left in the temporary folder for eyeballing.
        try? data.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("GameBrowser-template-preview.png"))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 3840)
        let opening = try XCTUnwrap(BezelLibrary.detectOpening(in: image))
        XCTAssertEqual(opening, BezelLibrary.templateOpening(for: ds))
        XCTAssertEqual(opening.width / opening.height, 256.0 / 384.0, accuracy: 0.01)
    }

    func testBezelOpeningDrivesTheStageLayout() {
        let opening = CGRect(x: 320, y: 40, width: 1280, height: 960)
        let layout = StageLayout(size: CGSize(width: 1920, height: 1080), aspectRatio: 4 / 3, bezelOpening: opening)
        XCTAssertEqual(layout.panel, opening)
        XCTAssertEqual(layout.cornerRadius, 0)
        XCTAssertFalse(layout.showsStrip, "only 40pt above the window: no room for logos")
        XCTAssertTrue(StageLayout(size: CGSize(width: 1920, height: 1080), aspectRatio: 4 / 3, bezelOpening: opening.offsetBy(dx: 0, dy: 100)).showsStrip)
    }
}
