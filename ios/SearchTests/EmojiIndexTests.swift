import XCTest
@testable import CatSearch

/// The same cases as app/src/test/java/com/catkeyboard/EmojiIndexTest.kt.
final class EmojiIndexTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static let index: EmojiIndex = {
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
        for q in ["", " ", "+", "zzzzqq"] {
            XCTAssertTrue(index.search(q).isEmpty, q)
        }
    }

    func testFindKeepsOrder() {
        let ids = Array(index.search("cat", limit: 3).map(\.id).reversed())
        XCTAssertEqual(ids, index.find(ids).map(\.id))
    }

    func testDescribingAnImageFindsItAndOthersLikeIt() throws {
        let angel = try XCTUnwrap(index.search("cat halo").first { uses($0, "1f607") })
        XCTAssertEqual(index.describe(angel), "angel cat")
        let found = Array(index.search(index.describe(angel)).prefix(5))
        XCTAssertTrue(found.contains(angel))
        XCTAssertTrue(found.contains { $0 != angel && uses($0, cat) }) // the cat on a cloud is an angel too
        // An image with no description of its own is described by its two emojis.
        let plain = try XCTUnwrap(index.search("lion + fire").first)
        XCTAssertEqual(index.search(index.describe(plain)).first, plain)
    }

    func testALongPressShowsTheImagesMostLikeOne() throws {
        /// The cat images most like the one made with `code`, each as its other emoji.
        func like(_ code: String) throws -> [String] {
            let image = try XCTUnwrap(index.find(["\(cat)_\(code)", "\(code)_\(cat)"]).first)
            return index.similar(image).map { $0.left == cat ? $0.right : $0.left }
        }
        // The image itself, then others of its kind, the ones that look most like it first.
        let pizza = try like("1f355")
        XCTAssertEqual(pizza.first, "1f355")
        XCTAssertEqual(Set(pizza).count, 31)
        XCTAssertEqual(Set(pizza[1..<5]), ["1f9c0", "1f35e", "1f32d", "1f357"]) // cheese, bread, hot dog, drumstick
        let sob = try like("1f62d")
        XCTAssertTrue(Set(sob[1..<4]).isSuperset(of: ["1f622", "1f602"])) // sobbing: crying, tears of joy
        let hearts = try like("1f60d")
        XCTAssertTrue(Set(hearts[1..<3]).isSuperset(of: ["1f929", "1f970"])) // heart eyes: star eyes, hearts around
        let up = try like("1f199")
        XCTAssertEqual(Array(up[1..<3]), ["1f197", "1f195"]) // the word UP: OK, NEW
        let rocket = try like("1f680")
        XCTAssertTrue(rocket[1..<4].contains("1f6f8")) // rocket: flying saucer
        // An image with no description of its own has none: the search for its words finds them.
        let plain = try XCTUnwrap(index.search("lion + fire").first)
        XCTAssertTrue(index.similar(plain).isEmpty)
    }

    func testAWordThatSaysWhatIsMissing() {
        // A "-less" word that no list has is read as "without" the thing.
        XCTAssertEqual(index.search("hatless cat"), index.search("cat without hat"))
        XCTAssertEqual(index.search("wingless"), index.search("cat without wing"))
        XCTAssertFalse(index.search("cat starless").prefix(10).contains { uses($0, "2b50") || uses($0, "1f31f") })
        // One that a list has means what it says there.
        XCTAssertEqual(place("cat heartless", "1f976"), 0)
        XCTAssertEqual(place("mouthless cat", "1f636"), 0)
        XCTAssertEqual(place("cat useless", "1f5d1-fe0f"), 0)
    }

    func testAShadeIsTheColour() {
        let blue = Array(index.search("blue cat").prefix(5))
        for q in ["navy cat", "bluish cat", "baby blue cat"] {
            XCTAssertEqual(Array(index.search(q).prefix(5)), blue, q)
        }
        XCTAssertEqual(Array(index.search("maroon cat").prefix(5)), Array(index.search("red cat").prefix(5)))
        // The word in front says which shade, not what else is in the picture: no hot face.
        XCTAssertEqual(place("hot pink cat", "1f47e"), 0)
        XCTAssertFalse(index.search("hot pink cat").prefix(5).contains { uses($0, "1f975") })
    }

    func testAFaceMadeOfLetters() {
        XCTAssertEqual(place("cat xp", "1f61d"), 0)
        XCTAssertEqual(place("cat uwu", "1f60a"), 0)
        // Typed apart, as the keys have no symbols to hold a face together.
        XCTAssertEqual(place("cat t t", "1f62d"), 0)
        XCTAssertEqual(place("cat n n", "1f60a"), 0)
        // The name of a chat emote.
        XCTAssertEqual(place("cat monkas", "1f630"), 0)
    }

    func testAThingSaidByWhatItDoes() {
        // Nothing in the picture is a fridge: it is what a magnet is found on.
        XCTAssertEqual(place("cat fridge", "1f9f2"), 0)
        XCTAssertEqual(place("cat thing that sticks to the fridge", "1f9f2"), 0)
        XCTAssertEqual(place("cat thing you hit a nail with", "1f6e0-fe0f"), 0)
        XCTAssertEqual(place("cat wags its tail", "1f436"), 0)
        XCTAssertEqual(place("cat blubber", "1f433"), 0)
        // The sloth and the bat, in either order.
        XCTAssertTrue((0...1).contains(place("cat animal that hangs upside down", "1f9a5")))
        XCTAssertTrue((0...1).contains(place("cat animal that hangs upside down", "1f987")))
        // "draw" is also how an image is drawn, and a "ring" is also a halo.
        XCTAssertEqual(place("cat thing you draw with", "1f58d-fe0f"), 0)
        XCTAssertEqual(place("cat thingy that rings", "1f514"), 0)
    }

    func testWhatHappenedSaidForHowItFeels() {
        // The face is wanted, not the things in the words: no picture has a lego or a router.
        XCTAssertEqual(place("cat when you step on lego", "1f631"), 0)
        XCTAssertEqual(place("cat when the wifi goes down", "1f621"), 0)
        XCTAssertEqual(place("cat when the vacuum comes out", "1f631"), 0)
        XCTAssertEqual(place("cat when you need coffee", "2615"), 0)
        // A saying written plainly is the same with another ending.
        XCTAssertEqual(place("cat game crashes", "1f621"), 0)
        XCTAssertEqual(place("cat when the game crashed", "1f621"), 0)
        // "ate my leftovers" is also there as the other person says it ...
        XCTAssertEqual(place("cat ate my leftovers", "1f621"), 0)
        XCTAssertEqual(place("cat when someone ate your leftovers", "1f621"), 0)
        // ... but two words are not: "im in" is a yes, and "you are in love" has no yes in it.
        XCTAssertEqual(place("cat im in", "1f44d"), 0)
        XCTAssertFalse((0...9).contains(place("cat when you are in love", "1f44d")))
    }

    func testTheWrongNameForTheRightKind() {
        // A name no image has finds the images of its kind: the big cats, the vegetables.
        XCTAssertEqual(place("cat jaguar", "1f42f"), 0)
        XCTAssertEqual(place("cat gazelle", "1f98c"), 0)
        XCTAssertEqual(place("cat boat", "1f30a"), 0)
        XCTAssertTrue((0...5).contains(place("cat lettuce", "1f955")))
        // The dictionary lists the plant before what is picked from it: a peach is a fruit
        // before it is a tree, and a tuna a fish before it is a prickly pear.
        XCTAssertTrue((0...9).contains(place("cat peach", "1f352")))
        XCTAssertEqual(place("cat tuna", "1f41f"), 0)
        // A word the dictionary explains is that before it is another word with a new ending:
        // a sparrow is a bird, not a sparkle.
        XCTAssertEqual(place("cat sparrow", "1f426"), 0)
    }

    func testAWordThatIsSaidLikeTheOneMeant() {
        // A real word is no misspelling to mend, but it may be the wrong one of two that sound
        // the same. A saying with such a word in it is still that saying.
        XCTAssertEqual(place("cat good mourning", "1f31e"), 0)
        XCTAssertEqual(place("cat peak a boo", "1fae3"), 0)
        XCTAssertEqual(place("cat bare with me", "1f43b"), 0)
        XCTAssertEqual(place("cat heart brake", "1f494"), 0)
        XCTAssertEqual(place("cat waist basket", "1f5d1-fe0f"), 0)
        XCTAssertTrue((0...2).contains(place("cat high heals", "1f460")))
        // A word that means something itself means that first: mourning is grief before it
        // is the morning, and a pear a fruit before it is a pair.
        XCTAssertEqual(place("cat in mourning", "1f62d"), 0)
        XCTAssertFalse((0...9).contains(place("cat mourning", "1f31e")))
        XCTAssertTrue((0...2).contains(place("cat knew it", "1f60f")))
    }

    func testAFormThatNoEndingGivesAway() {
        // "Ate" is "eat" as surely as "eats" is, and "mice" are "mouse": forms.txt has the
        // forms that follow no rule, and the "-er" and "-est" of a describing word.
        XCTAssertEqual(place("cat won", "1f3c6"), 0)
        XCTAssertEqual(place("cat slept all day", "1f634"), 0)
        XCTAssertEqual(place("cat went to bed", "1f634"), 0)
        XCTAssertEqual(place("cat found it", "1f50e"), 0)
        XCTAssertEqual(place("cat froze", "1f976"), 0)
        XCTAssertEqual(place("cat with mice", "1f42d"), 0)
        XCTAssertEqual(place("cat and geese", "1fabf"), 0)
        XCTAssertEqual(place("cat and cacti", "1f335"), 0)
        XCTAssertEqual(place("cat slowest", "1f422"), 0)
        XCTAssertEqual(place("cat coldest", "1f976"), 0)
        // A form that says what state a thing is in is left to mean that: dying is not the
        // die of a game, nor "lit" a light, nor "gone" to go, nor "best" merely good.
        XCTAssertEqual(place("cat dying", "1f923"), 0)
        XCTAssertFalse((0...9).contains(place("cat dying", "1f3b2")))
        XCTAssertTrue((0...2).contains(place("cat lit", "1f525")))
        XCTAssertTrue((0...2).contains(place("cat gone", "1fae5")))
        XCTAssertTrue((0...2).contains(place("cat best", "1f947")))
    }

    func testACommonWordIsNoMisspelling() {
        // A common word that a list explains is the word that was meant: "hell" is not
        // "hello", a sink is not sick, depth not death, nor a president a present.
        XCTAssertEqual(place("cat hell", "1f525"), 0)
        XCTAssertEqual(place("cat famed", "1f929"), 0)
        XCTAssertFalse((0...9).contains(place("cat sink", "1f922")))
        XCTAssertFalse((0...9).contains(place("cat depth", "1f480")))
        XCTAssertFalse((0...9).contains(place("cat president", "1f381")))
        XCTAssertTrue((0...2).contains(place("cat president", "1f451")))
        XCTAssertFalse((0...9).contains(place("cat smog", "1f60f")))
        // What is no word is still mended.
        XCTAssertEqual(place("cat sikc", "1f922"), 0)
        XCTAssertTrue((0...2).contains(place("cat presnt", "1f381")))
    }

    func testAWordMadeFromAnother() {
        // "Judgment" is made from "judge" and "confidence" goes with "confident", though no
        // ending the search knows says so: derived.txt has such words, and their own forms.
        XCTAssertEqual(place("cat judgment", "2696-fe0f"), 0)
        XCTAssertEqual(place("cat judgments", "2696-fe0f"), 0)
        XCTAssertEqual(place("cat argue", "1f5ef-fe0f"), 0)
        XCTAssertEqual(place("cat argued", "1f5ef-fe0f"), 0)
        XCTAssertEqual(place("cat confidence", "1f60e"), 0)
        XCTAssertEqual(place("cat intelligence", "1f913"), 0)
        XCTAssertEqual(place("cat curiosity", "1f9d0"), 0)
        XCTAssertEqual(place("cat invade", "1f47e"), 0)
        XCTAssertEqual(place("cat evolve", "1f9ec"), 0)
        XCTAssertEqual(place("cat skier", "1f3bf"), 0)
        XCTAssertTrue((0...2).contains(place("cat traveler", "1f9f3")))
        // Not where the other word is a different thing: treatment is no treat to eat, and a
        // pianist stays a musician, since no image has a cat at a piano.
        XCTAssertEqual(place("cat treatment", "1f637"), 0)
        XCTAssertTrue((0...9).contains(place("cat pianist", "1f3b6")))
    }

    func testASlipOfTheSpaceBar() {
        // The keys c, v, b, n and m are right above the space bar. One of them typed for the
        // space leaves two words with a letter between them ...
        XCTAssertEqual(place("catnworried", "1f61f"), 0)
        XCTAssertEqual(place("cat withbhearts for eyes", "1f60d"), 0)
        XCTAssertEqual(place("cat insidebflames", "1f525"), 0)
        XCTAssertEqual(place("cat goldmcrown", "1f451"), 0)
        XCTAssertEqual(place("redbsos cat", "1f198"), 0)
        // Two words of the index around such a key say more than a likeness to one word or a
        // way to cut three words out: not "cat crab bit", nor the saying one slip from "catdog".
        XCTAssertEqual(place("catcrabbit", "1f430"), 0)
        XCTAssertEqual(place("catbrobot face", "1f916"), 0)
        XCTAssertEqual(place("catmdog", "1f436"), 0)
        XCTAssertEqual(place("catbfish", "1f41f"), 0)
        XCTAssertEqual(place("catonfire", "1f525"), 0)
        // ... and the space bar hit for one of them leaves a word in two pieces.
        XCTAssertEqual(place("cat s ile", "1f604"), 0)
        XCTAssertEqual(place("cat ca dy", "1f36c"), 0)
        XCTAssertEqual(place("cat rai bow", "1f308"), 0)
        XCTAssertEqual(place("cat pu pkin", "1f383"), 0)
        XCTAssertEqual(place("cat mo key", "1f435"), 0)
        XCTAssertEqual(place("cat thu der", "1f329-fe0f"), 0)
        XCTAssertEqual(place("cat foot all", "1f3c8"), 0)
        // Pieces that fit two words mean either: a bag, or a bang.
        XCTAssertEqual(place("cat ba g", "1fae9"), 0)
        XCTAssertEqual(place("cat ba g", "1f4a5"), 1)
        // Two words stay two, and so does a word with the start of the next: "cat hed" is on
        // its way to the hedgehog and is not "catched", "or it" is not "orbit".
        XCTAssertEqual(place("cat hed", "1f994"), 0)
        XCTAssertEqual(place("cat pic or it did not happen", "1f4f7"), 0)
        XCTAssertEqual(place("cat e i e i o", "1f69c"), 0)
    }

    func testTheBackspaceKeyForTheSpaceBar() {
        // The backspace key is above the right end of the space bar. Hit for the space, it
        // takes the last letter of the word before: "cat worried" comes out as "caworried".
        XCTAssertEqual(place("caworried", "1f61f"), 0)
        XCTAssertEqual(place("cawith heart eyes", "1f60d"), 0)
        XCTAssertEqual(place("cat wearinsunglasses", "1f60e"), 0)
        XCTAssertEqual(place("cat smilinwith halo", "1f607"), 0)
        // The word may have been one of several: a gold crown, or a golf one.
        XCTAssertEqual(place("cat golcrown", "1f451"), 1)
        // One word misspelt stays one word: a "suprize" is no "sun prize".
        XCTAssertEqual(place("cat suprize", "1f62e"), 0)
    }

    func testTheSpaceBarAKeystrokeOff() {
        // The space bar hit a keystroke too soon leaves the last letter of a word with the
        // next one, and most searches begin with "cat": "ca tworried".
        XCTAssertEqual(place("ca tworried", "1f61f"), 0)
        XCTAssertEqual(place("ca tmask", "1f637"), 0)
        XCTAssertEqual(place("ca tsos", "1f198"), 0)
        XCTAssertEqual(place("ca thot spring", "2668-fe0f"), 0)
        XCTAssertEqual(place("cat wit hhearts for eyes", "1f60d"), 0)
        XCTAssertEqual(place("cat stuck ou ttongue closed eyes", "1f61d"), 0)
        // ... and a keystroke too late leaves a word with the first letter of the next.
        XCTAssertEqual(place("catw orried", "1f61f"), 0)
        XCTAssertEqual(place("smilingc at with halo", "1f607"), 0)
        XCTAssertEqual(place("cat goldc rown", "1f451"), 0)
        // Where what was typed is a word too, it may be either: "ca train" is a cat and
        // rain, or a cat and a train.
        XCTAssertEqual(place("ca train", "1f327-fe0f"), 0)
        XCTAssertEqual(place("ca train", "1f682"), 1)
        // A word still being typed is left alone: "cat sto" is on its way to the stop sign
        // and is not "cats to".
        XCTAssertEqual(place("cat sto", "1f6d1"), 1)
    }

    func testTypedInHaste() {
        // A short word with a slip in it. So many short words are one slip from each other
        // that only what no list has is mended, and only by the likeliest slips: two letters
        // the wrong way round ...
        XCTAssertEqual(place("cat dgo", "1f436"), 0)
        XCTAssertEqual(place("cat ocw", "1f42e"), 0)
        XCTAssertEqual(place("cat olw", "1f989"), 0)
        XCTAssertEqual(place("cat cyr", "1f622"), 0)
        // ... a letter left out ...
        XCTAssertEqual(place("cat lck", "1f512"), 0)
        XCTAssertEqual(place("cat blb", "1f4a1"), 0)
        XCTAssertEqual(place("cat msk", "1f637"), 0)
        XCTAssertEqual(place("cat pg", "1f437"), 0)
        // ... or a letter twice.
        XCTAssertEqual(place("cat joyy", "1f602"), 0)
        XCTAssertEqual(place("cat bbee", "1f41d"), 0)
        XCTAssertEqual(place("cat crry", "1f622"), 0)
        // ... or the key beside one of its letters, pressed along with it.
        XCTAssertEqual(place("cat dogf", "1f436"), 0)
        XCTAssertEqual(place("cat joyu", "1f602"), 0)
        XCTAssertEqual(place("cat owlk", "1f989"), 0)
        // A name with a slip in more than one of its words is still the name.
        XCTAssertEqual(place("cat herat eyrs", "1f60d"), 0)
        XCTAssertEqual(place("cat oepn muoth", "1f62e"), 0)
        XCTAssertEqual(place("cat stuxk out tingue", "1f61b"), 0)
        // A little word misspelt is the little word, and left out as it is: "wiht" is not a
        // white cat, "witth" before another word is no witch.
        XCTAssertEqual(place("cat wiht sunglasses", "1f60e"), 0)
        XCTAssertEqual(place("cat witth a crown", "1f451"), 0)
        XCTAssertEqual(place("cat holdng a balloon", "1f388"), 0)
        XCTAssertEqual(place("cat face wiht monocle", "1f9d0"), 0)
        XCTAssertEqual(place("cat frame wtih picture", "1f5bc-fe0f"), 0)
        // "wth" between other words is "with" with a letter left out; on its own it is said
        // in astonishment.
        XCTAssertEqual(place("cat face wth monocle", "1f9d0"), 0)
        XCTAssertEqual(place("cat wth", "1f632"), 0)
        // The last word may still be being typed, and no little word ends a search.
        XCTAssertEqual(place("cat witth", "1fa84"), 0)
    }

    func testOnlyTheConsonants() {
        // A word with only its consonants, as a text typed fast has them.
        XCTAssertEqual(place("cat drgn", "1f409"), 0)
        XCTAssertEqual(place("cat pzz", "1f355"), 0)
        XCTAssertEqual(place("cat fsh", "1f41f"), 0)
        XCTAssertEqual(place("cat sml", "1f604"), 0)
        XCTAssertEqual(place("cat bnn", "1f34c"), 0)
        // A doubled letter may be there twice or once.
        XCTAssertEqual(place("cat blln", "1f388"), 0)
        XCTAssertEqual(place("cat bln", "1f388"), 0)
        // More than one word of a search may be so.
        XCTAssertEqual(place("cat hldng a blln", "1f388"), 0)
        XCTAssertEqual(place("cat wth hrts fr eys", "1f60d"), 0)
        // Some list has many such letters as the short name of something, a degree or a show:
        // here they are the llama and the pawn.
        XCTAssertEqual(place("cat llm", "1f999"), 0)
        XCTAssertEqual(place("cat pwn", "265f-fe0f"), 0)
        // What the letters are known to say comes first still.
        XCTAssertEqual(place("cat brb", "231a"), 0)
        XCTAssertEqual(place("cat txt", "1f4f1"), 0)
    }

    func testMadeToBeTheOtherThing() {
        // "Dressed as", "in a ... costume", "pretending to be": the cat mixed with the thing named,
        // whether or not it looks dressed up there.
        XCTAssertEqual(place("cat dressed as a ghost", "1f47b"), 0)
        XCTAssertEqual(place("cat dressed up as a dragon", "1f409"), 0)
        XCTAssertEqual(place("cat in a ghost costume", "1f47b"), 0)
        XCTAssertEqual(place("cat disguised as a ghost", "1f47b"), 0)
        XCTAssertEqual(place("cat acting like a dog", "1f436"), 0)
        XCTAssertEqual(place("cat pretending to be a dog", "1f436"), 0)
        // The thing need not be an emoji's own name.
        XCTAssertEqual(place("cat dressed as a pumpkin", "1f383"), 0)
        XCTAssertEqual(place("cat dressed as a martian", "1f47d"), 0)
        XCTAssertEqual(place("cat in a tuxedo suit", "1f427"), 0)
        // Words that say the two are one thing.
        XCTAssertEqual(place("cat that looks like a rock", "1faa8"), 0)
        XCTAssertEqual(place("the cat rock one", "1faa8"), 0)
        XCTAssertEqual(place("rock shaped cat", "1faa8"), 0)
        XCTAssertEqual(place("imp but its a cat", "1f47f"), 0)
        // With nothing named, dressed up is every cat that is, and a word that only describes
        // the clothes names nothing.
        XCTAssertEqual(place("cat dressed up", "1f460"), 0)
        XCTAssertEqual(place("cat in a costume", "2b50"), 0)
        XCTAssertEqual(place("cat dressed nicely", "1fa70"), 0)
        // "Up" after such a word is not the UP! sign.
        XCTAssertGreaterThan(place("cat dressed up", "1f199"), 9)
        XCTAssertGreaterThan(place("cat acting up", "1f199"), 9)
    }

    func testASearchForACatIsForAnImageWithACat() {
        // Images that fit the other words and have no cat used to fill the first screen: a
        // pizza asleep, the paw prints asleep (which "cat" and "dog" both find).
        XCTAssertEqual(place("cat sleeping on a pizza", "1f355"), 0)
        XCTAssertEqual(place("cat sleeping on a pizza", "1f634"), 1)
        XCTAssertEqual(place("cat sleeping with a dog", "1f436"), 0)
        XCTAssertEqual(place("cat sleeping in a taxi", "1f695"), 0)
        XCTAssertTrue((0...9).contains(place("cat sleeping on a cloud", "2601-fe0f")))
        XCTAssertTrue((0...9).contains(place("cat sleeping on a rock", "1faa8")))
        XCTAssertTrue((0...9).contains(place("cat riding a tornado", "1f32a-fe0f")))
        XCTAssertEqual(place("cat soccer field", "26bd"), 0)
        XCTAssertEqual(place("cat striped in many colours", "1f42f"), 0)
        let searches = [
            "cat sleeping on a pizza", "cat sleeping on a cloud", "cat stuck in a tornado",
            "cat riding a tornado", "cat sleeping with a dog", "kitten sleeping on a pizza",
        ]
        for q in searches {
            XCTAssertTrue(index.search(q).prefix(10).allSatisfy { uses($0, cat) }, q)
        }
        // The cat of a saying is still a cat, and the saying means what it did.
        XCTAssertEqual(place("cat nap", "1f634"), 0)
        XCTAssertEqual(place("cool cat", "1f60e"), 0)
        XCTAssertEqual(place("big cat", "1f42f"), 0)
        // A search that does not say "cat" is as it was: the pizza made with a sleeper, and
        // no cat put before it.
        XCTAssertFalse(index.search("sleeping pizza").prefix(5).contains { uses($0, cat) })
    }

    func testDoubtIsAboutTheSearchNotTheImage() {
        // Said by someone not sure of what they describe: the search is what it was without
        // it. ("right" was an arrow, "similar" a question mark, "i forget" a forgetful face.)
        let plain = Array(index.search("cat with a hat").prefix(10))
        let unsure = [
            "cat with a hat if i remember right", "cat with a hat or something similar",
            "pretty sure it was a cat with a hat", "i dont remember exactly but cat with a hat",
            "from what i remember cat with a hat", "i want to say cat with a hat",
            "cat with a hat cant think of the name", "cat with a hat whatever its called",
            "cat with a hat more or less", "cat with a hat roughly", "cat with a hat iirc",
        ]
        for q in unsure {
            XCTAssertEqual(Array(index.search(q).prefix(10)), plain, q)
        }
        XCTAssertEqual(Array(index.search("cat sad i forget the rest").prefix(10)), Array(index.search("cat sad").prefix(10)))
        // Doubt that is an image on its own is left out only when it is said last ...
        for q in ["cat with a hat i forget", "cat with a hat i dont know", "cat with a hat not sure"] {
            XCTAssertEqual(Array(index.search(q).prefix(10)), plain, q)
        }
        // ... and is the description alone, or before what it is about.
        XCTAssertEqual(place("cat i forget", "1f914"), 0)
        XCTAssertEqual(place("cat cant remember", "1f914"), 0)
        XCTAssertEqual(place("cat i dont know", "1f937"), 0)
        XCTAssertEqual(place("cat not sure", "1f937"), 0)
        XCTAssertEqual(place("cat for sure", "1f4af"), 0)
        XCTAssertNotEqual(Array(index.search("cat i forgot my keys").prefix(3)), Array(index.search("cat my keys").prefix(3)))
        // What the image is about is not doubt: the bare "forgot" and "remember" stay.
        XCTAssertEqual(place("cat forgot my password", "1f512"), 0)
        XCTAssertTrue((0...2).contains(place("cat forgot my password", "1f914")))
    }

    func testTheLittleWordsSayNoMoreThanWith() {
        // "Cat with a crown" was the crown first, and "cat holding a crown" a tulip and a
        // pineapple (its leaves are a "crown") before it: only "a", "the", "with" and "and"
        // could stand between the names of both halves of an image.
        let crown = Array(index.search("cat crown").prefix(10))
        let said = [
            "cat holding a crown", "cat has a crown", "cat wearing a crown",
            "cat crown or something", "i think it was a cat crown",
        ]
        for q in said {
            XCTAssertEqual(Array(index.search(q).prefix(10)), crown, q)
        }
        XCTAssertEqual(place("cat on a cloud", "2601-fe0f"), 0)
        // A saying keeps its little words: "on the house" is free, not a house.
        XCTAssertEqual(place("cat on the house", "1f193"), 0)
        XCTAssertEqual(place("cat on fire", "1f525"), 0)
    }

    func testOneStandsForTheImage() {
        // "The cat with a hat one", "those ... ones": the word stands for the image and says
        // nothing about it. It was read as the number: a monocle, a wink, a medal.
        let hat = Array(index.search("cat with a hat").prefix(10))
        let said = [
            "the cat with a hat one", "that one cat with a hat", "those cat with a hat ones",
            "one of those cat with a hat ones", "the cat with a hat one please",
            "the cat with a hat one again", "no the cat with a hat", "thats the cat with a hat",
            "the cat with a hat i sent", "the cat with a hat from before",
        ]
        for q in said {
            XCTAssertEqual(Array(index.search(q).prefix(10)), hat, q)
        }
        // Before what it counts it is the number.
        XCTAssertEqual(place("cat one eye closed", "1f609"), 0)
        XCTAssertEqual(place("cat number one", "1f947"), 0)
    }

    func testSomethingOfEverythingSaid() {
        // Two things half remembered may be of two images. "Cat sitting in a rose" was ten
        // sitting cats, and the cat made with the rose came after them all. It is third now,
        // and the two before it are the ones that were there.
        XCTAssertEqual(place("cat sitting in a rose", "1f339"), 2)
        XCTAssertEqual(Array(index.search("cat sitting").prefix(2)), Array(index.search("cat sitting in a rose").prefix(2)))
        XCTAssertEqual(place("cat sitting on a hole", "1f573-fe0f"), 2)
        // When the first screen has something of each already, nothing moves.
        XCTAssertEqual(place("cat smiling with a tornado", "1f32a-fe0f"), 0)
        XCTAssertEqual(place("cat crying with a pizza", "1f355"), 0)
    }

    func testAWordJustBegunSaysNothingYet() {
        // "Happy cat wit" is on the way to "happy cat with a bow", and the screen stays what
        // "happy cat" found. It was winks at "wi", something else at "wit", and the first
        // letter of any word took the best fit off the top.
        let happy = Array(index.search("happy cat").prefix(10))
        let typed = [
            "happy cat w", "happy cat wi", "happy cat wit", "happy cat with", "happy cat with a b",
            "happy cat th", "happy cat wea", "happy cat weari", "happy cat hol", "happy cat holdi",
            "happy cat loo", "happy cat lookin", "happy cat lik", "happy cat b",
        ]
        for q in typed {
            XCTAssertEqual(Array(index.search(q).prefix(10)), happy, q)
        }
        // A letter that is in no image is no more than "cat", with nothing else said too.
        let cat = Array(index.search("cat").prefix(10))
        XCTAssertEqual(Array(index.search("cat b").prefix(10)), cat)
        XCTAssertEqual(Array(index.search("cat wearing b").prefix(10)), cat)
        // A saying on the way is the saying, and with nothing else said the letters are what
        // they begin or are: "i wish", "there there", a wink, "k".
        XCTAssertEqual(place("cat i wi", "1f31f"), 0)
        XCTAssertEqual(place("cat there th", "1f917"), 0)
        XCTAssertTrue((0..<10).contains(place("cat wi", "1f609")))
        XCTAssertEqual(place("cat k", "1f197"), 0)
        // What is a word of some image as it stands is that word: "nothing to wear".
        XCTAssertNotEqual(Array(index.search("cat nothing").prefix(10)), Array(index.search("cat nothing to wear").prefix(10)))
    }

    func testEveryWordAsSurelyAsTheWorstOfThem() {
        // An image that fits every word of a search comes before one that does not, but a
        // loose association with each word is not having them all. With one thing remembered
        // wrongly ("brown hair" for the mane) the lion was twelfth, after images that fit
        // each word a little, and the imp fifteenth.
        XCTAssertTrue((0..<5).contains(place("happy cat with brown hair around its face", "1f981")))
        XCTAssertTrue((0..<10).contains(place("cat laughing at a imp", "1f47f")))
        // What fits every word well is where it was.
        XCTAssertEqual(place("happy cat with a rose", "1f339"), 0)
        XCTAssertEqual(place("sleepy cat with a pizza", "1f355"), 0)
        XCTAssertTrue((0...1).contains(place("cat animal that hangs upside down", "1f9a5")))
    }

    func testTheWordMostSearchesHaveWithASlipInIt() throws {
        // Most searches begin with "cat", so it is the word most often mistyped, and in a
        // short search no other word says that a cat is meant. A slip that some list has as a
        // word was read as that word: "cst" as cost or cast, "cwt" as a weight.
        let sad = Array(index.search("cat sad").prefix(10))
        for q in [
            "cst sad", "cta sad", "caf sad", "cwt sad", "vat sad", "act sad", "cay sad", "dat sad",
            "ca sad", "xat sad", "catr sad", "csat sad", "sad cst",
        ] {
            XCTAssertEqual(Array(index.search(q).prefix(10)), sad, q)
        }
        XCTAssertEqual(Array(index.search("cta with a hat").prefix(10)), Array(index.search("cat with a hat").prefix(10)))
        XCTAssertEqual(Array(index.search("happy cst with a rose").prefix(10)), Array(index.search("happy cat with a rose").prefix(10)))
        XCTAssertEqual(index.search("cst"), index.search("cat"))
        XCTAssertEqual(Array(index.search("cst + fire").prefix(10)), Array(index.search("cat + fire").prefix(10)))
        // A word that some image has means what it says, and so does a saying.
        XCTAssertTrue(uses(try XCTUnwrap(index.search("car sad").first), "1f697"))
        XCTAssertNotEqual(Array(index.search("fat sad").prefix(10)), sad)
        // ... but first in a search it may be "cat" all the same: after three images for the
        // word as it is come the first three for "cat" in its place, and then the rest.
        for slip in ["car", "fat", "cart", "cast"] {
            let asTyped = index.search("\(slip) sad")
            XCTAssertEqual(Array(asTyped[3..<6]), Array(sad.prefix(3)), slip)
            XCTAssertFalse(asTyped.prefix(3).contains { sad.contains($0) }, slip)
            XCTAssertEqual(Set(asTyped.map { $0.id }).count, asTyped.count, slip)
        }
        // Not first: as it is.
        XCTAssertEqual(Array(index.search("sad car ").prefix(10)), Array(index.search("sad car").prefix(10)))
        let cats = Array(index.search("cat").prefix(3))
        XCTAssertFalse(index.search("car").prefix(10).contains { cats.contains($0) })
        XCTAssertFalse(index.search("car + fire").prefix(10).contains { uses($0, cat) })
        XCTAssertTrue(uses(try XCTUnwrap(index.search("act up").first), "1f3ad"))
        XCTAssertNotEqual(Array(index.search("act surprised").prefix(10)), Array(index.search("cat surprised").prefix(10)))
        // Another real word is "cat" only where "cat" mostly is, first.
        XCTAssertNotEqual(Array(index.search("sad vat").prefix(10)), Array(index.search("sad cat").prefix(10)))
        // A last word may be the start of another: "caf" of "cafe", "ca" of "cat" itself.
        XCTAssertTrue(uses(try XCTUnwrap(index.search("caf").first), "2615"))
        XCTAssertNotEqual(Array(index.search("sad ca").prefix(10)), Array(index.search("sad cat").prefix(10)))
        // A search that says cat has the word already.
        XCTAssertTrue(uses(try XCTUnwrap(index.search("cat act").first), "1f3ac"))
    }

    func testAMisspeltWordMeansWhatTheWordMeans() {
        // A misspelling was mended to the word of the index it was meant to be, and to no
        // more: not to what that word leads to. "rhythm" is a beat, and "rythm" was nothing.
        XCTAssertEqual(place("cat saftey", "1f512"), 0) // the lock, as for "safety"
        XCTAssertEqual(place("cat rythm", "1f493"), 0) // the beating heart
        XCTAssertEqual(place("cat with a rythm", "1f493"), 0)
        for (wrong, right, same) in [
            ("cat rythm", "cat rhythm", 3),
            ("cat brittish", "cat british", 4),
            ("cat champange", "cat champagne", 5),
            ("cat calulate", "cat calculate", 10),
        ] {
            XCTAssertEqual(Array(index.search(wrong).prefix(same)), Array(index.search(right).prefix(same)), wrong)
        }
        XCTAssertEqual(
            Set(index.search("cat lisence").prefix(3).map { $0.id }),
            Set(index.search("cat license").prefix(3).map { $0.id })
        )
        // The word as it should be is still surer than the word with a slip in it.
        XCTAssertNotEqual(Array(index.search("cat rythm").prefix(10)), Array(index.search("cat rhythm").prefix(10)))
    }

    func testWhatIsMissingIsTheWordForIt() {
        // "No hope" was about hope, and "without hope" every cat but the hopeful ones.
        let hopeless = Array(index.search("cat hopeless").prefix(10))
        for said in [
            "cat no hope", "cat without hope", "cat with no hope", "cat has no hope", "cat not any hope",
            "cat without any hope", "cat lacking hope", "cat zero hope",
        ] {
            XCTAssertEqual(Array(index.search(said).prefix(10)), hopeless, said)
        }
        XCTAssertEqual(place("cat with no expression", "1f611"), 0) // the expressionless face
        XCTAssertEqual(place("cat without expression", "1f611"), 0)
        XCTAssertEqual(place("cat without end", "267e-fe0f"), 0) // endless: the infinity sign
        XCTAssertEqual(place("cat without a voice", "1f636"), 0) // voiceless: the face with no mouth
        // A name keeps its words, and so does a word that means something else.
        XCTAssertEqual(place("cat no mouth", "1f636"), 0)
        XCTAssertNotEqual(Array(index.search("cat no time").prefix(10)), Array(index.search("cat timeless").prefix(10)))
        // After something else is described it is what the image must not have.
        XCTAssertFalse((0..<10).contains(place("cat laughing no tears", "1f602")))
    }

    func testHowMuchOfAThingSaysLittleBesideTheThing() {
        // "Full" weighed more than "rage" did, and the bouquet is full of flowers.
        XCTAssertEqual(place("cat full of rage", "1f621"), 0)
        XCTAssertEqual(place("cat filled with rage", "1f621"), 0)
        XCTAssertEqual(place("cat covered in hearts", "1f970"), 0) // the face with three hearts
        XCTAssertEqual(place("cat bursting with joy", "1f602"), 0)
        // Alone it is a word like any other.
        XCTAssertEqual(Array(index.search("cat full of").prefix(10)), Array(index.search("cat full").prefix(10)))
    }

    func testASizeOrTheLikeIsNotNeeded() {
        // The ghost's description has no "huge", and the balloon's no "two": every image with
        // one of those words came before them.
        XCTAssertEqual(place("cat with a huge ghost", "1f47b"), 0)
        XCTAssertEqual(place("cat with a tiny ghost", "1f47b"), 0)
        XCTAssertEqual(place("cat with two balloons", "1f388"), 0)
        XCTAssertEqual(place("cat with three balloons", "1f388"), 0)
        // Where a description has the word it still counts: the big frown, not the slight one.
        XCTAssertEqual(place("cat with a big frown", "2639-fe0f"), 0)
    }

    func testWhereItWasOrHowItWasThereIsNotNeeded() {
        // No description says "background", "corner" or "far away" of these, and the frame and
        // the joker, which have such a word, came before them.
        XCTAssertEqual(place("cat with a balloon in the background", "1f388"), 0)
        XCTAssertEqual(place("cat with a ghost in the corner", "1f47b"), 0)
        XCTAssertEqual(place("cat with a rocket far away", "1f680"), 0)
        XCTAssertEqual(place("cat with hearts all over", "1f970"), 0)
        // What the cat has, said as what it shows.
        XCTAssertEqual(place("cat showing a trophy", "1f3c6"), 0)
        XCTAssertEqual(place("cat sporting a crown", "1f451"), 0)
        // How it is there.
        XCTAssertEqual(place("cat with balloons floating around", "1f388"), 0)
        // Alone, such a word still finds what has it: the eyes looking left, the joker's corner.
        XCTAssertEqual(place("cat left", "1f440"), 0)
        XCTAssertEqual(place("cat in the corner", "1f0cf"), 0)
    }

    func testWordsGivenUpForOthersShowTheImageTheNextTime() throws {
        // What the keyboard does with a wording that did not find the image: it is looked at,
        // cleared, and the image is then chosen with other words.
        var picks = Picks()
        var tries = Tries()
        let before = index.search("cat zzzzqq")
        let wanted = try XCTUnwrap(index.search("cat volcano").first)
        XCTAssertTrue(uses(wanted, cat) && uses(wanted, "1f30b"))
        XCTAssertFalse(before.prefix(10).contains(wanted))
        tries.typed("cat zzzzqq", at: 0)
        tries.shown("cat zzzzqq", ids: before.prefix(10).map { $0.id })
        tries.typed("", at: 4000)
        tries.typed("cat volcano", at: 9000)
        picks.add(wanted.id, typed: "cat volcano")
        for earlier in tries.before(wanted.id).reversed() { picks.tried(wanted.id, typed: earlier) }
        // The same wording again: the image is on the first screen, after the first three.
        let again = Picks.withGuesses(index.search("cat zzzzqq"), index.find(picks.guessed("cat zzzzqq")))
        XCTAssertEqual(again[3], wanted)
        XCTAssertEqual(Array(again.prefix(3)), Array(before.prefix(3)))
        XCTAssertEqual(again.count, before.count)
        // Chosen with it, it comes first from then on, as anything chosen does.
        picks.add(wanted.id, typed: "cat zzzzqq")
        XCTAssertEqual(picks.first("cat zzzzqq"), [wanted.id])
        XCTAssertTrue(picks.guessed("cat zzzzqq").isEmpty)
    }

    func testTheKeyBesideTheRightOne() {
        // A finger on the key beside the right one: of the words one slip away, the one such
        // a slip gives is the likeliest. "nask" is "mask" before it is "nasa".
        XCTAssertEqual(place("cat nask", "1f637"), 0)
        XCTAssertEqual(place("cat lpck", "1f512"), 0)
        XCTAssertEqual(place("cat whape", "1f433"), 0)
        // In a word of three letters only such a slip is mended, where any other would leave
        // too many words it might have been.
        XCTAssertEqual(place("cat dpg", "1f436"), 0)
        XCTAssertEqual(place("cat pjg", "1f437"), 0)
        XCTAssertEqual(place("cat ckw", "1f42e"), 0)
        XCTAssertEqual(place("cat iwl", "1f989"), 0)
        XCTAssertEqual(place("cat fpx", "1f98a"), 0)
        XCTAssertEqual(place("cat yuj", "1f60b"), 0)
    }

    func testANameMisspelt() {
        // "cat eyes" is the image made of the cat and the eyes, before every image that has
        // eyes; and so is "cat eyws".
        XCTAssertEqual(place("cat eyws", "1f440"), 0)
        XCTAssertEqual(place("cat smild", "1f604"), 0)
        XCTAssertEqual(place("cat blueh", "1f60a"), 0)
        XCTAssertEqual(place("cat crowh", "1f451"), 0)
        XCTAssertEqual(place("cat cloue", "2601-fe0f"), 0)
        XCTAssertEqual(place("cat crystl ball", "1f52e"), 0)
        // Not while the word may still be being typed: "half smil" is on its way to the
        // half smile, which is a smirk.
        XCTAssertEqual(place("cat half smil", "1f60f"), 0)
    }

    func testAPlusInADescription() throws {
        // "cat + fire" is the image made of those two. But the "+" key is beside the space
        // bar, and what follows it may say what the image looks like and name no emoji.
        XCTAssertEqual(place("cat + laughing on its side", "1f923"), 0)
        XCTAssertEqual(place("cat + dark shades", "1f60e"), 0)
        XCTAssertEqual(place("cat peaceful + eyes closed", "1f60c"), 0)
        XCTAssertEqual(index.search("cat zzzzqq"), index.search("cat + zzzzqq"))
        // Where each side names an emoji, that pair still comes before all the words describe.
        let top = try XCTUnwrap(index.search("lion + fire").first)
        XCTAssertTrue(uses(top, "1f981") && uses(top, fire))
        XCTAssertEqual(place("cat + heart eyes", "1f60d"), 0)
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
        // The cats that are riding something, then other riders, then other cats.
        XCTAssertTrue(found.prefix(10).allSatisfy { uses($0, cat) })
        XCTAssertEqual(Array(found.prefix(10)), Array(index.search("cat riding").prefix(10)))
    }

    func testWordEndingsDoNotMatter() {
        for group in ["smile smiles smiling smiled", "cry cries crying cried", "eye eyes",
                      "hug hugs hugging hugged", "kiss kisses kissing kissed", "dance dancing dances",
                      "fluff fluffy", "sleep sleepy sleeping", "happy happily"] {
            let forms = group.split(separator: " ").map { Set(EmojiIndex.keys(String($0)).keys) }
            for one in forms {
                for other in forms {
                    XCTAssertFalse(one.isDisjoint(with: other), group)
                }
            }
        }
    }

    func testDifferentWordsThatLookAlikeStayApart() {
        for (a, b) in [("staring", "star"), ("mad", "made"), ("on", "one"), ("kitty", "kite"),
                       ("pin", "pine"), ("hoping", "hop")] {
            XCTAssertTrue(Set(EmojiIndex.keys(a).keys).isDisjoint(with: EmojiIndex.keys(b).keys), "\(a) \(b)")
        }
    }

    func testSpellingSlipsCountOnce() {
        XCTAssertEqual(EmojiIndex.distance("ballon", "balloon", 2), 1)
        XCTAssertEqual(EmojiIndex.distance("cyring", "crying", 2), 1) // swapped neighbours
        XCTAssertEqual(EmojiIndex.distance("sungalses", "sunglasses", 2), 2)
        XCTAssertEqual(EmojiIndex.distance("cat", "balloon", 2), 3) // more than the limit
    }

    func testAWordTypedWithoutItsSpaceIsTheWordsItWas() {
        XCTAssertEqual(index.search("cat blue halo"), index.search("cat bluehalo"))
        XCTAssertEqual(index.search("cat fire"), index.search("catfire"))
        XCTAssertEqual(index.search("cat on fire"), index.search("catonfire"))
        XCTAssertEqual(index.search("cat crystal ball"), index.search("cat crystalball"))
        // One word misspelt ("careful"), not two words run together.
        XCTAssertNotEqual(index.search("cat carfull"), index.search("cat car full"))
    }

    func testWordsSaidWhileDescribingAreLeftOut() {
        XCTAssertEqual(index.search("sad cat in the rain"), index.search("the one with the sad cat in the rain"))
        XCTAssertEqual(index.search("cat sad"), index.search("cat kinda looked sad"))
        XCTAssertEqual(index.search("cat blue hat"),
                       index.search("that one where the cat actually wore a blue hat"))
        // "one" is still a number where it is one.
        XCTAssertNotEqual(index.search("cat number"), index.search("cat number one"))
        XCTAssertNotEqual(index.search("the eyed cat"), index.search("the one eyed cat"))
    }

    func testAnAmountOfSomethingElseIsNotAnAmountOfCats() {
        XCTAssertEqual(index.search("cat tears"), index.search("cat lots of tears"))
        XCTAssertEqual(index.search("cat stars"), index.search("cat with so many stars"))
        // Lots of cats are still lots of cats.
        XCTAssertNotEqual(index.search("cat cats"), index.search("cat lots of cats"))
        XCTAssertNotEqual(index.search("cat"), index.search("cat lots"))
    }

    func testSmallTalkIsLeftOutWhenSomethingElseIsSaid() {
        XCTAssertEqual(index.search("cat sleepy"), index.search("cat sleepy right now"))
        XCTAssertEqual(index.search("cat angry"), index.search("cat still angry i think"))
        XCTAssertEqual(index.search("cat angry"), index.search("cat the angry one"))
        // Naming both halves is still naming both halves.
        XCTAssertEqual(index.search("cat crown"), index.search("cat crown i think"))
        // Alone it means what it always did: the alarm clock, the thinking face.
        XCTAssertEqual(place("cat right now", "23f0"), 0)
        XCTAssertEqual(place("cat i think", "1f914"), 0)
    }

    func testTwoSpellingsAreOneWord() {
        XCTAssertEqual(Array(index.search("cat color").prefix(5)), Array(index.search("cat colour").prefix(5)))
        XCTAssertEqual(Array(index.search("cat favorite").prefix(5)), Array(index.search("cat favourite").prefix(5)))
        XCTAssertEqual(Array(index.search("cat realize").prefix(5)), Array(index.search("cat realise").prefix(5)))
        XCTAssertEqual(EmojiIndex.american("colourful"), "colorful")
        XCTAssertEqual(EmojiIndex.american("apologised"), "apologized")
        for w in ["four", "hour", "your", "noise", "raise", "wise", "kisses", "color"] {
            XCTAssertEqual(EmojiIndex.american(w), w)
        }
    }

    func testAPluralUsesTheSayingOfItsSingular() {
        // "legends" has a dictionary line of its own; the saying is for "legend".
        XCTAssertEqual(index.search("cat legend").first, index.search("cat legends").first)
        XCTAssertEqual(index.search("cat hero").first, index.search("cat heroes").first)
    }

    func testACommonWordIsNotAnotherWordMisspelt() {
        // "less" is not "legs" and "using" is not "sing": a common word that no list has
        // anything for is left out, as small talk is.
        XCTAssertEqual(index.search("cat angry"), index.search("cat less angry"))
        XCTAssertEqual(index.search("cat phone"), index.search("cat using phone"))
        XCTAssertEqual(index.search("cat green"), index.search("cat mainly green"))
    }

    func testWhatTheImageIsNotGoesLast() {
        let (cowboy, party, joy, sob) = ("1f920", "1f973", "1f602", "1f62d")
        let (winking, redFace, smilingDevil, devil) = ("1f61c", "1f621", "1f608", "1f47f")
        let gone = { (place: Int) in place < 0 || place > 99 }
        // A hat, but not the cowboy's: the others stay, and that one is no longer among them.
        XCTAssertTrue((0...9).contains(place("cat hat", cowboy)))
        XCTAssertEqual(place("cat hat not cowboy", party), 0)
        XCTAssertTrue(gone(place("cat hat not cowboy", cowboy)))
        XCTAssertTrue(gone(place("cat hat but not party", party)))
        XCTAssertTrue(gone(place("cat hat isnt cowboy or party", cowboy)))
        XCTAssertTrue(gone(place("cat hat isnt cowboy or party", party)))
        XCTAssertTrue((0...9).contains(place("cat crying not laughing", sob)))
        XCTAssertTrue(gone(place("cat crying not laughing", joy)))
        XCTAssertTrue(gone(place("cat tongue out not winking", winking)))
        XCTAssertTrue(gone(place("cat angry not red", redFace)))
        XCTAssertEqual(place("cat devil without the smile", devil), 0)
        XCTAssertTrue(gone(place("cat devil without the smile", smilingDevil)))
        // A saying stays a saying: with nothing described before it, said another way, or
        // when the words belong to a name.
        XCTAssertEqual(place("cat not happy", "1f612"), 0)
        XCTAssertEqual(place("cat isnt happy", "1f612"), 0)
        XCTAssertEqual(place("cat never smiling", "1f610"), 0)
        XCTAssertEqual(place("cat shocked no way", "1f632"), 0)
        XCTAssertEqual(place("cat see no evil", "1f648"), 0)
        XCTAssertEqual(place("cat snowman without snow", "26c4"), 0)
        XCTAssertEqual(place("cat face without mouth", "1f636"), 0)
        XCTAssertEqual(place("cat eyes but without mouth", "1f636"), 0)
        // Other ways of saying what is not wanted.
        XCTAssertTrue(gone(place("cat hat other than cowboy", cowboy)))
        XCTAssertTrue(gone(place("cat fruit excluding banana", "1f34c")))
        // "Instead of" does not: it says what the picture has in place of something.
        XCTAssertEqual(place("cat zipper instead of mouth", "1f910"), 0)
        XCTAssertTrue((0...2).contains(place("cat trying not to laugh", joy)))
        XCTAssertTrue(gone(place("cat hearts apart from eyes", "1f60d")))
    }

    func testNotAndAWordIsItsOpposite() {
        let (sleeping, snail, rocket, coldFace) = ("1f634", "1f40c", "1f680", "1f976")
        // With nothing else described, "not awake" is asleep and "not fast" is slow: the
        // word's own images are what is not meant.
        XCTAssertEqual(place("cat not awake", sleeping), 0)
        XCTAssertTrue((0...2).contains(place("cat fast", rocket)))
        XCTAssertTrue((0...2).contains(place("cat not fast", snail)))
        XCTAssertFalse((0...9).contains(place("cat not fast", rocket)))
        XCTAssertEqual(place("cat not hot", coldFace), 0)
        XCTAssertEqual(place("cat isnt hot", coldFace), 0)
    }

    func testWhatIsStillBeingTypedIsCompleted() {
        let (starStruck, wood, whale, shrug) = ("1f929", "1fab5", "1f433", "1f937")
        // A saying shows its image before its last word is finished.
        for typed in ["cant wa", "cant wai", "cant wait", "couldnt wai"] {
            XCTAssertEqual(place("cat \(typed)", starStruck), 0, typed)
        }
        for typed in ["knock on wo", "knock on woo", "knock on wood"] {
            XCTAssertEqual(place("cat \(typed)", wood), 0, typed)
        }
        XCTAssertEqual(place("cat moby di", whale), 0)
        // "not su" is on the way to "not sure": it is not every cat that is not something.
        XCTAssertEqual(place("cat not su", shrug), 0)
        XCTAssertTrue((0...2).contains(place("cat not impresse", "1f612")))
        // A last word that is a word is left as it is: "cat pal" is not "cat palace" unfinished.
        XCTAssertFalse((0...9).contains(place("cat pal", "1f3e0")))
        // All but a letter of a name is that name, not another word misspelt.
        XCTAssertEqual(place("cat rocke", "1f680"), 0)
        XCTAssertEqual(place("cat tracto", "1f69c"), 0)
        // A word only the dictionary has: a stallion is a horse.
        XCTAssertTrue((0...2).contains(place("cat stallio", "1f40e")))
    }

    func testTheWordsOfChatAreKnown() {
        let (luggage, rocket, sleeping, kissingHeart) = ("1f9f3", "1f680", "1f634", "1f618")
        // Clipped words that only the word vectors know: their closest word is nearly the word itself.
        XCTAssertEqual(place("cat vacay", luggage), 0)
        XCTAssertEqual(place("cat brekkie", "1f373"), 0)
        XCTAssertEqual(place("cat doggo", "1f436"), 0)
        // ... and ones that are written down: "hols" is not a hole misspelt.
        XCTAssertEqual(place("cat hols", luggage), 0)
        XCTAssertEqual(place("cat honk shoo", sleeping), 0)
        XCTAssertEqual(place("cat hubby", kissingHeart), 0)
        XCTAssertEqual(place("cat nosy", "1f440"), 0)
        // Another word for the cat is the cat: "puss" used to find a flying saucer.
        for cat in ["kittycat", "puss", "pussycat", "tomcat"] {
            XCTAssertEqual(place("\(cat) rocket", rocket), 0, cat)
        }
        // A happy cat is first a smiling face, then a cat that is happy with its flowers.
        XCTAssertEqual(place("cat happy", "1f600"), 0)
        XCTAssertEqual(place("cat happy", "1f603"), 1)
        // A drawn-out word is still the word it was, whatever the word vectors list.
        XCTAssertTrue((0...9).contains(place("cat aaargh", "1f631")))
    }

    func testAForgottenThingIsFoundByWhereItWas() {
        let (triumph, sleepy, innocent, sleeping) = ("1f624", "1f62a", "1f607", "1f634")
        // "holding" and "something" are words a search drops: together they are the images
        // in which the cat holds a thing.
        XCTAssertTrue((0...2).contains(place("cat holding something", "1f490")))
        // Two cats have something coming out of the nose: steam, and a snot bubble.
        XCTAssertEqual(place("cat with something coming out of its nose", triumph), 0)
        XCTAssertEqual(place("cat with something coming out of its nose", sleepy), 1)
        // Position words alone: the cat on the llama is on top of something.
        XCTAssertTrue((0...9).contains(place("cat on top of something", "1f999")))
        // Where it was, with the thing named, still finds the thing.
        XCTAssertEqual(place("cat with a halo above its head", innocent), 0)
        XCTAssertEqual(place("cat with zzz above its head", sleeping), 0)
        XCTAssertTrue((0...2).contains(place("cat with a crown on its head", "1f451")))
        // "horned" is horns on the head, before the party horn.
        XCTAssertLessThan(place("horned cat", "1f608"), place("horned cat", "1f973"))
        // What it said is forgotten: the first image is one with words on it.
        let worded = ["1f199", "1f197", "1f195", "1f193", "1f198", "1f4af", "1f4f4"]
        XCTAssertTrue(worded.contains { place("cat with writing on it", $0) == 0 })
    }

    func testWhatTheKeysCannotTypeIsSaidInLetters() {
        // Letters typed one at a time are the word they spell.
        XCTAssertEqual(place("cat s o s", "1f198"), 0)
        XCTAssertEqual(place("cat u f o", "1f6f8"), 0)
        XCTAssertEqual(place("cat z z z", "1f634"), 0)
        XCTAssertEqual(place("cat o k", "1f197"), 0)
        // ... but "a" and "i" before one letter are an article and "I".
        XCTAssertEqual(index.search("cat b"), index.search("cat a b"))
        XCTAssertEqual(index.search("cat c"), index.search("cat i c"))
        // Digits and hyphens, said in words.
        XCTAssertEqual(place("cat number three", "1f949"), 0)
        XCTAssertEqual(place("cat six pack", "1f4aa"), 0)
        XCTAssertEqual(place("cat x mas", "1f332"), 0)
    }

    func testTheMixSaidInWords() {
        XCTAssertEqual(place("cat plus dog", "1f436"), 0)
        XCTAssertEqual(place("half cat half fish", "1f41f"), 0)
        XCTAssertEqual(place("cat x ghost", "1f47b"), 0)
        XCTAssertEqual(place("cat frog hybrid", "1f438"), 0)
        // A saying keeps its words: "x eyes" is the knocked-out face, not cat + eyes.
        XCTAssertEqual(place("cat x eyes", "1f635"), 0)
        // ... and such a word still describes the picture when no second name is said.
        XCTAssertEqual(place("cat paws together", "1f64f"), 0)
        XCTAssertEqual(place("cat hybrid", "1f435"), 0)
    }

    func testWordsBorrowedFromOtherLanguages() {
        // What chat borrows: the word means what its English word does.
        XCTAssertEqual(place("cat perro", "1f436"), 0)
        XCTAssertEqual(place("cat mariposa", "1f98b"), 0)
        XCTAssertEqual(place("cat te amo", "1f48c"), 0)
        XCTAssertEqual(place("cat bisous", "1f48b"), 0)
        XCTAssertEqual(place("cat gracias", "1f64f"), 0)
        XCTAssertEqual(place("cat merci", "1f64f"), 0)
        XCTAssertEqual(place("cat kaput", "1f635"), 0)
        XCTAssertEqual(place("cat oy vey", "1f629"), 0)
        XCTAssertEqual(place("cat mamma mia", "1f632"), 0)
        // One slip from an English word is still that word: a halo, and poison.
        XCTAssertEqual(place("cat hallo", "1f607"), 0)
        XCTAssertEqual(place("cat poisson", "1f480"), 0)
    }

    func testAPersonsWordsAndTheWordsOfTheDay() {
        // The cat's parts in the words for a person's.
        XCTAssertEqual(place("cat hands on its face", "1f631"), 0)
        XCTAssertEqual(place("cat on its toes", "1fa70"), 0)
        XCTAssertEqual(place("cat arms around each other", "1fac2"), 0)
        XCTAssertEqual(place("cat eyebrows down", "1f620"), 0)
        // Memes: the picture is known by what it is called.
        XCTAssertEqual(place("cat woman yelling at cat", "1f37d-fe0f"), 0)
        XCTAssertEqual(place("cat but thats none of my business", "2615"), 0)
        XCTAssertEqual(place("cat ceiling cat", "1f573-fe0f"), 0)
        XCTAssertEqual(place("cat caught in four k", "1f4f7"), 0)
        // "lowkey" and "heckin" say how much, not what.
        XCTAssertEqual(index.search("cat sad"), index.search("cat lowkey sad"))
        XCTAssertEqual(index.search("cat cute"), index.search("cat heckin cute"))
    }

    func testASayingSaidAnotherWay() {
        let (shrug, bags, neutral, zipper) = ("1f937", "1fae9", "1f610", "1f910")
        // "dont care", "cant sleep" and "not smiling" are the sayings listed.
        for said in ["dont care", "doesnt care", "didnt care", "does not care", "did not care"] {
            XCTAssertEqual(place("cat \(said)", shrug), 0, said)
        }
        for said in ["cant sleep", "cannot sleep", "couldnt sleep", "can not sleep", "could not sleep"] {
            XCTAssertEqual(place("cat \(said)", bags), 0, said)
        }
        for said in ["not smiling", "never smiles", "doesnt smile", "didnt smile", "isnt smiling"] {
            XCTAssertEqual(place("cat \(said)", neutral), 0, said)
        }
        XCTAssertEqual(place("cat wouldnt say", zipper), 0)
    }

    func testHowMuchIsHeard() {
        let (angry, rage, sob, tear) = ("1f620", "1f621", "1f62d", "1f622")
        // The red, raging face for "very angry"; the plain frown before it for "a bit angry".
        XCTAssertEqual(place("cat very angry", rage), 0)
        XCTAssertLessThan(place("cat a bit angry", angry), place("cat a bit angry", rage))
        // Streaming tears, then the single tear: the images a saying names come in its order.
        XCTAssertEqual(place("cat so sad", sob), 0)
        XCTAssertEqual(place("cat so sad", tear), 1)
        XCTAssertEqual(place("cat crying a little", tear), 0)
        XCTAssertEqual(place("cat little smile", "1f642"), 0)
        XCTAssertEqual(place("cat huge smile", "1f601"), 0)
    }

    func testWordsSpeltAsTheySoundComeOutTheSame() {
        let said = [
            "circus": "srks", "sercus": "srks", "accident": "akstnt", "axedent": "akstnt",
            "laughing": "lfnj", "lafing": "lfnj", "champagne": "Xmpn", "shampane": "Xmpn",
            "whistle": "wsl", "knight": "nt", "xylophone": "slfn", "conscious": "knXs",
            "eyes": "as", "squirrel": "skrl", "skwirl": "skrl", "ghost": "jst", "anchor": "anXr",
            "psychic": "sXk", "thumb": "0m", "autumn": "atm", "doubt": "tt", "ocean": "aXn",
            "soccer": "skr", "through": "0r", "tough": "tf", "special": "spXl", "nation": "nXn",
            "scissors": "ssrs", "wrong": "rnj", "queen": "kn", "happy": "hp", "yellow": "yl",
        ]
        for (word, sound) in said { XCTAssertEqual(EmojiIndex.sound(word), sound, word) }
    }

    func testWordsNobodyWroteDownStillFindThePicture() {
        let expected = [
            "cat ballon": "1f388", // a slip
            "cat sun glasses": "1f60e", // two words for one
            "cat furious": "1f621", // synonyms.txt
            "cat stallion": "1f40e", // the dictionary: a stallion is a horse
            "cat tarantla": "1f577-fe0f", // a slip in a word only the dictionary knows
            "cat hive": "1f41d", // associations.txt
            "blue cat": "1fae7", // colours measured from the image
        ]
        for (q, other) in expected {
            XCTAssertTrue((0...9).contains(place(q, other)), "\(q) put it at \(place(q, other))")
        }
    }

    /// tools/search_checks.txt: a line with one name passes when that cat image is in the
    /// first ten results, a line with several when one of them is in the first three. Each
    /// section says how many of its lines pass; the Android test checks the same numbers.
    func testSearchChecksPass() throws {
        let file = Self.root.appendingPathComponent("tools/search_checks.txt")
        var expected: [String: Int] = [:]
        var passed: [String: Int] = [:]
        var failed: [String] = []
        var section = ""
        for raw in try String(contentsOf: file, encoding: .utf8).components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") {
                let header = line.dropFirst(3).components(separatedBy: "=")
                section = header[0].trimmingCharacters(in: .whitespaces)
                expected[section] = header.count > 1 ? Int(header[1].trimmingCharacters(in: .whitespaces)) : nil
                XCTAssertNotNil(expected[section], "no count in: \(line)")
            }
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard let arrow = line.range(of: "=>") else {
                failed.append("\(section): \(line)") // not a check: counted as a miss, as on Android
                continue
            }
            let query = line[..<arrow.lowerBound].trimmingCharacters(in: .whitespaces)
            var wanted = line[arrow.upperBound...].trimmingCharacters(in: .whitespaces)
            let every = wanted.hasPrefix("all:") // the whole group has to be near the top
            if every { wanted = String(wanted.dropFirst(4)) }
            let first = wanted.hasPrefix("first:") // nothing may come before it
            if first { wanted = String(wanted.dropFirst(6)) }
            let none = wanted.hasPrefix("none:") // what was said not to be wanted: not in the first ten
            if none { wanted = String(wanted.dropFirst(5)) }
            let names = wanted.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            var labels = Set<String>()
            for name in names {
                labels.insert("cat + \(name)")
                labels.insert("\(name) + cat")
            }
            let results = index.search(query)
            var ok = false
            if every {
                let top = Set(results.prefix(names.count + 10).map { $0.label })
                ok = true
                for name in names where !top.contains("cat + \(name)") && !top.contains("\(name) + cat") {
                    ok = false
                }
            } else {
                let place = results.firstIndex { labels.contains($0.label) } ?? -1
                ok = none ? place < 0 || place > 9 : place >= 0 && place < (first ? 1 : names.count == 1 ? 10 : 3)
            }
            if ok { passed[section, default: 0] += 1 } else { failed.append("\(section): \(line)") }
        }
        XCTAssertGreaterThanOrEqual(expected.count, 91)
        // The lines that miss are listed, so a count that differs here can be traced without a Mac.
        XCTAssertEqual(passed, expected, "\n" + failed.joined(separator: "\n"))
    }
}
