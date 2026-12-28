import XCTest
@testable import CatSearch

/// The same cases as app/src/test/java/com/catkeyboard/PicksTest.kt.
final class PicksTests: XCTestCase {
    private let none: [String] = []

    func testTheSameWordsBringTheImageBack() {
        var picks = Picks()
        picks.add("a_b", typed: "cat spiral thing")
        XCTAssertEqual(picks.first("cat spiral thing"), ["a_b"])
        XCTAssertEqual(picks.first("thing spiral "), ["a_b"])
        XCTAssertEqual(picks.first("Cat with a SPIRAL"), ["a_b"])
        XCTAssertEqual(picks.first("cat spiral hat"), none)
        XCTAssertEqual(picks.first("cat dizzy"), none)
    }

    func testTheWordEverySearchHasIsNotEnough() {
        var picks = Picks()
        picks.add("a_b", typed: "cat")
        picks.add("c_d", typed: "cat spiral")
        XCTAssertEqual(picks.first("cat"), none)
        XCTAssertEqual(picks.first("cat "), none)
        XCTAssertEqual(picks.first(""), none)
        XCTAssertEqual(picks.lines.count, 1)
        picks.add("e_f", typed: "cat catnip")
        XCTAssertEqual(picks.first("cat"), none)
        XCTAssertEqual(picks.first("cat catn"), ["e_f"])
    }

    func testAnUnfinishedWordGoesByItsFirstLetters() {
        var picks = Picks()
        picks.add("a_b", typed: "cat spiral thing")
        XCTAssertEqual(picks.first("cat sp"), none)
        XCTAssertEqual(picks.first("cat spi"), ["a_b"])
        XCTAssertEqual(picks.first("cat thing spir"), ["a_b"])
        XCTAssertEqual(picks.first("cat spiral t"), ["a_b"]) // one letter says nothing yet
        XCTAssertEqual(picks.first("cat spiral tha"), none)
        XCTAssertEqual(picks.first("cat spira "), none) // finished, and not a word that was typed
    }

    func testAShortWordAloneIsTakenWhole() {
        var picks = Picks()
        picks.add("a_b", typed: "cat ok")
        picks.add("c_d", typed: "cat okay then")
        XCTAssertEqual(picks.first("cat ok"), ["a_b"])
        XCTAssertEqual(picks.first("ok"), ["a_b"])
        XCTAssertEqual(picks.first("cat ok "), ["a_b"])
        XCTAssertEqual(picks.first("cat o"), none)
        XCTAssertEqual(picks.first("cat oka") + picks.first("cat ok"), ["c_d", "a_b"])
        XCTAssertEqual(picks.first("cat then ok"), ["c_d"]) // after another word it is left out
        XCTAssertEqual(picks.first("cat a"), none)
    }

    func testTheNewestPickComesFirst() {
        var picks = Picks()
        picks.add("a_b", typed: "sad rain")
        picks.add("c_d", typed: "sad")
        XCTAssertEqual(picks.first("sad"), ["c_d", "a_b"])
        picks.add("a_b", typed: "sad rain")
        XCTAssertEqual(picks.first("sad"), ["a_b", "c_d"])
        XCTAssertEqual(picks.lines.count, 2)
        XCTAssertEqual(picks.first("rain sad"), ["a_b"])
    }

    func testPicksAreKeptAsLines() {
        var picks = Picks()
        picks.add("a_b", typed: "cat spiral thing")
        picks.add("c_d", typed: "sad")
        XCTAssertEqual(picks.lines, ["c_d\tsad", "a_b\tspiral thing"])
        let again = Picks(picks.lines + ["", "no tab", "\tno id", "e_f\t"])
        XCTAssertEqual(again.lines, picks.lines)
        XCTAssertEqual(again.first("spiral"), ["a_b"])
    }

    func testOnlySoManyAreKeptAndShown() {
        var picks = Picks()
        for i in 1...400 { picks.add("i_\(i)", typed: "word\(i) same") }
        XCTAssertEqual(picks.lines.count, 300)
        XCTAssertEqual(picks.first("word100 "), none)
        XCTAssertEqual(picks.first("word101 "), ["i_101"])
        XCTAssertEqual(picks.first("same"), ["i_400", "i_399", "i_398", "i_397", "i_396", "i_395"])
    }
}
