import SwiftUI
import XCTest
@testable import GameBrowser

final class ConsoleNavigationTests: XCTestCase {
    private let titles = ["007 Racing", "Ape Escape", "Alundra", "Crash Bandicoot", "Crash Team Racing", "Final Fantasy IX", "Final Fantasy VII", "Tekken 3", "Échec Game"]

    func testNextLetterJumpsToTheNextGroup() {
        XCTAssertEqual(GameListNavigation.letterJump(titles: titles, from: 0, forward: true), 1, "# → A")
        XCTAssertEqual(GameListNavigation.letterJump(titles: titles, from: 1, forward: true), 3, "A → C")
        XCTAssertEqual(GameListNavigation.letterJump(titles: titles, from: 3, forward: true), 5, "C → F")
        XCTAssertEqual(GameListNavigation.letterJump(titles: titles, from: 7, forward: true), 8, "T → E (accent folded)")
        XCTAssertNil(GameListNavigation.letterJump(titles: titles, from: 8, forward: true))
    }

    func testPreviousLetterGoesToGroupStartThenPreviousGroup() {
        XCTAssertEqual(GameListNavigation.letterJump(titles: titles, from: 6, forward: false), 5, "middle of F → start of F")
        XCTAssertEqual(GameListNavigation.letterJump(titles: titles, from: 5, forward: false), 3, "start of F → start of C")
        XCTAssertEqual(GameListNavigation.letterJump(titles: titles, from: 1, forward: false), 0, "A → #")
        XCTAssertNil(GameListNavigation.letterJump(titles: titles, from: 0, forward: false))
    }

    func testEmptyListHasNoJump() {
        XCTAssertNil(GameListNavigation.letterJump(titles: [], from: 0, forward: true))
    }

    func testDotRailSpreadsEveryGameOverTheHeightWhenTheyFit() {
        let layout = GameDotRail.layout(count: 17, selectedIndex: 3, availableHeight: 1000)
        XCTAssertEqual(layout.range, 0..<17)
        XCTAssertFalse(layout.isTrimmed)
        XCTAssertEqual(layout.spacing, 1000 / 17, accuracy: 0.001)

        let few = GameDotRail.layout(count: 2, selectedIndex: 0, availableHeight: 1000)
        XCTAssertEqual(few.spacing, GameDotRail.maximumSpacing, "a couple of games shouldn't be flung to the screen edges")
    }

    func testDotRailWindowsLongListsAroundTheSelection() {
        let height = GameDotRail.minimumSpacing * 50
        let middle = GameDotRail.layout(count: 500, selectedIndex: 250, availableHeight: height)
        XCTAssertTrue(middle.isTrimmed)
        XCTAssertEqual(middle.range.count, 50)
        XCTAssertTrue(middle.range.contains(250))
        XCTAssertEqual(middle.range.lowerBound, 225)

        XCTAssertEqual(GameDotRail.layout(count: 500, selectedIndex: 0, availableHeight: height).range, 0..<50)
        XCTAssertEqual(GameDotRail.layout(count: 500, selectedIndex: 499, availableHeight: height).range, 450..<500)
        XCTAssertEqual(GameDotRail.layout(count: 0, selectedIndex: 0, availableHeight: height).range, 0..<0)
    }

    func testKeyboardMapping() {
        XCTAssertEqual(ConsoleKeyMap.action(for: .return, characters: "\r"), .select)
        XCTAssertEqual(ConsoleKeyMap.action(for: .escape, characters: ""), .back)
        XCTAssertEqual(ConsoleKeyMap.action(for: .tab, characters: "\t"), .menu)
        XCTAssertEqual(ConsoleKeyMap.action(for: KeyEquivalent("F"), characters: "F"), .favorite)
        XCTAssertEqual(ConsoleKeyMap.action(for: KeyEquivalent("]"), characters: "]"), .nextLetter)
        XCTAssertNil(ConsoleKeyMap.action(for: KeyEquivalent("z"), characters: "z"))
    }
}
