import AppKit
import XCTest
@testable import GameBrowser

final class ArtworkLayoutTests: XCTestCase {
    func testSquareCoverFillsHeightOfATallBox() {
        // A Game Boy box in a poster slot: square, not stretched or cropped.
        XCTAssertEqual(ArtworkLayout.fit(aspect: 1, maxWidth: 160, maxHeight: 224), CGSize(width: 160, height: 160))
        XCTAssertEqual(ArtworkLayout.fit(aspect: 1, maxWidth: 400, maxHeight: 100), CGSize(width: 100, height: 100))
    }

    func testTallSwitchCaseKeepsItsShape() {
        let size = ArtworkLayout.fit(aspect: 0.61, maxWidth: 160, maxHeight: 224)
        XCTAssertEqual(size.height, 224)
        XCTAssertEqual(size.width, (224 * 0.61).rounded())
    }

    func testWideBoxFitsWidth() {
        XCTAssertEqual(ArtworkLayout.fit(aspect: 1.4, maxWidth: 140, maxHeight: 200), CGSize(width: 140, height: 100))
    }

    func testAspectComesFromPixelsNotFileSize() throws {
        func image(width: Int, height: Int, scale: CGFloat) -> NSImage {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = NSSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale)
            let image = NSImage(size: rep.size)
            image.addRepresentation(rep)
            return image
        }
        XCTAssertEqual(try XCTUnwrap(ArtworkLayout.aspect(of: image(width: 2000, height: 2000, scale: 1))), 1)
        XCTAssertEqual(try XCTUnwrap(ArtworkLayout.aspect(of: image(width: 200, height: 200, scale: 2))), 1)
        XCTAssertEqual(try XCTUnwrap(ArtworkLayout.aspect(of: image(width: 1000, height: 1600, scale: 1))), 0.625, accuracy: 0.0001)
    }

    func testDegenerateInputsDoNotCrash() {
        XCTAssertEqual(ArtworkLayout.fit(aspect: 0, maxWidth: 100, maxHeight: 50), CGSize(width: 100, height: 50))
        XCTAssertEqual(ArtworkLayout.fit(aspect: .nan, maxWidth: 100, maxHeight: 50), CGSize(width: 100, height: 50))
    }
}

@MainActor
final class PlatformCustomisationTests: XCTestCase {
    private var dataDirectory: URL!

    override func setUp() async throws {
        dataDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("GameBrowserPlatformTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        setenv("GAMEBROWSER_DATA_DIR", dataDirectory.path, 1)
        // A store with one empty custom platform.
        let platform = Platform(id: "custom-1", name: "My Platform", shortName: "Mine", kind: .emulated, fileExtensions: ["rom"], launchCommand: "cat {file}")
        try JSONStore.save([platform], to: AppPaths.platforms)
    }

    override func tearDown() async throws {
        unsetenv("GAMEBROWSER_DATA_DIR")
        try? FileManager.default.removeItem(at: dataDirectory)
    }

    private func writePNG(named name: String) throws -> URL {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 60, pixelsHigh: 20, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let url = dataDirectory.appendingPathComponent(name)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
        return url
    }

    func testCustomLogoIsCopiedSavedAndPreferred() throws {
        let store = LibraryStore()
        let source = try writePNG(named: "my-logo.png")

        try store.setPlatformArtwork(.logo, from: source, for: "custom-1")
        let platform = try XCTUnwrap(store.platform(id: "custom-1"))
        let logoPath = try XCTUnwrap(platform.customLogoPath)
        XCTAssertTrue(logoPath.hasPrefix(AppPaths.customArtwork.path), "logo is copied into the app's data folder")
        XCTAssertTrue(FileManager.default.fileExists(atPath: logoPath))
        XCTAssertEqual(store.platformLogo(for: platform)?.url.path, logoPath)
        XCTAssertEqual(store.platformLogo(for: platform)?.isMonochrome, false)

        // Survives a relaunch.
        let reloaded = try XCTUnwrap(JSONStore.load([Platform].self, from: AppPaths.platforms)?.first)
        XCTAssertEqual(reloaded.customLogoPath, logoPath)

        store.clearPlatformArtwork(.logo, for: "custom-1")
        XCTAssertNil(store.platform(id: "custom-1")?.customLogoPath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: logoPath))
    }

    func testAddingASingleGameLinksItAndSetsItsTitle() async throws {
        let store = LibraryStore()
        let folder = dataDirectory.appendingPathComponent("Elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("my_homebrew_v2 (World).rom")
        try Data("rom".utf8).write(to: file)

        store.addGameFile(file, to: "custom-1", title: "My Homebrew")
        XCTAssertEqual(store.platform(id: "custom-1")?.linkedPaths, [file.path])

        // Wait for the rescan the link triggers.
        for _ in 0..<100 where store.games.isEmpty {
            try await Task.sleep(for: .milliseconds(50))
        }
        let game = try XCTUnwrap(store.games.first { $0.platformID == "custom-1" })
        XCTAssertEqual(game.displayTitle, "My Homebrew")
        XCTAssertEqual(game.primaryItem?.path, file.path)
    }

    func testAddingAHiddenGameUnhidesIt() throws {
        let store = LibraryStore()
        var platform = try XCTUnwrap(store.platform(id: "custom-1"))
        platform.folders = [LibraryFolder(path: dataDirectory.path)]
        let file = dataDirectory.appendingPathComponent("Hidden Game.rom")
        try Data("rom".utf8).write(to: file)
        platform.excludedPaths = [file.path]
        store.updatePlatform(platform)

        store.addGameFile(file, to: "custom-1", title: nil)
        XCTAssertEqual(store.platform(id: "custom-1")?.excludedPaths, [])
    }
}

final class LogoAppearanceTests: XCTestCase {
    /// A transparent image with rectangles of solid colour, like a simple logo.
    private func logo(_ parts: [(NSColor, CGRect)]) -> CGImage {
        let context = CGContext(data: nil, width: 100, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for (color, rect) in parts {
            context.setFillColor(color.cgColor)
            context.fill(rect)
        }
        return context.makeImage()!
    }

    func testBlackWordmarkIsDrawnWhite() {
        let appearance = LogoAppearance.measure(logo([(.black, CGRect(x: 0, y: 10, width: 100, height: 20))]))
        XCTAssertEqual(appearance.treatment, .whiteSilhouette)
    }

    func testColourIconWithBlackTextGetsAGlow() {
        // Like the PlayStation or Mac OS logos: a colourful mark next to black lettering.
        let appearance = LogoAppearance.measure(logo([
            (.systemRed, CGRect(x: 0, y: 0, width: 40, height: 40)),
            (.black, CGRect(x: 45, y: 10, width: 55, height: 20))
        ]))
        XCTAssertEqual(appearance.treatment, .glow)
    }

    func testBrightColourLogoIsLeftAlone() {
        let appearance = LogoAppearance.measure(logo([(.systemYellow, CGRect(x: 0, y: 0, width: 100, height: 40))]))
        XCTAssertEqual(appearance.treatment, .original)
    }

    func testTransparentImageDoesNotCrash() {
        XCTAssertEqual(LogoAppearance.measure(logo([])).treatment, .original)
    }
}
