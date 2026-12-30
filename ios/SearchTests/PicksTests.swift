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

    func testWordsGivenUpFindTheImageTheNextTime() {
        var picks = Picks()
        picks.add("a_b", typed: "cat blank face")
        picks.tried("a_b", typed: "cat stony")
        XCTAssertEqual(picks.first("cat stony"), none) // not chosen with them
        XCTAssertEqual(picks.guessed("cat stony"), ["a_b"])
        XCTAssertEqual(picks.guessed("Stony cat "), ["a_b"])
        XCTAssertEqual(picks.guessed("cat sto"), ["a_b"]) // still being typed
        XCTAssertEqual(picks.guessed("cat st"), none)
        XCTAssertEqual(picks.guessed("cat stony f"), ["a_b"]) // one letter says nothing yet
        XCTAssertEqual(picks.guessed("cat stony face"), none) // more was said: another search
        XCTAssertEqual(picks.guessed("cat stony hat "), none)
        XCTAssertEqual(picks.guessed("cat"), none)
        XCTAssertEqual(picks.guessed(""), none)
        XCTAssertEqual(picks.guessed("cat blank face"), none) // a pick, not a guess
        XCTAssertEqual(picks.lines, ["a_b\tstony\t?", "a_b\tblank face"])
        let again = Picks(picks.lines)
        XCTAssertEqual(again.lines, picks.lines)
        XCTAssertEqual(again.guessed("stony"), ["a_b"])
        XCTAssertEqual(again.first("stony"), none)

        picks.tried("c_d", typed: "cat grumpy fluff")
        XCTAssertEqual(picks.guessed("cat grumpy"), none) // only the whole of what was tried
        XCTAssertEqual(picks.guessed("cat grumpy "), none)
        XCTAssertEqual(picks.guessed("cat grumpy flu"), ["c_d"])
        XCTAssertEqual(picks.guessed("fluff grumpy"), ["c_d"])
        picks.tried("c_d", typed: "cat")
        picks.tried("", typed: "cat fluff")
        XCTAssertEqual(picks.lines.count, 3)
    }

    func testAGuessLastsUntilAnImageIsChosenWithItsWords() {
        var picks = Picks()
        picks.tried("a_b", typed: "cat stony")
        picks.add("a_b", typed: "cat stony") // chosen with them: a pick like any other
        XCTAssertEqual(picks.guessed("cat stony"), none)
        XCTAssertEqual(picks.first("cat stony"), ["a_b"])
        XCTAssertEqual(picks.lines, ["a_b\tstony"])

        picks.tried("c_d", typed: "cat fluff")
        picks.add("e_f", typed: "fluff cat") // another image chosen with them: the guess was wrong
        XCTAssertEqual(picks.guessed("cat fluff"), none)
        XCTAssertEqual(picks.first("cat fluff"), ["e_f"])

        picks.tried("c_d", typed: "cat odd")
        picks.add("e_f", typed: "cat odd one") // other words: nothing new is known about the guess
        XCTAssertEqual(picks.guessed("cat odd"), ["c_d"])
        picks.tried("g_h", typed: "odd cat") // given up again, for another image: the latest guess
        XCTAssertEqual(picks.guessed("cat odd"), ["g_h"])
        picks.tried("e_f", typed: "cat one") // these words find it as it is
        XCTAssertEqual(picks.guessed("cat one"), none)
        XCTAssertEqual(picks.first("cat one"), ["e_f"])
    }

    func testAGuessGoesAfterTheFirstThree() {
        let found = (1...20).map { "i\($0)" }
        XCTAssertEqual(Array(Picks.withGuesses(found, ["x"]).prefix(5)), ["i1", "i2", "i3", "x", "i4"])
        XCTAssertEqual(Picks.withGuesses(found, ["x"]).count, 21)
        XCTAssertEqual(Picks.withGuesses(found, ["i7"]), found) // on the first screen by itself
        XCTAssertEqual(Picks.withGuesses(found, []), found)
        let moved = Picks.withGuesses(found, ["i15", "x", "i2"])
        XCTAssertEqual(Array(moved.prefix(6)), ["i1", "i2", "i3", "i15", "x", "i4"])
        XCTAssertEqual(moved.count, 21) // moved up, not shown twice
        XCTAssertEqual(Picks.withGuesses(["i1"], ["x"]), ["i1", "x"])
        XCTAssertEqual(Picks.withGuesses([], ["x"]), ["x"])
    }

    func testASearchLookedAtAndTakenBackIsATry() {
        var tries = Tries()
        var at = 0
        func type(_ text: String, wait: Int = 200) {
            at += wait
            tries.typed(text, at: at)
        }
        for n in 1...9 { type(String("cat stony".prefix(n))) }
        tries.shown("cat stony", ids: ["x_1", "x_2"])
        type("cat ston", wait: 3000) // looked at, then taken back
        for n in stride(from: 7, through: 4, by: -1) { type(String("cat stony".prefix(n))) }
        for n in 5...14 { type(String("cat blank face".prefix(n))) }
        tries.shown("cat blank face", ids: ["a_b", "x_1"])
        XCTAssertEqual(tries.before("a_b"), ["cat stony"])
        XCTAssertEqual(tries.before("x_1"), none) // it showed that one: something else was wanted
        tries.clear()
        XCTAssertEqual(tries.before("a_b"), none)
    }

    func testWhatWasNotLookedAtIsNoTry() {
        var tries = Tries()
        tries.typed("cat sda", at: 0)
        tries.shown("cat sda", ids: ["x_1"])
        tries.typed("cat sd", at: 400) // a slip put right at once
        tries.typed("cat s", at: 600)
        tries.typed("cat sa", at: 800)
        tries.typed("cat sad", at: 1000)
        tries.shown("cat sad", ids: ["x_2"])
        tries.typed("cat sad ", at: 5000) // a space gives nothing up
        tries.typed("cat sad face", at: 9000) // nor does saying more
        tries.shown("cat sad face ", ids: ["x_3"])
        XCTAssertEqual(tries.before("a_b"), none)
        tries.typed("", at: 12000) // cleared after a look
        XCTAssertEqual(tries.before("a_b"), ["cat sad face"])
        tries.typed("cat grin", at: 13000)
        tries.typed("", at: 20000) // its results never came: there was nothing to look at
        XCTAssertEqual(tries.before("a_b"), ["cat sad face"])
    }

    func testOnlyTheLastFewTriesAreKept() {
        var tries = Tries()
        var at = 0
        for word in ["one", "two", "three", "two", "four"] {
            at += 5000
            tries.typed("cat \(word)", at: at)
            tries.shown("cat \(word)", ids: ["x_\(word)"])
            at += 5000
            tries.typed("", at: at)
        }
        XCTAssertEqual(tries.before("a_b"), ["cat four", "cat two", "cat three"])
        XCTAssertEqual(tries.before("x_four"), ["cat two", "cat three"])
    }
}
