import XCTest
@testable import CatSearch

/// The same cases as app/src/test/java/com/catkeyboard/EmojiIndexTest.kt.
final class EmojiIndexTests: XCTestCase {
    private static let index: EmojiIndex = {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("app/src/main/assets/kitchen.bin")
        return try! EmojiIndex(data: Data(contentsOf: file))
    }()

    private var index: EmojiIndex { Self.index }
    private let cat = "1f431"
    private let fire = "1f525"

    private func uses(_ combo: Combo, _ code: String) -> Bool {
        combo.left == code || combo.right == code
    }

    /// Where the cat image made with `other` lands in the results, or -1.
    private func place(_ query: String, _ other: String) -> Int {
        index.search(query).firstIndex { uses($0, cat) && uses($0, other) } ?? -1
    }

    func testSingleWordPutsTheExactEmojiFirst() {
        let found = index.search("cat")
        XCTAssertGreaterThan(found.count, 50)
        XCTAssertTrue(found.prefix(50).allSatisfy { uses($0, cat) })
    }

    func testPlusRequiresBothInEitherOrder() throws {
        for q in ["cat + fire", "fire+cat", "cat fire"] {
            let top = try XCTUnwrap(index.search(q).first)
            XCTAssertTrue(uses(top, cat) && uses(top, fire), "\(q) gave \(top)")
        }
    }

    func testUnfinishedPlusStillSearchesTheFirstWord() {
        XCTAssertEqual(index.search("cat"), index.search("cat + "))
    }

    func testMultiWordNamesCountAsOneEmoji() throws {
        XCTAssertTrue(uses(try XCTUnwrap(index.search("four leaf clover").first), "1f340"))
    }

    func testMoodsAndPrefixesMatch() {
        XCTAssertFalse(index.search("sad").isEmpty)
        XCTAssertFalse(index.search("ca").isEmpty)
    }

    func testNonsenseAndBlankFindNothing() {
        for q in ["", " ", "+", "zzzzqq", "cat + zzzzqq"] {
            XCTAssertTrue(index.search(q).isEmpty, q)
        }
    }

    func testFindKeepsOrder() {
        let ids = Array(index.search("cat", limit: 3).map(\.id).reversed())
        XCTAssertEqual(ids, index.find(ids).map(\.id))
    }

    func testUrlsHandleMultiPartCodepoints() {
        XCTAssertEqual(
            "https://www.gstatic.com/android/keyboard/emojikitchen/20201001/u2764-ufe0f/u2764-ufe0f_u1f431.png",
            Combo(left: "2764-fe0f", right: cat, date: "20201001", label: "").url.absoluteString
        )
    }

    func testDescriptionsOfThePictureMatch() {
        let expected = [
            "crying cat": "1f62d",
            "cat that cries": "1f622",
            "a cat wearing a crown": "1f451",
            "burning kitty": "1f525",
            "cowboy cat": "1f920",
            "cat with sunglasses": "1f60e",
            "purple evil cat": "1f608",
            "farmer cat": "1f69c",
            "cat dancing disco": "1faa9",
            "mermaid": "1f41f",
            "tuxedo cat": "1f427",
            "blue paw prints": "1f463",
            "cat hugs": "1f917",
            "kitten reading a book": "1f4da",
            "cat stuck in a box": "1faa4",
        ]
        for (q, other) in expected {
            XCTAssertTrue((0...9).contains(place(q, other)), "\(q) put it at \(place(q, other))")
        }
    }

    func testClosestLooksComeFirst() {
        let q = "cat with a smile"
        let smile = place(q, "1f604")
        let smirk = place(q, "1f60f")
        let frown = place(q, "2639-fe0f")
        XCTAssertTrue(smile >= 0 && smile < smirk && smirk < frown, "smile \(smile), smirk \(smirk), frown \(frown)")
        // Everything before the smirk is a cat whose description mentions smiling.
        XCTAssertTrue(index.search(q).prefix(max(smirk, 0)).allSatisfy { uses($0, cat) })
    }

    func testWordsThatMatchNothingDoNotHideTheRest() {
        let found = index.search("cat riding a zzzzqq")
        XCTAssertGreaterThan(found.count, 50)
        XCTAssertTrue(found.prefix(50).allSatisfy { uses($0, cat) })
    }

    func testWordEndingsDoNotMatter() {
        for group in ["smile smiles smiling", "cry cries crying cried", "eye eyes",
                      "hug hugs hugging", "kiss kisses kissing", "dance dancing"] {
            XCTAssertEqual(Set(group.split(separator: " ").map { EmojiIndex.stem(String($0)) }).count, 1, group)
        }
    }
}
