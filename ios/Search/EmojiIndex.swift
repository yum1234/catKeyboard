import Foundation

/// One Emoji Kitchen image. Codes are hyphenated hex codepoints, e.g. "2764-fe0f".
struct Combo: Equatable {
    let left: String
    let right: String
    let date: String
    let label: String

    private func part(_ code: String) -> String {
        "u" + code.replacingOccurrences(of: "-", with: "-u")
    }

    var id: String { "\(left)_\(right)" }
    var fileName: String { "\(date)_\(part(left))_\(part(right)).png" }
    var url: URL {
        URL(string: "https://www.gstatic.com/android/keyboard/emojikitchen/"
            + "\(date)/\(part(left))/\(part(left))_\(part(right)).png")!
    }
}

/// In-memory search over every combination. The index file is built by tools/build_index.py.
/// This is a port of app/src/main/java/com/catkeyboard/EmojiIndex.kt: change both together.
/// All the maths is on whole numbers so the two give the same order. Use from one queue.
///
/// A search turns each word of the query into the words the index knows that it could stand
/// for, each with a quality from 1 to 100 (see `alternatives`), and scores every image by how
/// well its emojis and its own description fit those words (see `scoreDescription`).
final class EmojiIndex {
    struct BadIndex: Error {}

    private struct Term {
        let word: String
        var alts: [Int: Int]
        var small = false
        /// Doubt said last that is an image too: it counts a little, as a word of position does.
        var slight = false
    }

    private struct Alternatives {
        let alts: [Int: Int]
        let known: Bool
        let small: Bool
    }

    /// How sure a match is, out of 100, and how much a word says about an image.
    private enum K {
        static let stem = 90 // another ending of the same word: "smiles" for "smile"
        static let loose = 75 // "sleepy" for "sleep"
        static let synonym = 60 // same group in synonyms.txt
        // related.txt: means the same, a kind of, looser, in its definition; nearby.txt: goes with;
        // sayings.txt: the images a saying means.
        static let related = [55, 45, 30, 22, 30, 100]
        // ... for a word the index already has: less than any image that has the word itself
        static let relatedKnown = [38, 30, 0, 0, 0, 100]
        static let phrase = [60, 45, 30, 22, 0, 100] // ... for a phrase, which has fewer meanings
        static let literal = 60 // scales the plain meaning of words typed as a saying
        static let noCat = 50 // in a search that says "cat": scales all but the cats that fit more of it
        static let screen = 10 // the images seen without scrolling
        static let catToo = 3 // images shown for "cat" in place of a first word that may be a slip of it
        static let catTooAt = 3 // ... after this many for the word as it is
        static let covered = 60 // how well one of them must fit a thing said for it to be there
        static let coverSure = 80 // how well an image further down must fit it to be moved up
        static let coverAt = 3 // the place it is moved up to
        static let coverMost = 2 // how many are moved up at most
        static let imageMark: UInt8 = 48 // "0" begins the word that stands for one image in a saying
        static let cacheMost = 400 // typed words kept with what they may stand for, about 10 KB each
        static let images = 5 // the part of a dictionary line with the images a saying names
        static let sameSound = 6 // the part with the words that are said just like the word (homophones.txt)
        static let heard = 55 // such a word, "flu" for "flew", when nothing else is known of the word typed
        static let heardKnown = 22 // ... when it means something itself: after all that it means
        static let next = 90 // how well each of those fits, as a percentage of the one before
        static let smallTalk = "-" // in front of the images of a saying that is said about no image
        static let lastTalk = "--" // ... of one that is said about no image when it is said last
        static let opposite = "!" // in their place: the saying means what the opposite words listed mean
        static let plainWord = ["+"] // what a common word means the same as, if no list has it
        static let usualWord = "*" // leads what a common word means the same as, if a list has it
        static let sideNames = 120 // how well a side of "cat + fire" fits an emoji whose name or keyword it is
        static let pairFirst = 50_000 // more than any description scores: such a pair comes before them
        static let aboveSpace = Array("cvbnm".utf8) // the keys right above the space bar
        static let missedKeys = ["", "c", "v", "b", "n", "m"] // what a space in a word may stand for
        static let either = "|" // between the words that the pieces of one may have been
        static let droppedMost = 4 // words that a word with its last letter lost may have been
        static let unwanted = 50 // how well an image must fit what was not wanted to be marked down
        static let unwantedMost = 40 // ... unless more than this share of the descriptions do, in percent
        static let broad = 15 // a related word fitting more than this share of the descriptions, in percent, counts for less
        static let phraseWords = 8 // the longest saying looked for; build_index.py allows no longer
        static let typoReal = 60 // scales a spelling fix that is less certain
        static let typo1 = 55 // one slip
        static let typo2 = 40 // two slips
        static let nextKey = 5 // more for one slip onto the key beside the right one
        static let shortSlip = 50 // ... in a word of two or three letters, where only certain slips are mended
        static let bare = 55 // only the consonants of a word: "hrt"
        static let shortTwice = 55 // a letter twice in a word of three: "saad"
        static let littleUnless = 50 // a little word misspelt, unless it is this surely another word
        static let mended = 50 // how sure a misspelt name has to be to count as the name
        static let soundNear = 50 // sounds the same and is spelt nearly the same
        static let soundFar = 40 // sounds the same
        static let soundAlmost = 35 // sounds nearly the same
        static let soundLong = 3 // sounds in a word before sounding the same is enough
        static let soundAlmostLong = 4
        static let root = 40 // same beginning, a different short ending
        static let rootReal = 24 // ... for a word the dictionary explains: after its looser meanings
        static let prefix = 35 // the word being typed starts a longer word
        static let prefixInner = 15 // ... but it is not the last word, so it was finished
        static let nearly = 70 // the word being typed, not yet a word, is all but nearlyLeft letters of one
        static let nearlyLeft = 2
        static let complete = 90 // a saying whose last word is still being typed
        static let completeFrom = 2 // ... once it has this many letters
        static let completeMost = 99 // ... however many are still to come
        static let completeWord = 80 // a dictionary word still being typed
        static let completeWordMost = 3 // ... with at most this many letters to come

        static let name = 80
        static let keyword = 60
        static let seen = 100
        static let extra = 70
        static let associated = 50
        static let group = 40

        static let all = 300
        static let allSure = 40 // a word fits at least this well for the image to have it surely
        static let both = 50
        static let caption = 100
        static let adjacent = 40
        static let adjacentMax = 2
        static let adjacentMin = 50
        static let wholePair = 1600 // more than any description can score
        static let wholeName = 1300
        static let wholePhrase = 1250
        static let weightBase = 2
        static let strong = 60

        static let newline: UInt8 = 10
        static let colon: UInt8 = 58
        static let underscore: UInt8 = 95
        static let semicolon: UInt8 = 59
        static let oppositeMark: UInt8 = 33 // "!", see opposite
        static let unnamed = 1000 // how much later a completion comes that no saying names images for
    }

    private let dates: [String]
    private let codes: [String]
    private let names: [String] // in Gboard's own order, so index doubles as rank
    private let left: [Int]
    private let right: [Int]
    private let date: [Int]
    private let captionRows: [Int] // rows that have their own description
    private let related: [UInt8] // sorted "word:same;kind of;looser;definition;goes with;images;said the same\n"
    private let alike: [[Int]] // per description: the descriptions of the images most like it
    private let formOf: [String: [String]] // "ate" -> eat: forms that no ending gives away
    private let madeFrom: [String: [String]] // "judgment" -> judge: words made from a word of the index

    private let nameKey: [[String]]
    private let nameWords: [Set<String>]
    private let captionLead: [String] // the first phrase of each description
    private let codeId: [String: Int]
    private let phrases: [Set<String>]
    /// Every word an emoji or a description can be found by. Alternatives refer to these by position.
    private let vocab: [[UInt8]]
    private let vocabId: [String: Int]
    private let emojiPost: [[Int]] // per word: emoji, weight, emoji, weight...
    private let captionPost: [[Int]] // per word: description, weight...
    private let captionPairs: [[Int]] // per description: neighbouring words
    private let byKey: [String: [Int]] // shared form -> word, quality...
    private let synonyms: [String: Set<String>] // shared form -> words meaning the same
    private let lexicon: [String] // words a misspelling may be corrected to
    private let lexiconBytes: [[UInt8]]
    private let lexiconSet: Set<String>
    private let uses: [Int] // how many images each emoji is in
    private var cache: [String: Alternatives] = [:]

    /// Every name and keyword of more than one word, each with a space at both ends.
    private lazy var ownPhrases: [String] = {
        var out: Set<String> = []
        for e in self.names.indices {
            for text in [self.names[e].replacingOccurrences(of: "_", with: " ")] + Array(self.phrases[e]) where text.contains(" ") {
                out.insert(" " + text + " ")
            }
        }
        return Array(out)
    }()

    /// Per emoji, what its own name or keywords say it lacks: the mouth of "face without mouth".
    private lazy var lacks: [Set<String>] = self.names.indices.map { e -> Set<String> in
        var out: Set<String> = []
        for text in [self.names[e].replacingOccurrences(of: "_", with: " ")] + Array(self.phrases[e]) {
            let ws = text.split(separator: " ").map(String.init)
            if ws.count < 2 { continue }
            for k in 0..<(ws.count - 1) where ws[k] == "no" || ws[k] == "not" || ws[k] == "without" {
                out.insert(ws[k + 1])
            }
        }
        return out
    }

    /// The words a misspelling may be corrected to, by how they sound; made when first needed.
    private lazy var bySound: [String: [String]] = {
        var out: [String: [String]] = [:]
        func add(_ key: String, _ v: String) {
            if out[key]?.contains(v) != true { out[key, default: []].append(v) }
        }
        for (n, v) in self.lexicon.enumerated() {
            let bytes = self.lexiconBytes[n]
            if bytes.count < 4 || !bytes.allSatisfy({ $0 >= 97 && $0 <= 122 }) { continue }
            add(EmojiIndex.sound(v), v)
            // "ch" may be said "k": anchor, stomach
            if v.contains("ch") { add(EmojiIndex.sound(v.replacingOccurrences(of: "ch", with: "k")), v) }
        }
        return out
    }()

    /// The emojis that are a cat, by their place in `names`.
    private lazy var isCat: [Bool] = self.names.map { EmojiIndex.cats.contains($0) }

    /// The same words by their consonants ("hrt" for "heart", "blln" and "bln" for "balloon").
    private lazy var byBare: [String: [String]] = {
        var out: [String: [String]] = [:]
        for (n, v) in self.lexicon.enumerated() {
            let bytes = self.lexiconBytes[n]
            if bytes.count < 4 || !bytes.allSatisfy({ $0 >= 97 && $0 <= 122 }) { continue }
            var once: [UInt8] = [] // each doubled letter once: "balloon" is "balon"
            var j = 0
            while j < bytes.count {
                once.append(bytes[j])
                j += (j + 1 < bytes.count && bytes[j + 1] == bytes[j]) ? 2 : 1
            }
            let keys: Set<[UInt8]> = [EmojiIndex.bare(bytes), EmojiIndex.bare(once)]
            for k in keys where k.count >= 3 && k.count < bytes.count {
                out[String(decoding: k, as: UTF8.self), default: []].append(v)
            }
        }
        return out
    }()

    var size: Int { left.count }

    init(data: Data) throws {
        var r = Reader(bytes: [UInt8](data))
        guard r.u32() == 0x434B_4237 else { throw BadIndex() } // "CKB7"
        let dateCount = r.u16()
        dates = (0..<dateCount).map { _ in r.string() }
        let emojiCount = r.u16()
        var codes: [String] = []
        var names: [String] = []
        var keywords: [[String]] = []
        for _ in 0..<emojiCount {
            codes.append(r.string())
            names.append(r.string())
            keywords.append(r.string().split(separator: "|", omittingEmptySubsequences: false).map(String.init))
        }
        let n = r.u32()
        let left = (0..<n).map { _ in r.u16() }
        let right = (0..<n).map { _ in r.u16() }
        date = (0..<n).map { _ in r.u8() }
        let captionCount = r.u32()
        var captionRows: [Int] = []
        var captionTexts: [String] = []
        for _ in 0..<captionCount {
            captionRows.append(r.u32())
            captionTexts.append(r.string())
        }
        let groupCount = r.u16()
        let groups = (0..<groupCount).map { _ in EmojiIndex.words(r.string()) }
        let relatedCount = r.u32()
        related = r.take(relatedCount)
        var alike: [[Int]] = []
        for _ in 0..<captionCount {
            let count = r.u8()
            var near: [Int] = []
            for _ in 0..<count { near.append(r.u16()) }
            alike.append(near)
        }
        self.alike = alike
        // One line for each word that no ending gives away: the word, then what it is a
        // form of ("ate eat") and, after a "~", what it is made from ("judgment ~judge").
        var formOf: [String: [String]] = [:]
        var madeFrom: [String: [String]] = [:]
        let formsCount = r.u32()
        for line in String(decoding: r.take(formsCount), as: UTF8.self).split(separator: "\n") {
            let parts = line.split(separator: " ").map(String.init)
            let forms = parts.dropFirst().filter { !$0.hasPrefix("~") }
            let made = parts.dropFirst().filter { $0.hasPrefix("~") }.map { String($0.dropFirst()) }
            if !forms.isEmpty { formOf[parts[0]] = forms }
            if !made.isEmpty { madeFrom[parts[0]] = made }
        }
        self.formOf = formOf
        self.madeFrom = madeFrom
        if r.short { throw BadIndex() } // the file ends before what it says it has

        let nameKey = names.map { EmojiIndex.words($0).filter { !EmojiIndex.filler.contains($0) } }
        let nameWords = names.map { Set(EmojiIndex.words($0).filter { !EmojiIndex.glue.contains($0) }) }
        phrases = keywords.map { list in Set(list.map { EmojiIndex.words($0).joined(separator: " ") }) }

        var emojiWords: [String: [Int: Int]] = [:]
        for i in names.indices {
            for w in nameKey[i] {
                emojiWords[w, default: [:]][i] = K.name
            }
            for keyword in keywords[i] {
                for w in EmojiIndex.words(keyword) where !EmojiIndex.filler.contains(w) {
                    if emojiWords[w]?[i] == nil { emojiWords[w, default: [:]][i] = K.keyword }
                }
            }
        }
        var captionWords: [String: [Int: Int]] = [:]
        var pairs: [[(String, String)]] = []
        let weights = [K.seen, K.extra, K.associated, K.group]
        for (k, text) in captionTexts.enumerated() {
            var found: [(String, String)] = []
            let parts = text.split(separator: ";", omittingEmptySubsequences: false)
            for (part, weight) in zip(parts, weights) {
                for phrase in part.split(separator: ",", omittingEmptySubsequences: false) {
                    let u = EmojiIndex.words(String(phrase)).filter { !EmojiIndex.filler.contains($0) }
                    for w in u {
                        let now = captionWords[w]?[k] ?? 0
                        if weight > now { captionWords[w, default: [:]][k] = weight }
                    }
                    if u.count > 1 {
                        for at in 0..<(u.count - 1) { found.append((u[at], u[at + 1])) }
                    }
                }
            }
            pairs.append(found)
        }
        let vocab = Set(emojiWords.keys).union(captionWords.keys).sorted()
        var vocabId: [String: Int] = [:]
        for (i, w) in vocab.enumerated() { vocabId[w] = i }
        emojiPost = vocab.map { w in (emojiWords[w] ?? [:]).flatMap { [$0.key, $0.value] } }
        captionPost = vocab.map { w in (captionWords[w] ?? [:]).flatMap { [$0.key, $0.value] } }
        captionPairs = pairs.map { list in
            Array(Set(list.map { (vocabId[$0.0]! << 32) | vocabId[$0.1]! }))
        }

        var forms: [String: [Int]] = [:]
        for (i, w) in vocab.enumerated() {
            for (k, q) in EmojiIndex.keys(w, formOf, madeFrom) {
                forms[k, default: []].append(i)
                forms[k, default: []].append(q)
            }
        }
        byKey = forms
        var same: [String: Set<String>] = [:]
        for group in groups {
            for w in group {
                for (k, q) in EmojiIndex.keys(w, formOf, madeFrom) where q >= K.stem {
                    same[k, default: []].formUnion(group.filter { $0 != w })
                }
            }
        }
        synonyms = same
        let lexicon = Set(vocab).union(groups.flatMap { $0 }).sorted()
        var uses = [Int](repeating: 0, count: names.count)
        for i in left.indices {
            uses[left[i]] += 1
            uses[right[i]] += 1
        }

        captionLead = captionTexts.map { text in
            let seen = text.split(separator: ";", omittingEmptySubsequences: false)[0]
            let lead = seen.split(separator: ",", omittingEmptySubsequences: false)[0]
            return lead.trimmingCharacters(in: .whitespaces)
        }
        var codeId: [String: Int] = [:]
        for (i, code) in codes.enumerated() { codeId[code] = i }
        self.codeId = codeId
        self.codes = codes
        self.names = names
        self.left = left
        self.right = right
        self.captionRows = captionRows
        self.nameKey = nameKey
        self.nameWords = nameWords
        self.vocab = vocab.map { Array($0.utf8) }
        self.vocabId = vocabId
        self.lexicon = lexicon
        self.lexiconBytes = lexicon.map { Array($0.utf8) }
        self.lexiconSet = Set(lexicon)
        self.uses = uses
    }

    private func combo(_ i: Int) -> Combo {
        Combo(left: codes[left[i]], right: codes[right[i]], date: dates[date[i]],
              label: "\(names[left[i]]) + \(names[right[i]])")
    }

    func find(_ ids: [String]) -> [Combo] {
        if ids.isEmpty { return [] }
        let wanted = Set(ids)
        // Only rows whose first emoji is the first of one that is wanted are worth an id.
        var firsts = [Bool](repeating: false, count: codes.count)
        for id in ids {
            if let l = codeId[String(id.prefix(while: { $0 != "_" }))] { firsts[l] = true }
        }
        var found: [String: Combo] = [:]
        for i in left.indices where firsts[left[i]] {
            let id = "\(codes[left[i]])_\(codes[right[i]])"
            if wanted.contains(id) { found[id] = combo(i) }
        }
        return ids.compactMap { found[$0] }
    }

    /// Words that describe `combo`, to show how it is found and to search for others like it:
    /// the start of its own description if it has one, otherwise the names of its two emojis.
    func describe(_ combo: Combo) -> String {
        if let k = described(combo) { return captionLead[k] }
        return combo.label.replacingOccurrences(of: " + ", with: " ").replacingOccurrences(of: "_", with: " ")
    }

    /// The described images most like `combo`, closest first, after the image itself: others
    /// of its kind, and of those the ones that look most like it (tools/build_index.py works
    /// out which). Nothing for an image without a description of its own.
    func similar(_ combo: Combo) -> [Combo] {
        guard let k = described(combo) else { return [] }
        return ([k] + alike[k].filter { $0 < captionRows.count }).map { self.combo(captionRows[$0]) }
    }

    /// Which description is `combo`'s, if it has one.
    private func described(_ combo: Combo) -> Int? {
        guard let l = codeId[combo.left], let r = codeId[combo.right] else { return nil }
        for k in captionRows.indices where left[captionRows[k]] == l && right[captionRows[k]] == r {
            return k
        }
        return nil
    }

    /// Lets go of what was worked out for the words typed so far; it is worked out again
    /// when they are typed again. Call it where the searches run.
    func forget() {
        cache.removeAll()
    }

    /// "cat + fire" needs one emoji matching each side. Anything else is read as a description
    /// of the picture ("cat with a smile"): images that fit every word come first, closest fit
    /// first, followed by images that fit only some of the words.
    func search(_ query: String, limit: Int = 400) -> [Combo] {
        if cache.count > K.cacheMost { cache.removeAll() }
        // By code point, as the Kotlin does: a "+" stays a "+" whatever mark follows it.
        let sides = query.unicodeScalars.split(separator: "+")
            .map { little(rejoined(spelled(EmojiIndex.words(String(String.UnicodeScalarView($0)))).map { settle($0) })) }
            .filter { !$0.isEmpty }
        if sides.isEmpty { return [] }
        let every = sides.flatMap { $0 }
        let typed = sides.map { catMeant($0, said: every) }
        let rows = ranked(typed, limit: limit)
        // "car sad" may well be "cat sad": the first of what that finds, after the first three.
        guard let too = catToo(typed) else { return rows.map { combo($0) } }
        let first = rows.prefix(K.screen)
        let more = Array(ranked(too, limit: K.screen).filter { !first.contains($0) }.prefix(K.catToo))
        let rest = rows.filter { !more.contains($0) }
        let at = min(K.catTooAt, rest.count)
        return (Array(rest.prefix(at)) + more + Array(rest.dropFirst(at))).map { combo($0) }
    }

    /// A search that begins with a slip of "cat" which some image has as a word ("car sad",
    /// "fat sad"), as it would be with "cat" there: it may be either. Nil if it is not one.
    private func catToo(_ typed: [[String]]) -> [[String]]? {
        let ws = typed[0]
        let w = ws[0]
        if ws.count < 2 || typed.contains(where: { $0.contains(where: { EmojiIndex.cats.contains($0) }) }) { return nil }
        if !EmojiIndex.catSlips.contains(w) || w == "ca" || EmojiIndex.filler.contains(w) { return nil }
        if standing(w, piece: false) != 2 { return nil }
        // A saying: "fat chance".
        for j in 2...min(3, ws.count) where knownPhrase(Array(ws[..<j]), typing: j == ws.count) != nil { return nil }
        return [["cat"] + Array(ws.dropFirst())] + Array(typed.dropFirst())
    }

    /// The rows of the images for a search, best first.
    private func ranked(_ typed: [[String]], limit: Int) -> [Int] {
        // What the words describe, whatever stands between them: "cat + laughing on its side"
        // names no emoji, and the "+" key is right beside the space bar.
        let described = lacking(lessened(typed.flatMap { $0 })).enumerated()
            .flatMap { apart($0.element, first: $0.offset == 0) }
        var best = [Int](repeating: 0, count: left.count)
        var alone: [Int]?
        if let cut = unwanted(described) {
            // "hat not cowboy": hats, with the cowboy's sent to the end
            alone = scoreDescription(cut.wanted, &best)
            if !markDown(&best, cut.groups) { alone = scoreDescription(described, &best) }
        } else {
            alone = scoreDescription(described, &best)
        }
        if let alone = alone { catsFirst(&best, alone) }
        if typed.count > 1 {
            let pair = typed.enumerated().map { n, side in
                side.enumerated().flatMap { apart($0.element, first: n == 0 && $0.offset == 0) }
            }
            scorePair(pair[0], pair[1], &best)
        }

        // Pack (score desc, Gboard rank asc, position) into one number to sort on.
        var order: [Int64] = []
        for i in best.indices where best[i] != 0 {
            let rank = Int64(left[i] + right[i])
            order.append(((100_000 - Int64(best[i])) << 40) | (rank << 20) | Int64(i))
        }
        order.sort()
        var rows = order.prefix(limit).map { Int($0 & 0xFFFFF) }
        if typed.count == 1 { cover(&rows) }
        return rows
    }

    /// Something of everything said. Two things half remembered may be of two images: "cat
    /// sitting in a rose" is ten sitting cats, and the cat made with the rose comes after
    /// them all. When no image on the first screen has one of the things said, the first
    /// image that surely has it is moved up to the third place (the second and third, for
    /// two such things). Every image before it keeps its place and the rest come one later.
    private func cover(_ rows: inout [Int]) {
        if said.count < 2 || rows.count <= K.screen { return }
        var moved: [Int] = [] // places in rows
        // Heaviest first; of two as heavy, the one said first.
        let byWeight = said.indices.sorted { a, b in
            said[a].weight != said[b].weight ? said[a].weight > said[b].weight : a < b
        }
        for k in byWeight {
            if moved.count == K.coverMost { break }
            let s = said[k]
            if (0..<K.screen).contains(where: { fit(s, rows[$0]) >= K.covered }) { continue }
            let at = (K.screen..<rows.count).first { (n: Int) -> Bool in
                let i = rows[n]
                return !moved.contains(n) && fit(s, i) >= K.coverSure
                    && (!saidCat || isCat[left[i]] || isCat[right[i]])
            }
            if let at = at { moved.append(at) }
        }
        if moved.isEmpty { return }
        let up = moved.map { rows[$0] }
        let rest = rows.indices.filter { !moved.contains($0) }.map { rows[$0] }
        let place = K.coverAt - up.count
        rows = Array(rest.prefix(place)) + up + Array(rest.dropFirst(place))
    }

    /// How well the image in row `i` fits one thing that was said.
    private func fit(_ s: Said, _ i: Int) -> Int {
        let k = captionAt[i]
        return max(s.emoji[left[i]], s.emoji[right[i]], k < 0 ? 0 : s.caption[k])
    }

    /// One thing a description said: its weight, and how well each emoji and each caption fits it.
    private struct Said {
        let weight: Int
        let emoji: [Int]
        let caption: [Int]
    }

    /// What the last description said, thing by thing, and whether it said "cat": for `cover`.
    private var said: [Said] = []
    private var saidCat = false

    /// Where a row's own description is among `captionRows`, or -1.
    private lazy var captionAt: [Int] = {
        var at = [Int](repeating: -1, count: self.left.count)
        for (k, row) in self.captionRows.enumerated() { at[row] = k }
        return at
    }()

    // MARK: - What a query word may stand for

    private func add(_ list: [Int], _ q: Int, _ scale: Int, _ alts: inout [Int: Int]) {
        var n = 0
        while n < list.count {
            let q2 = scale * min(q, list[n + 1]) / 100
            if q2 > alts[list[n], default: 0] { alts[list[n]] = q2 }
            n += 2
        }
    }

    /// How surely `s` is a word: 2 for one of the index or a form of one, 1 for another real
    /// word, else 0. A `piece` of a search has to be a common word to count as one.
    private func standing(_ s: String, piece: Bool) -> Int {
        if piece && EmojiIndex.filler.contains(s) { return 1 }
        if lexiconSet.contains(s) { return 2 }
        if s.utf8.count < 3 { return 0 }
        var best = 0
        for (k, q) in keysOf(s) where q >= K.stem {
            if lexiconSet.contains(k) { return 2 }
            guard let entry = relatedTo(k) else { continue }
            let common = entry[0] == K.plainWord || entry[0].first == K.usualWord
            let real = entry.prefix(4).contains { !$0.isEmpty } || entry.count > K.images && !entry[K.images].isEmpty
            if common || !piece && real { best = 1 }
        }
        return best
    }

    /// The words that `a` and `b` are the pieces of, if the space between them was typed in the
    /// middle of a word or for a key of the row above the space bar; nil if they are two words.
    /// Several words it could be come with `K.either` between them. `last` says `b` ends the search.
    private func pieced(_ a: String, _ b: String, last: Bool) -> String? {
        let (countA, countB) = (a.utf8.count, b.utf8.count)
        if countA + countB < 3 || !(a + b).utf8.allSatisfy({ $0 >= 97 && $0 <= 122 }) || relatedTo(a + "_" + b) != nil {
            return nil
        }
        let sa = standing(a, piece: true)
        let sb = standing(b, piece: true)
        if sa > 0 && (EmojiIndex.cats.contains(a) || last && countB == 1) { return nil } // a word and the start of the next
        var found: [(word: String, standing: Int)] = []
        for key in K.missedKeys {
            let w = a + key + b
            if w.utf8.count >= 3 && !EmojiIndex.filler.contains(w) { found.append((w, standing(w, piece: false))) }
        }
        func either(_ wanted: Int) -> String? {
            let words = found.filter { $0.standing == wanted }.map { $0.word }
            return words.isEmpty ? nil : words.joined(separator: K.either)
        }
        if sa > 0 && (sb > 0 || last && starts(b)) {
            // Two words, or a word and what may be the start of the next: they are pieces only
            // of a word of the index, and only if it takes the missed key to make one.
            let words = sb > 0 && (EmojiIndex.filler.contains(a) || EmojiIndex.filler.contains(b))
            let whole = EmojiIndex.filler.contains(a + b) || found.contains { $0.word == a + b && $0.standing > 0 }
            return countA == 1 || words || whole ? nil : either(2)
        }
        let top = found.map { $0.standing }.max() ?? 0
        let need = last && countB <= 2 ? 2 : max(1, sa, sb) // the last word may be half typed
        return top >= need ? either(top) : nil
    }

    /// A word with the space bar hit in the middle of it, or for a key of the row above it, as
    /// the word it was: "smi le" is "smile", "ca dy" is "candy", "ba g" is "bag" or "bang". And
    /// two words with the space bar hit a keystroke too soon or too late, as `shifted` has them.
    private func rejoined(_ ws: [String]) -> [String] {
        var out: [String] = []
        var i = 0
        while i < ws.count {
            var w = i + 1 < ws.count ? pieced(ws[i], ws[i + 1], last: i + 2 == ws.count) : nil
            // "cat s ile" is "cat smile", not "cats ile".
            var held = false
            if w != nil && i + 2 < ws.count && standing(ws[i], piece: true) > 0 && standing(ws[i + 2], piece: true) == 0
                && pieced(ws[i + 1], ws[i + 2], last: i + 3 == ws.count) != nil {
                w = nil
                held = true
            }
            if w == nil && !held && i + 1 < ws.count,
               let two = shifted(ws[i], ws[i + 1], last: i + 2 == ws.count, first: i == 0) {
                out += two
                i += 2
                continue
            }
            out.append(w ?? ws[i])
            i += w != nil ? 2 : 1
        }
        return out
    }

    /// `a` and `b` with the space between them typed a keystroke too soon or too late, as the
    /// two words they were: "ca tsad" is "cat sad", "happyc at" is "happy cat". Nil if they are
    /// not that. `last` says `b` ends the search, `first` that `a` begins it.
    private func shifted(_ a: String, _ b: String, last: Bool, first: Bool) -> [String]? {
        if !(a + b).utf8.allSatisfy({ $0 >= 97 && $0 <= 122 }) { return nil }
        func word(_ s: String) -> Bool {
            EmojiIndex.filler.contains(s) && s.utf8.count >= 2 || s.utf8.count >= 3 && standing(s, piece: false) == 2
        }
        func none(_ s: String) -> Bool {
            s.utf8.count >= 3 && !EmojiIndex.filler.contains(s) && standing(s, piece: true) == 0
        }
        let (head, rest) = (String(b.prefix(1)), String(b.dropFirst()))
        // Most searches begin with "cat": "ca train" is a cat and rain, or a cat and a train.
        if first && a == "ca" && head == "t" && word(rest) {
            return ["cat", none(b) ? rest : rest + K.either + b]
        }
        // ... and "cats mile" is a cat's smile, if "mile" is no word of the index.
        if first && a == "cats" && !EmojiIndex.filler.contains(b) && standing(b, piece: false) < 2
            && side("s" + b, sure: true) {
            return ["cat", standing(b, piece: true) == 0 ? "s" + b : b + K.either + "s" + b]
        }
        // Not onto "cat", which "cats" says no more than; nor while the word may still be
        // being typed: "cat sto" is not "cats to".
        if !EmojiIndex.cats.contains(a) && none(b) && !(last && (starts(b) || begins(Array(b.utf8))))
            && word(a + head) && word(rest) {
            return [a + head, rest]
        }
        let (most, end) = (String(a.dropLast()), String(a.suffix(1)))
        if none(a) && word(most) && word(end + b) { return [most, end + b] }
        return nil
    }

    /// A word no list has that says by its ending what is missing, as the words for that:
    /// "hatless cat" is "cat without hat". The ones a list has mean something else, or more:
    /// "heartless", "speechless".
    private func lacking(_ ws: [String]) -> [String] {
        let gone = ws.filter { w in
            var none: [Int: Int] = [:]
            return w.utf8.count > 6 && w.hasSuffix("less") && !own(w) && family(String(w.dropLast(4)), 100, &none)
        }
        if gone.isEmpty { return ws }
        let rest = ws.filter { !gone.contains($0) }
        return (rest.isEmpty ? ["cat"] : rest) + gone.flatMap { ["without", String($0.dropLast(4))] }
    }

    /// What is said to be missing, as the one word there is for it: "no hope", "without hope"
    /// and "not any hope" are "hopeless". Only where nothing was described before it ("laughing
    /// no tears" is laughing, without the tears), not where a saying or a name has the words
    /// ("no way", "no mouth"), and not where the word means something else ("timeless").
    private func lessened(_ ws: [String]) -> [String] {
        if !ws.contains(where: { EmojiIndex.lessAfter.contains($0) || $0 == "not" }) { return ws }
        var out: [String] = []
        var n = 0
        while n < ws.count {
            let w = ws[n]
            var k = EmojiIndex.lessAfter.contains(w) ? 1 : (w == "not" && n + 1 < ws.count && ws[n + 1] == "any") ? 2 : 0
            if k == 1 && n + 2 < ws.count && EmojiIndex.lessSkip.contains(ws[n + 1]) { k = 2 } // "without a hope"
            if k > 0 && n + k < ws.count, let word = less(ws[n + k]), !spokenFor(ws, n, n + k + 1), !told(out) {
                out.append(word)
                n += k + 1
            } else {
                out.append(w)
                n += 1
            }
        }
        return out
    }

    /// The word for being without `x`, if there is one that means something: the index has it,
    /// or a list gives another word for it ("hopeless: desperate"), or images of its own. A
    /// loose link alone says too little: "tearless: eyed", "boneless: bee".
    private func less(_ x: String) -> String? {
        let stems = x.utf8.count > 3 && x.hasSuffix("s") && !x.hasSuffix("ss") ? [x, String(x.dropLast())] : [x]
        for s in stems where !EmojiIndex.lessNot.contains(s) && s.utf8.count >= 3 {
            let forms = s.hasSuffix("y") ? [s + "less", String(s.dropLast()) + "iless"] : [s + "less"]
            for c in forms {
                var none: [Int: Int] = [:]
                if family(c, 100, &none) { return c }
                guard let entry = relatedTo(c) else { continue }
                if EmojiIndex.lessTiers.contains(where: { tier in
                    tier < entry.count && entry[tier].contains { !EmojiIndex.marks.contains($0) }
                }) {
                    return c
                }
            }
        }
        return nil
    }

    /// True if a saying or an emoji's name has the words from `a` up to `b` among its own.
    private func spokenFor(_ ws: [String], _ a: Int, _ b: Int) -> Bool {
        for i in max(0, a - 6)...a {
            let (from, to) = (max(b, i + 2), min(i + K.phraseWords, ws.count))
            if from > to { continue }
            for j in from...to where knownPhrase(Array(ws[i..<j]), typing: j == ws.count) != nil { return true }
        }
        let said = " " + ws[a..<b].joined(separator: " ") + " "
        return ownPhrases.contains { $0.contains(said) }
    }

    /// True if the words describe something, the cat aside.
    private func told(_ ws: [String]) -> Bool {
        if ws.allSatisfy({ EmojiIndex.filler.contains($0) || EmojiIndex.cats.contains($0) }) { return false }
        var leftOut: Set<String> = []
        return terms(ws, leftOut: &leftOut).contains {
            !$0.small && !EmojiIndex.cats.contains($0.word) && !EmojiIndex.weak.contains($0.word)
        }
    }

    /// A word typed without its spaces, as the words it was: "bluehalo" is "blue halo". `first`
    /// says that it begins the search.
    private func apart(_ w: String, first: Bool) -> [String] {
        let letters = Array(w.utf8)
        if letters.count < 5 || !letters.allSatisfy({ $0 >= 97 && $0 <= 122 }) || own(w) || starts(w)
            || begins(letters) {
            return [w]
        }
        for k in stride(from: 2, to: letters.count - 1, by: 1) { // a phrase that a list has: "crystalball"
            let a = String(decoding: letters[..<k], as: UTF8.self)
            let b = String(decoding: letters[k...], as: UTF8.self)
            if relatedTo(a + "_" + b) != nil { return [a, b] }
        }
        // Most searches begin with "cat": with its "t" taken by the backspace key, which is
        // above the right end of the space bar, it is "ca" and the next word in one: "casad".
        let rest = String(decoding: letters[2...], as: UTF8.self)
        if first && w.hasPrefix("ca") && (EmojiIndex.filler.contains(rest) || side(rest, sure: true)) {
            return ["cat", rest]
        }
        let two = halves(letters)
        // Two words of the index around a key of the row above the space bar say more than a
        // likeness to one word does: "catbfish" is "cat fish", "highvfive" is "high five".
        if two.isEmpty, let sure = missed(letters, sure: true) { return sure }
        // With a word that sounds like it, or is one slip away, it is more likely one word misspelt.
        if alternatives(w, last: true).alts.values.contains(where: { $0 >= K.soundNear }) { return [w] }
        if !two.isEmpty { return evenest(two) ?? missed(letters, sure: false) ?? [w] }
        return missed(letters, sure: false) ?? evenest(thirds(letters)) ?? dropped(w, letters) ?? [w]
    }

    /// True for a word that the index or a list has, in some form.
    private func own(_ w: String) -> Bool {
        var none: [Int: Int] = [:]
        if family(w, 100, &none) { return true }
        return keysOf(w).contains { $0.value >= K.stem && relatedTo($0.key) != nil }
    }

    /// True if `w` is how a word of the index begins: it may still be being typed.
    private func starts(_ w: String) -> Bool {
        var lo = 0
        var hi = lexicon.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if lexicon[mid] < w { lo = mid + 1 } else { hi = mid }
        }
        return lo < lexicon.count && lexicon[lo].hasPrefix(w)
    }

    /// True if `w` is how a word or phrase of the dictionary begins: "carpen" is not "car pen".
    private func begins(_ w: [UInt8]) -> Bool {
        let at = firstLine(from: w) // the first line not before w: the one that begins with it, if any does
        if at >= related.count { return false }
        for k in w.indices where related[at + k] != w[k] { return false }
        return true
    }

    private func isWord(_ s: String) -> Bool {
        s.utf8.count >= 3 && (EmojiIndex.filler.contains(s) || lexiconSet.contains(s))
    }

    /// True for what may stand beside a space that was missed: a word of the index, a form of
    /// one, or a little word; if `sure`, a word of the index of three letters or more and no
    /// little word.
    private func side(_ s: String, sure: Bool) -> Bool {
        if sure { return s.utf8.count >= 3 && !EmojiIndex.filler.contains(s) && standing(s, piece: false) == 2 }
        return s.utf8.count >= 2 && (EmojiIndex.filler.contains(s) || standing(s, piece: false) == 2)
    }

    /// `letters` as two words with a key of the row above the space bar typed for the space
    /// between them: "catbsad" is "cat sad". `sure` is how `side` is to judge the two.
    private func missed(_ letters: [UInt8], sure: Bool) -> [String]? {
        let n = letters.count
        var found: [[String]] = []
        for k in stride(from: 1, to: n - 2, by: 1) where K.aboveSpace.contains(letters[k]) {
            let a = String(decoding: letters[..<k], as: UTF8.self)
            let b = String(decoding: letters[(k + 1)...], as: UTF8.self)
            if side(a, sure: sure) && side(b, sure: sure) { found.append([a, b]) }
        }
        return evenest(found)
    }

    /// `w` as two words with the backspace key, above the right end of the space bar, hit for
    /// the space between them, so that the first lost its last letter: "golcrown" is "gold
    /// crown" or "golf crown". Nil if it is as likely one word misspelt.
    private func dropped(_ w: String, _ letters: [UInt8]) -> [String]? {
        var found: [(whole: [String], rest: String)] = []
        for k in stride(from: 2, to: letters.count - 2, by: 1) {
            let a = String(decoding: letters[..<k], as: UTF8.self)
            let b = String(decoding: letters[k...], as: UTF8.self)
            if !side(b, sure: true) { continue }
            var whole = ["cat"] // the word most searches have
            if a != "ca" {
                whole = "abcdefghijklmnopqrstuvwxyz".map { a + String($0) }
                    .filter { EmojiIndex.filler.contains($0) || k >= 3 && standing($0, piece: false) == 2 }
            }
            if !whole.isEmpty && whole.count <= K.droppedMost { found.append((whole, b)) }
        }
        func key(_ p: (whole: [String], rest: String)) -> Int {
            (p.whole == ["cat"] ? 0 : 1_000) + abs(p.whole[0].utf8.count - p.rest.utf8.count)
        }
        guard let best = found.min(by: { key($0) < key($1) }) else { return nil }
        // A word two slips away that is not the one cut off: more likely that word misspelt.
        let said = best.whole.map { Array($0.utf8) }
        if alternatives(w, last: true).alts.contains(where: { $0.value >= K.typo2 && !said.contains(vocab[$0.key]) }) {
            return nil
        }
        return [best.whole.joined(separator: K.either), best.rest]
    }

    /// `letters` as two words of the index, every way there is.
    private func halves(_ letters: [UInt8]) -> [[String]] {
        let n = letters.count
        var found: [[String]] = []
        for k in stride(from: 3, through: n - 3, by: 1) {
            let a = String(decoding: letters[..<k], as: UTF8.self)
            let b = String(decoding: letters[k...], as: UTF8.self)
            if isWord(a) && isWord(b) { found.append([a, b]) }
        }
        return found
    }

    /// `letters` as three words of the index, where the middle one may be "on" or "of".
    private func thirds(_ letters: [UInt8]) -> [[String]] {
        let n = letters.count
        func text(_ from: Int, _ to: Int) -> String {
            String(decoding: letters[from..<to], as: UTF8.self)
        }
        var found: [[String]] = []
        for i in stride(from: 3, through: n - 5, by: 1) {
            let a = text(0, i)
            if !isWord(a) { continue }
            for j in stride(from: i + 2, through: n - 3, by: 1) {
                let (middle, b) = (text(i, j), text(j, n))
                if isWord(b) && (isWord(middle) || j - i == 2 && EmojiIndex.filler.contains(middle)) {
                    found.append([a, middle, b])
                }
            }
        }
        return found
    }

    /// Of the ways to cut a word in pieces: "cat" and a word if that is one, else the most even.
    private func evenest(_ found: [[String]]) -> [String]? {
        func key(_ p: [String]) -> Int {
            let lengths = p.map { $0.utf8.count }
            return (p[0] == "cat" ? 0 : 1_000) + lengths.max()! - lengths.min()!
        }
        return found.filter { p in p.contains { !EmojiIndex.filler.contains($0) } }.min { key($0) < key($1) }
    }

    /// Adds the words that are forms of `w`, and of words meaning the same. False if there are none.
    @discardableResult
    private func family(_ w: String, _ quality: Int, _ alts: inout [Int: Int]) -> Bool {
        var found = false
        for (k, q) in keysOf(w) {
            if let list = byKey[k] {
                add(list, q, quality, &alts)
                found = true
            }
            if q < K.stem { continue }
            guard let others = synonyms[k] else { continue }
            for other in others {
                for (k2, q2) in keysOf(other) {
                    if let list = byKey[k2] {
                        add(list, q2, quality * K.synonym / 100, &alts)
                        found = true
                    }
                }
            }
        }
        return found
    }

    /// What is known about a word the index lacks: lists of words it has, closest in meaning first.
    private func relatedTo(_ word: String) -> [[String]]? {
        let bytes = Array(word.utf8)
        let at = firstLine(from: bytes)
        if at >= related.count || compareKey(at, bytes) != 0 { return nil }
        return tiers(at)
    }

    /// Start of the first dictionary line whose word is not before `word`.
    private func firstLine(from word: [UInt8]) -> Int {
        var lo = 0
        var hi = related.count
        while lo < hi {
            var mid = (lo + hi) / 2
            while mid > lo && related[mid - 1] != K.newline { mid -= 1 }
            if compareKey(mid, word) < 0 {
                lo = lineEnd(mid) + 1
            } else {
                hi = mid
            }
        }
        return lo
    }

    private func lineEnd(_ start: Int) -> Int {
        var i = start
        while related[i] != K.newline { i += 1 }
        return i
    }

    private func compareKey(_ start: Int, _ word: [UInt8]) -> Int {
        var i = start
        var k = 0
        while true {
            let ended = related[i] == K.colon
            if ended || k == word.count {
                if ended && k == word.count { return 0 }
                return ended ? -1 : 1
            }
            let d = Int(related[i]) - Int(word[k])
            if d != 0 { return d }
            i += 1
            k += 1
        }
    }

    /// Start of the dictionary line for what `prefix` is the beginning of: a word or saying
    /// that at most `most` more letters finish, with no further word ("cant_wai" is
    /// "cant_wait"). One that a saying names images for comes before any other ("not awa" is
    /// "not awake", not "not away"), then the shortest. -1 if there is none.
    private func completed(_ prefix: [UInt8], _ most: Int) -> Int {
        var at = firstLine(from: prefix)
        var best = -1
        var least = Int.max
        while at < related.count {
            var i = at
            var k = 0
            while k < prefix.count && related[i] == prefix[k] {
                i += 1
                k += 1
            }
            if k < prefix.count { break } // the lines that begin with it have ended
            var more = 0
            var oneWord = true
            while related[i] != K.colon {
                if related[i] == K.underscore { oneWord = false }
                i += 1
                more += 1
            }
            let end = lineEnd(i)
            var parts = 0
            while i < end && parts < K.images {
                if related[i] == K.semicolon { parts += 1 }
                i += 1
            }
            let named = parts == K.images && i < end && related[i] != K.oppositeMark
            let rank = named ? more : more + K.unnamed
            if oneWord && more <= most && rank < least {
                best = at
                least = rank
            }
            at = end + 1
        }
        return best
    }

    private func tiers(_ lineStart: Int) -> [[String]] {
        var from = lineStart
        while related[from] != K.colon { from += 1 }
        let text = String(decoding: related[(from + 1)..<lineEnd(from)], as: UTF8.self)
        return text.split(separator: ";", omittingEmptySubsequences: false).map { tier in
            tier.split(separator: " ").map(String.init)
        }
    }

    /// Dictionary entries for the words one slip away from `w`.
    private func relatedNear(_ w: [UInt8]) -> [[[String]]] {
        var out: [[[String]]] = []
        var at = firstLine(from: [w[0]])
        while at < related.count && related[at] == w[0] {
            var colon = at
            while related[colon] != K.colon { colon += 1 }
            let length = colon - at
            if length >= 5 && abs(length - w.count) <= 1
                && EmojiIndex.distance(w, Array(related[at..<colon]), 1) <= 1 {
                out.append(tiers(at))
            }
            at = lineEnd(colon) + 1
        }
        return out
    }

    /// Adds the word a misspelling was meant to be and whatever else that word means, as much
    /// less surely as the fix is unsure: "rythm" is rhythm, and so a beat. The images a
    /// saying means by the word are only for a close fix: "wissle" is a whistle before it is
    /// "wise" with two slips, and the light bulb that goes with wise.
    private func mend(_ v: String, _ quality: Int, _ alts: inout [Int: Int]) {
        let known = family(v, quality, &alts)
        let close = quality >= K.soundNear
        if close, let entry = relatedTo(v), entry.count > K.images {
            addImages(entry[K.images], quality, &alts)
        }
        if !known { return } // only a list has it ("yoghurt"): it would be looked at as a misspelling in turn
        for (id, q) in alternatives(v, last: false).alts {
            if !close && vocab[id].first == K.imageMark { continue }
            let q2 = q * quality / 100
            if q2 > 0 && q2 > alts[id, default: 0] { alts[id] = q2 }
        }
    }

    /// Adds the words that are said just like the one typed, each as if it had been typed:
    /// "flew" may be "flu", "stake" the "steak" a saying has images for. A word that means
    /// something itself means that first: "pear" is seldom "pair", nor "knew" "new".
    private func addHeard(_ entry: [[String]], _ known: Bool, _ scale: Int, _ alts: inout [Int: Int]) {
        guard entry.count > K.sameSound else { return }
        let means = known || (0...K.images).contains { !entry[$0].isEmpty && entry[$0] != K.plainWord }
        let quality = (means ? K.heardKnown : K.heard) * scale / 100
        for v in entry[K.sameSound] {
            family(v, quality, &alts)
            if let line = relatedTo(v), line.count > K.images {
                addImages(line[K.images], quality, &alts)
            }
        }
    }

    /// Adds what a dictionary entry leads to.
    private func addRelated(_ entry: [[String]], _ tiers: [Int], _ scale: Int, _ alts: inout [Int: Int]) {
        for (tier, targets) in entry.enumerated() where tier < tiers.count && tiers[tier] > 0 {
            let quality = tiers[tier] * scale / 100
            if tier == K.images {
                addImages(targets, quality, &alts)
            } else {
                for target in targets where target != K.usualWord { kin(target, quality, &alts) }
            }
        }
    }

    /// `family` for a word the dictionary led to. One that fits a great many of the described
    /// images says little about which is meant: "cowardly" is also "yellow", and most of the
    /// cats are yellow.
    private func kin(_ w: String, _ quality: Int, _ alts: inout [Int: Int]) {
        var mine: [Int: Int] = [:]
        family(w, quality, &mine)
        for (v, q) in mine {
            let share = captionPost[v].count / 2 * 100 / max(captionRows.count, 1)
            let fit = share > K.broad ? q * K.broad / share : q
            if fit > alts[v, default: 0] { alts[v] = fit }
        }
    }

    /// Adds the images a saying means, which come best first: each fits a little less than
    /// the one before ("very angry" is the red face first), unless "=" in front of it says
    /// that it fits as well. A "-" in front of them all marks small talk, and is no image;
    /// nor is "--", which marks doubt that is small talk when it is said last.
    private func addImages(_ images: [String], _ quality: Int, _ alts: inout [Int: Int]) {
        var fit = quality
        var first = true
        for image in images where image != K.smallTalk && image != K.lastTalk {
            let tied = image.hasPrefix("=")
            if !first && !tied { fit = fit * K.next / 100 }
            first = false
            family(tied ? String(image.dropFirst()) : image, fit, &alts)
        }
    }

    /// The words of the index that `w` may stand for, each with a quality from 1 to 100: the
    /// word itself and its other endings, words that mean the same (synonyms.txt), what the
    /// dictionary says it is ("stallion" is a horse), what it goes with ("barista" and coffee),
    /// a likely misspelling, and words that start the same way. `last` says the word is the
    /// one still being typed, so it may be only the beginning of a word.
    /// Letters typed one at a time, as the word they spell: "s o s" is "sos", "u f o" is "ufo".
    private func spelled(_ ws: [String]) -> [String] {
        var out: [String] = []
        var i = 0
        while i < ws.count {
            var j = i
            while j < ws.count, ws[j].utf8.count == 1, let c = ws[j].utf8.first, c >= 97, c <= 122 { j += 1 }
            let n = j - i
            // Two letters that begin with "a" or "i" are an article or "I" and a letter.
            if n >= 3 || (n == 2 && ws[i] != "a" && ws[i] != "i") {
                let w = ws[i..<j].joined()
                if own(w) {
                    out.append(w)
                    i = j
                    continue
                }
            }
            out.append(ws[i])
            i += 1
        }
        return out
    }

    /// A stretched word as the word it was: "brrr" is "brr", "nooo" is "no".
    private func settle(_ w: String) -> String {
        let letters = Array(w.utf8)
        // The word with each letter that comes three or more times over cut to `most`.
        func cut(_ most: Int) -> String {
            var out: [UInt8] = []
            var i = 0
            while i < letters.count {
                var j = i
                while j < letters.count && letters[j] == letters[i] { j += 1 }
                let stretched = j - i >= 3 && letters[i] >= 97 && letters[i] <= 122
                out.append(contentsOf: repeatElement(letters[i], count: stretched ? most : j - i))
                i = j
            }
            return String(decoding: out, as: UTF8.self)
        }
        let two = cut(2)
        if two == w || alternatives(w, last: true).known { return w }
        for c in [two, cut(1)] where alternatives(c, last: true).known { return c }
        return two
    }

    private func alternatives(_ w: String, last: Bool) -> Alternatives {
        let cacheKey = last ? w : w + " "
        if let hit = cache[cacheKey] { return hit }
        if w.contains(K.either) { // one of several words: "ba g" is "bag" or "bang"
            let each = w.components(separatedBy: K.either).map { alternatives($0, last: false) }
            var merged: [Int: Int] = [:]
            for one in each { for (v, q) in one.alts where q > merged[v, default: 0] { merged[v] = q } }
            let result = Alternatives(alts: merged, known: each.contains { $0.known }, small: false)
            cache[cacheKey] = result
            return result
        }
        let bytes = Array(w.utf8)
        var alts: [Int: Int] = [:]
        var known = family(w, 100, &alts)
        // The dictionary entry for the word itself, else for the word it is a form of.
        var real = false
        var listed = false // some list has the word, if only the word vectors
        var small = false // said about no image: "now", "honestly"
        var plain = false // a common word, so not another word misspelt: "less" is not "legs"
        var usual = false // a common word that a list explains, and as little a misspelling
        let forms = keysOf(w).filter { $0.value >= K.stem }.sorted { a, b in
            if a.value != b.value { return a.value > b.value }
            let ownA = EmojiIndex.american(a.key) == a.key
            let ownB = EmojiIndex.american(b.key) == b.key
            return ownA != ownB ? ownA : a.key < b.key
        }
        for form in forms {
            guard let entry = relatedTo(form.key) else { continue }
            usual = entry[0].first == K.usualWord
            if entry[0] == K.plainWord {
                plain = true
                // Nothing more on its line: the word it is a form of may have one.
                if entry.dropFirst().allSatisfy({ $0.isEmpty }) { continue }
            }
            listed = true
            // A word the dictionary or a saying has is a real word; one that only the word
            // vectors have may be a misspelling they picked up.
            real = entry.prefix(4).contains { !$0.isEmpty } || (entry.count > K.images && !entry[K.images].isEmpty)
            let tiers = known ? K.relatedKnown : K.related
            addRelated(entry, tiers, form.value, &alts)
            addHeard(entry, known, form.value, &alts)
            small = entry.count > K.images && entry[K.images].first == K.smallTalk
            if entry.count <= K.images || entry[K.images].isEmpty {
                // "legends" has a line of its own, but the saying is for "legend".
                for other in forms where other.key != form.key {
                    guard let line = relatedTo(other.key), line.count > K.images, !line[K.images].isEmpty else { continue }
                    addImages(line[K.images], tiers[K.images] * other.value / 100, &alts)
                    real = true
                    small = line[K.images][0] == K.smallTalk
                    break
                }
            }
            break
        }
        if !known && bytes.count >= 4 {
            // A saying typed without its space: "slowcoach" is "slow coach".
            for k in 2..<(bytes.count - 1) {
                let joined = String(decoding: bytes[..<k], as: UTF8.self) + "_" + String(decoding: bytes[k...], as: UTF8.self)
                guard let entry = relatedTo(joined) else { continue }
                real = true
                listed = true
                addRelated(entry, K.phrase, 100, &alts)
            }
        }
        if last && !known && !real && !plain && bytes.count >= 4 {
            // Still being typed, and how a word of the dictionary begins: "stallio" is a horse.
            let at = completed(bytes, K.completeWordMost)
            if at >= 0 {
                var entry = tiers(at)
                if entry[0] == K.plainWord { entry[0] = [] }
                addRelated(entry, K.related, K.completeWord, &alts)
            }
        }
        if plain {
            real = true
            listed = true
            if alts.isEmpty { small = true } // it says nothing about any image: left out like small talk
        }
        if !known && !plain && !usual && bytes.count >= 4 {
            // Not a word the index has: try it as a misspelling. A real but unlisted word
            // ("moose") is less likely to be a slip for a listed one ("mouse"), and a common
            // one is none: "depth" is not "death", nor a "president" a "present".
            let limit = bytes.count < 6 ? 1 : 2
            var best = limit + 1
            var closest: [String] = []
            for (n, v) in lexiconBytes.enumerated() {
                if v[0] != bytes[0] || v.count < 4 { continue }
                let d = EmojiIndex.distance(bytes, v, limit)
                if d > limit || d > best { continue }
                if d < best { closest.removeAll() }
                best = d
                closest.append(lexicon[n])
            }
            if !real {
                // The one slip may be at the start of the word: "nalloon", "mbrella".
                let slips = EmojiIndex.firstSlips(w).filter { $0.utf8.count >= 4 && lexiconSet.contains($0) }
                if !slips.isEmpty {
                    if best > 1 { closest.removeAll() }
                    best = 1
                    closest.append(contentsOf: slips)
                }
            }
            // A word spelt the way it sounds: "sercus", "kristal". Not for a word that some
            // list has, which was more likely meant as it is.
            var sounds: [(String, Int)] = []
            var key: [UInt8] = []
            if !listed && bytes.allSatisfy({ $0 >= 97 && $0 <= 122 }) {
                let said = EmojiIndex.sound(w)
                key = Array(said.utf8)
                if key.count >= 2 {
                    // Those spelt nearly the same, else all of them unless the word is short,
                    // where many sound the same.
                    let same = bySound[said] ?? []
                    let close = same.filter { EmojiIndex.distance(w, $0, 2) <= 2 }
                    if !close.isEmpty {
                        for v in close { sounds.append((v, best > 1 ? K.soundNear : K.soundFar)) }
                    } else if key.count >= K.soundLong {
                        for v in same { sounds.append((v, K.soundFar)) }
                    }
                }
            }
            // A slip in a word only the dictionary knows: "aligator" -> "alligator" -> reptile.
            let near = best > 1 && !real && bytes.count >= 5 && sounds.isEmpty ? relatedNear(bytes) : []
            for entry in near { addRelated(entry, K.related, K.typoReal, &alts) }
            if key.count >= K.soundAlmostLong && sounds.isEmpty && near.isEmpty && best > limit {
                // ... or nearly the way it sounds, one sound out in a long word: "anaversy".
                var low = 4
                for (k, same) in bySound {
                    let other = Array(k.utf8)
                    if other.count < K.soundAlmostLong || EmojiIndex.distance(key, other, 1) > 1 { continue }
                    for v in same {
                        let d = EmojiIndex.distance(w, v, 3)
                        if d < low {
                            sounds.removeAll()
                            low = d
                        }
                        if d == low && d < 4 { sounds.append((v, K.soundAlmost)) }
                    }
                }
            }
            if near.isEmpty {
                for v in closest {
                    // The likeliest slip is the key next to the one meant: "nask" is "mask" before "nasa".
                    let q = best > 1 ? K.typo2 : EmojiIndex.oneKeyOff(w, v) ? K.typo1 + K.nextKey : K.typo1
                    mend(v, real ? q * K.typoReal / 100 : q, &alts)
                }
            }
            for (v, q) in sounds { mend(v, q, &alts) }
        }
        if bytes.count >= 2 && bytes.count <= 4 && !known && !listed && !plain && !usual
            && bytes.allSatisfy({ $0 >= 97 && $0 <= 122 }) && !(last && starts(w)) {
            // A few letters that no list has ("sry" is one that some do): a short word of the
            // index with one slip in it, which the search for misspellings above leaves alone
            // because so many short words are one slip from each other.
            let letters = Array(w)
            var tries: [String] = []
            if letters.count == 3 {
                for j in letters.indices { // one key beside the right one: "dpg"
                    for c in EmojiIndex.beside[letters[j], default: ""] {
                        var other = letters
                        other[j] = c
                        tries.append(String(other))
                    }
                }
                tries.append(String([letters[1], letters[0], letters[2]])) // two the wrong way round: "sda"
                tries.append(String([letters[0], letters[2], letters[1]]))
            }
            if letters.count <= 3 { // a letter left out, not the first: "lck", "sd"
                for j in 1...(letters.count == 3 ? 3 : 1) {
                    for c in "abcdefghijklmnopqrstuvwxyz" {
                        var other = letters
                        other.insert(c, at: j)
                        tries.append(String(other))
                    }
                }
            }
            for v in tries where lexiconSet.contains(v) { mend(v, K.shortSlip, &alts) }
            if letters.count == 4 {
                for j in 0..<3 where letters[j] == letters[j + 1] { // a letter twice: "saad"
                    var other = letters
                    other.remove(at: j)
                    let v = String(other)
                    if lexiconSet.contains(v) { mend(v, K.shortTwice, &alts) }
                }
                for j in 0..<4 { // two keys at once, the right one and the one beside it: "dogf"
                    var other = letters
                    other.remove(at: j)
                    let v = String(other)
                    var by: [Character] = []
                    if j > 0 { by.append(letters[j - 1]) }
                    if j < 3 { by.append(letters[j + 1]) }
                    if lexiconSet.contains(v)
                        && by.contains(where: { EmojiIndex.beside[$0, default: ""].contains(letters[j]) }) {
                        mend(v, K.shortSlip, &alts)
                    }
                }
            }
        }
        if bytes.count >= 3 && !known && !plain && !usual && (!listed || !bytes.contains(121))
            && bytes.allSatisfy({ $0 >= 97 && $0 <= 122 }) && EmojiIndex.bare(bytes) == bytes && !(last && starts(w)) {
            // Only the consonants, as a text typed fast has them: "hrt", "drgn", "blln" or "bln".
            // Some list has many such as the short name of something ("hrt" is a treatment,
            // "llm" a degree): that is kept, and comes after.
            for v in byBare[w] ?? [] { mend(v, K.bare, &alts) }
        }
        known = known || real
        if bytes.count >= 2 {
            // A word still being typed that is no word yet: one it is most of is likelier than
            // one it would be a slip for ("rocke" is the rocket, not a rock misspelt).
            let nearly = last && !known && !plain && bytes.count >= 4
            for (id, v) in vocab.enumerated() {
                if v[0] != bytes[0] { continue }
                let has = alts[id]
                let c = EmojiIndex.commonPrefix(bytes, v)
                if c == bytes.count {
                    if nearly && v.count - bytes.count <= K.nearlyLeft {
                        if (has ?? 0) < K.nearly { alts[id] = K.nearly }
                    } else if has == nil {
                        if bytes.count >= 4 && v.count - bytes.count <= 3 {
                            alts[id] = K.root
                        } else {
                            alts[id] = last ? K.prefix : K.prefixInner
                        }
                    }
                } else if has == nil && bytes.count >= 4 && c >= 4 && bytes.count - c <= 3 && v.count - c <= 3 {
                    // A word the dictionary explains is less likely another word's form:
                    // a "sweater" is clothing before it is "sweat" with another ending.
                    alts[id] = real && !plain ? K.rootReal : K.root
                }
            }
        }
        let result = Alternatives(alts: alts, known: known, small: small)
        cache[cacheKey] = result
        return result
    }

    /// The query as terms to look for; also splits "icecream" and joins "sun glasses". The
    /// words of small talk that were left out are added to `leftOut`.
    private func terms(_ words: [String], leftOut: inout Set<String>) -> [Term] {
        var idle: Set<String> = []
        return terms(words, leftOut: &leftOut, idle: &idle)
    }

    private func terms(_ words: [String], leftOut: inout Set<String>, idle: inout Set<String>) -> [Term] {
        let useful = EmojiIndex.useful(words)
        var out: [Term] = []
        var typed: [String] = [] // the word as typed that each term came from
        for (n, w) in useful.enumerated() {
            let found = alternatives(w, last: n == useful.count - 1)
            let bytes = Array(w.utf8)
            // Not while it is the start of a word the dictionary has: "carpen" is not "car pen".
            if !found.known && bytes.count >= 5 && !found.alts.values.contains(where: { $0 >= K.typo2 })
                && !begins(bytes) {
                var split: (String, String)?
                var gap = Int.max
                for k in 2..<(bytes.count - 1) {
                    let a = String(decoding: bytes[..<k], as: UTF8.self)
                    let b = String(decoding: bytes[k...], as: UTF8.self)
                    if vocabId[a] == nil || vocabId[b] == nil { continue }
                    if abs(k - (bytes.count - k)) < gap {
                        gap = abs(k - (bytes.count - k))
                        split = (a, b)
                    }
                }
                if let split = split {
                    out.append(Term(word: split.0, alts: alternatives(split.0, last: true).alts))
                    out.append(Term(word: split.1, alts: alternatives(split.1, last: true).alts))
                    typed.append(w)
                    typed.append(w)
                    continue
                }
            }
            out.append(Term(word: w, alts: found.alts, small: found.small))
            typed.append(w)
        }
        if out.count > 1 {
            for k in 0..<(out.count - 1) {
                // Not across "not": "trying not to laugh" is not the saying "not laughing".
                if out[k].word == "not" || EmojiIndex.begunAs[out[k].word] != nil { continue }
                let joined = alternatives(out[k].word + out[k + 1].word, last: true)
                if !joined.known { continue }
                for (v, q) in joined.alts where q >= K.strong {
                    if q > out[k].alts[v, default: 0] { out[k].alts[v] = q }
                    if q > out[k + 1].alts[v, default: 0] { out[k + 1].alts[v] = q }
                }
            }
        }
        // "first aid", "snake eyes", "moby dick": a phrase the dictionary knows says more than
        // its words do. The longest phrases are taken first, each word going to one at most.
        var found: [(at: Int, size: Int, entry: [[String]], scale: Int)] = []
        if words.count > 1 {
            for i in 0..<(words.count - 1) {
                var n = min(K.phraseWords, words.count - i)
                while n >= 2 {
                    if let hit = knownPhrase(Array(words[i..<(i + n)]), typing: i + n == words.count) {
                        found.append((i, n, hit.entry, hit.scale))
                        break
                    }
                    n -= 1
                }
            }
        }
        found.sort { a, b in a.size != b.size ? a.size > b.size : a.at < b.at }
        var taken = [Bool](repeating: false, count: words.count)
        var spoken: Set<String> = [] // every word of the small talk, the filler ones too
        var claimed: Set<String> = [] // the words of sayings that mean something: the "x" of "x eyes"
        var doubted: Set<String> = [] // the words of doubt said last that is an image as well
        for f in found {
            let places = f.at..<(f.at + f.size)
            if places.contains(where: { taken[$0] }) { continue }
            for k in places { taken[k] = true }
            let span = Array(words[places])
            let images = f.entry.count > K.images ? f.entry[K.images] : []
            var alts: [Int: Int] = [:]
            if images.first == K.opposite {
                // "not awake": whatever "asleep" means, as if that had been typed.
                for other in f.entry[0] {
                    for (v, q) in alternatives(other, last: false).alts where q * f.scale / 100 > alts[v, default: 0] {
                        alts[v] = q * f.scale / 100
                    }
                }
            } else {
                addRelated(f.entry, K.phrase, f.scale, &alts)
            }
            // A saying that means certain images: those fit each of its words fully, and
            // images that only fit the words as they stand fit them less.
            let means = images.contains { $0 != K.smallTalk && $0 != K.lastTalk && $0 != K.opposite }
            // Doubt said last ("cat with a hat i forget") is about the search. If it is an
            // image too (the forgetful face), it counts a little, as a word of position does:
            // "cat arms out dont know" is still the shrug. Anywhere else it is the
            // description: "cat i forgot my keys".
            let saidLast = images.first == K.lastTalk
                && words[(f.at + f.size)...].allSatisfy { EmojiIndex.filler.contains($0) }
            let doubt = saidLast && means
            let talk = images.first == K.smallTalk || (saidLast && !means)
            if talk { spoken.formUnion(span) } else { claimed.formUnion(span) }
            if doubt { doubted.formUnion(span) }
            // "not awake", "doesnt care": what its words mean on their own is what is not meant.
            let denied = !alts.isEmpty && (span[0] == "not" || EmojiIndex.begunAs[span[0]] != nil
                || (EmojiIndex.spelt[span[0]] != nil && span[1] == "not"))
            let inSpan = out.indices.filter { span.contains(typed[$0]) }
            if means && !denied && !inSpan.isEmpty && inSpan.allSatisfy({ EmojiIndex.weak.contains(out[$0].word) }) {
                // A saying of position words only ("on top of something", "around it"): they
                // are what is described here, so the saying counts as any other word does.
                let key = span.joined(separator: "_")
                var merged = [Int: Int]()
                for k in inSpan {
                    for (v, q) in out[k].alts where q * K.literal / 100 > merged[v, default: 0] {
                        merged[v] = q * K.literal / 100
                    }
                }
                for (v, q) in alts where q > merged[v, default: 0] { merged[v] = q }
                out[inSpan[0]] = Term(word: key, alts: merged, small: talk)
                typed[inSpan[0]] = key
                for k in inSpan.dropFirst().reversed() {
                    out.remove(at: k)
                    typed.remove(at: k)
                }
                continue
            }
            var used = false
            for k in out.indices where span.contains(typed[k]) {
                used = true
                out[k].small = talk
                // The cat of a saying is still a cat: "cat nap" is a cat asleep, and an image
                // with no cat in it is not all of "cat sleeping on a pizza". Only the images
                // a saying names fit the word as a cat does.
                let own = EmojiIndex.cats.contains(out[k].word)
                if denied {
                    out[k].alts.removeAll()
                } else if means && !own {
                    for v in Array(out[k].alts.keys) { out[k].alts[v] = out[k].alts[v]! * K.literal / 100 }
                }
                for (v, q) in alts where q > out[k].alts[v, default: 0] && (!own || vocab[v].first == K.imageMark) {
                    out[k].alts[v] = q
                }
            }
            if means && !used { // "as if": no word of it counts on its own
                let key = span.joined(separator: "_")
                out.append(Term(word: key, alts: alts, small: talk))
                typed.append(key)
                if doubt { doubted.insert(key) }
            }
        }
        // How much of a thing there is says little beside the thing: "full of rage" is the
        // rage, "covered in hearts" the hearts and "a pair of sunglasses" the sunglasses,
        // before whatever else is full, covered or a pair.
        var much: Set<String> = []
        if words.count > 2 {
            for n in 0..<(words.count - 2) where !claimed.contains(words[n])
                && EmojiIndex.much[words[n]]?.contains(words[n + 1]) == true {
                much.insert(words[n])
            }
        }
        if !much.isEmpty && out.contains(where: {
            !$0.small && !EmojiIndex.cats.contains($0.word) && !EmojiIndex.weak.contains($0.word) && !much.contains($0.word)
        }) {
            for k in out.indices where much.contains(out[k].word) { out[k].slight = true }
        }
        // Between two names, a word for the mixing says nothing more: "cat x dog" is cat + dog.
        for w in words where EmojiIndex.mixing.contains(w) && !claimed.contains(w) { leftOut.insert(w) }
        // So does a word that says the two are one thing: "cat that looks like a rock".
        for (n, w) in words.enumerated() where EmojiIndex.same.contains(w) || EmojiIndex.standsIn(words, n) {
            leftOut.insert(w)
        }
        // The little words that no saying has say no more than "with" does: "cat holding a
        // crown", "cat on a cloud" and "cat crown or something" name both halves of an image.
        for w in words where EmojiIndex.filler.contains(w) && !claimed.contains(w) { idle.insert(w) }
        // "The ghost one", "the one with a hat", "those heart ones": the word stands for the
        // image and says nothing about it. Before what it counts ("one eye", "one big tooth")
        // it is the number.
        for k in out.indices {
            let o = typed[k]
            if (o != "one" && o != "ones") || claimed.contains(o) || spoken.contains(o) { continue }
            let talk = spoken.union(out.indices.filter { out[$0].small }.map { typed[$0] })
            let at = words.indices.filter { words[$0] == o }
            let stands = at.allSatisfy { (n: Int) -> Bool in
                if o == "ones" || n == words.count - 1 { return true }
                let next = words[n + 1]
                return EmojiIndex.filler.contains(next) || EmojiIndex.weak.contains(next)
                    || EmojiIndex.cats.contains(next) || talk.contains(next)
            }
            if !at.isEmpty && stands { out[k].small = true }
        }
        // A little word while it is being typed says nothing yet: "happy cat wit" is on the
        // way to "happy cat with a bow", and what "happy cat" found is still what is meant.
        // Nor does the first letter of the next word: "happy cat w". A letter that is in no
        // image is no more than "cat" even when nothing else is said: "cat b".
        if let last = words.last, !taken[words.count - 1] {
            if EmojiIndex.beginsLittle.contains(last) {
                for k in out.indices where typed[k] == last { out[k].small = true }
            } else if words.count > 1, last.utf8.count == 1, let c = last.utf8.first, c >= 97, c <= 122 {
                for k in out.indices.reversed() where typed[k] == last {
                    out[k].small = true
                    if out[k].alts.isEmpty {
                        out.remove(at: k)
                        typed.remove(at: k)
                        leftOut.insert(last)
                    }
                }
            }
        }
        // Small talk ("right now", "i think") is left out when something else in the search
        // describes the image; alone, it means what it always did.
        let described = out.indices.contains { (k: Int) -> Bool in
            !out[k].small && !EmojiIndex.cats.contains(out[k].word) && !EmojiIndex.weak.contains(out[k].word)
                && !doubted.contains(typed[k])
        }
        if described {
            leftOut.formUnion(spoken)
            leftOut.formUnion(doubted)
            for k in out.indices where out[k].small { leftOut.insert(typed[k]) }
            for k in out.indices where doubted.contains(typed[k]) { out[k].slight = true }
            out.removeAll { $0.small }
        }
        return out
    }

    /// The dictionary entry for a run of words, allowing other endings on the first and last.
    /// With `typing`, the last word may be unfinished: the saying is then the one it begins, so
    /// that "cant wai" already shows what "cant wait" will.
    private func knownPhrase(_ span: [String], typing: Bool = false) -> (entry: [[String]], scale: Int)? {
        // "does not care" is "doesnt care".
        if span.count > 2, span[1] == "not", let joined = EmojiIndex.spelt[span[0]],
           let hit = knownPhrase([joined] + Array(span[2...]), typing: typing) {
            return hit
        }
        let middle = Array(span[1..<(span.count - 1)])
        // "isnt happy", "never smiling": the saying is listed as "not happy", "not smiling".
        var firsts = endings(span[0])
        for word in EmojiIndex.begunAs[span[0]] ?? [] { firsts.append((word: word, quality: 100)) }
        for a in firsts {
            for b in endings(span[span.count - 1]) {
                let key = ([a.word] + middle + [b.word]).joined(separator: "_")
                if let entry = relatedTo(key) {
                    return (entry: entry, scale: min(a.quality, b.quality))
                }
            }
        }
        // Not when it is two words and the last is a word already: "red car" is not "red card"
        // unfinished. After "not" it may be: "not coo" is on the way to "not cool".
        let done = span.count == 2 && span[0] != "not" && EmojiIndex.begunAs[span[0]] == nil && whole(span[1])
        if typing && !done && span[span.count - 1].utf8.count >= K.completeFrom {
            for a in firsts {
                let prefix = ([a.word] + span.dropFirst()).joined(separator: "_")
                let at = completed(Array(prefix.utf8), K.completeMost)
                if at >= 0 { return (entry: tiers(at), scale: a.quality * K.complete / 100) }
            }
        }
        return nil
    }

    /// True for a word that the index or the dictionary has just as it is typed. One that only
    /// the word vectors have may be anything: "wai" is no word.
    private func whole(_ w: String) -> Bool {
        if lexiconSet.contains(w) { return true }
        guard let entry = relatedTo(w) else { return false }
        return entry.prefix(4).contains { !$0.isEmpty } || (entry.count > K.images && !entry[K.images].isEmpty)
    }

    /// Where a description turns to what the image is not: "hat not cowboy or party" wants a
    /// hat that is neither a cowboy's nor a party one. Nil if it never does. A saying is left
    /// alone: "sorry not sorry", "no way", and "not happy" when nothing is described before it.
    private func unwanted(_ words: [String]) -> (wanted: [String], groups: [[String]])? {
        if words.count < 3 { return nil }
        let text = " " + words.joined(separator: " ") + " "
        for n in 1..<(words.count - 1) {
            let w = words[n]
            let pair = EmojiIndex.notPairs[w] == words[n + 1]
            if (!EmojiIndex.nots.contains(w) && w != "no" && !pair) || EmojiIndex.notApart.contains(words[n + 1]) { continue }
            // Part of a saying or a name that began before it: "sorry not sorry", "see no evil".
            var within = false
            for i in max(0, n - K.phraseWords + 1)..<n where !within {
                let most = min(K.phraseWords, words.count - i)
                if n - i + 1 > most { continue }
                for k in (n - i + 1)...most where knownPhrase(Array(words[i..<(i + k)]), typing: i + k == words.count) != nil {
                    within = true
                    break
                }
            }
            if within { continue }
            if ownPhrases.contains(where: { $0.contains(" " + w + " ") && text.contains($0) }) { continue }
            var starts = false
            let most = min(K.phraseWords, words.count - n)
            if most >= 2 {
                for k in 2...most where knownPhrase(Array(words[n..<(n + k)]), typing: n + k == words.count) != nil {
                    starts = true
                    break
                }
            }
            var leftOut: Set<String> = []
            let described = terms(Array(words[..<n]), leftOut: &leftOut).contains {
                !$0.small && !EmojiIndex.cats.contains($0.word) && !EmojiIndex.weak.contains($0.word)
            }
            if starts && (w == "no" || !described) { continue } // a saying: "no way", "cat not happy"
            if w == "no" && !described { continue } // "cat with no face": the one that has none, not all the others
            var wanted = Array(words[..<n])
            var groups: [[String]] = []
            var group: [String] = []
            var not = true
            for x in words[(n + 1)...] {
                if EmojiIndex.nots.contains(x) || x == "no" || x == "but" || (not && EmojiIndex.notBreaks.contains(x)) {
                    not = x != "but" // "not smiling but angry": angry is wanted again
                    if !group.isEmpty { groups.append(group) }
                    group = []
                } else if not {
                    group.append(x)
                } else {
                    wanted.append(x)
                }
            }
            if !group.isEmpty { groups.append(group) }
            groups.removeAll { g in g.allSatisfy { EmojiIndex.filler.contains($0) } }
            if groups.isEmpty { continue }
            if !described && !wanted.contains(where: { EmojiIndex.cats.contains($0) }) { wanted.insert("cat", at: 0) }
            return (wanted, groups)
        }
        return nil
    }

    /// Sends the images that are what was not wanted to the end, the surer the further. False,
    /// and `best` is as it was, if the words give nothing to go by.
    private func markDown(_ best: inout [Int], _ groups: [[String]]) -> Bool {
        var worst = [Int](repeating: 0, count: best.count)
        var spare = [Bool](repeating: false, count: names.count) // named for lacking it: the one that was meant
        var told = false
        for g in groups {
            var leftOut: Set<String> = []
            let terms = self.terms(g, leftOut: &leftOut).filter { !EmojiIndex.cats.contains($0.word) }
            if terms.isEmpty { continue }
            // Words that mean the same count ("not crying" is not sobbing either), unless that
            // takes in too many images: "not gold" is then not every yellow cat, and "without a
            // face" says too little to go by.
            var narrowEnough: [Int]?
            for least in [K.unwanted, K.stem] {
                let found = fitsAll(terms, least)
                var many = 0
                for i in captionRows where found[i] >= K.unwanted { many += 1 }
                if many * 100 <= captionRows.count * K.unwantedMost {
                    narrowEnough = found
                    break
                }
            }
            guard let fit = narrowEnough else { continue }
            told = true
            for i in worst.indices where fit[i] > worst[i] { worst[i] = fit[i] }
            let said = g.filter { !EmojiIndex.filler.contains($0) }
            for e in names.indices where lacks[e].isSuperset(of: said) { spare[e] = true }
        }
        if !told { return false }
        for i in best.indices where best[i] != 0 {
            if spare[left[i]] || spare[right[i]] {
                best[i] += K.all
            } else if worst[i] >= K.unwanted {
                best[i] = max(1, best[i] * (100 - worst[i]) / 100)
            }
        }
        return true
    }

    /// How well each image fits every one of `terms`, 0 to 100, going by words at least `least` sure.
    private func fitsAll(_ terms: [Term], _ least: Int) -> [Int] {
        var fit = [Int](repeating: 100, count: left.count)
        for t in terms {
            let (e, c) = termScores(t.alts, least: least)
            var one = [Int](repeating: 0, count: left.count)
            for i in one.indices { one[i] = max(e[left[i]], e[right[i]]) }
            for (k, i) in captionRows.enumerated() where c[k] > one[i] { one[i] = c[k] }
            for i in fit.indices where one[i] < fit[i] { fit[i] = one[i] }
        }
        return fit
    }

    /// A word, then the words it may be a form of: "blowing" -> blowing, blow, blowe.
    private func endings(_ w: String) -> [(word: String, quality: Int)] {
        var out: [(word: String, quality: Int)] = [(word: w, quality: 100)]
        let forms = keysOf(w).sorted { a, b in
            a.value != b.value ? a.value > b.value : a.key < b.key
        }
        for form in forms where form.key != w && form.value >= K.stem {
            out.append((word: form.key, quality: form.value))
        }
        return out
    }

    /// How well each emoji fits a term (0 to 80), and how well each description does (0 to 100).
    private func termScores(_ alts: [Int: Int], least: Int = 0) -> (emoji: [Int], caption: [Int]) {
        var e = [Int](repeating: 0, count: names.count)
        var c = [Int](repeating: 0, count: captionRows.count)
        for (v, q) in alts where q >= least {
            let ep = emojiPost[v]
            var n = 0
            while n < ep.count {
                e[ep[n]] = max(e[ep[n]], ep[n + 1] * q / 100)
                n += 2
            }
            let cp = captionPost[v]
            n = 0
            while n < cp.count {
                c[cp[n]] = max(c[cp[n]], cp[n + 1] * q / 100)
                n += 2
            }
        }
        return (e, c)
    }

    /// Rare words say more about which picture is meant than common ones.
    private func weight(_ term: Term) -> Int {
        if EmojiIndex.weak.contains(term.word) { return 1 }
        let least = term.alts.values.contains(where: { $0 >= K.strong }) ? K.strong : 0
        let scores = termScores(term.alts, least: least)
        var found = 0
        for score in scores.caption where score > 0 { found += 1 }
        for i in scores.emoji.indices where scores.emoji[i] > 0 { found += uses[i] }
        let ratio = size / max(found, 1)
        return K.weightBase + Int.bitWidth - ratio.leadingZeroBitCount
    }

    // MARK: - Scoring

    /// "cat + fire": the images made of an emoji that `a` names and one that `b` names go first.
    private func scorePair(_ a: [String], _ b: [String], _ best: inout [Int]) {
        let sa = phraseScores(a)
        let sb = phraseScores(b)
        for i in best.indices {
            let l = left[i]
            let r = right[i]
            var pair = 0
            if sa[l] >= K.sideNames && sb[r] >= K.sideNames { pair = sa[l] + sb[r] }
            if sa[r] >= K.sideNames && sb[l] >= K.sideNames { pair = max(pair, sa[r] + sb[l]) }
            if pair > 0 { best[i] = K.pairFirst + pair }
        }
    }

    /// How well each emoji, on its own, matches a whole phrase; 0 means it doesn't.
    private func phraseScores(_ words: [String]) -> [Int] {
        let phrase = words.joined(separator: " ")
        let useful = EmojiIndex.useful(words)
        var leftOut: Set<String> = []
        let per = terms(words, leftOut: &leftOut).map { termScores($0.alts).emoji }
        return names.indices.map { (i: Int) -> Int in
            if nameKey[i] == useful { return K.sideNames + 80 }
            var total = 0
            for e in per {
                if e[i] == 0 {
                    total = 0
                    break
                }
                total += e[i]
            }
            let score = total / per.count
            return phrases[i].contains(phrase) ? max(score, K.sideNames) : score
        }
    }

    /// A search that says "cat" is for an image with a cat in it: one without counts for less,
    /// however well it fits the other words. (Not the lion, nor the paw prints, which the word
    /// "cat" also finds.) Nor does a cat that fits nothing else that was said come before an
    /// image of what was said: "cat marriage" has no cat with a ring to show. `alone` is what
    /// the word "cat" alone gives each described image.
    private func catsFirst(_ best: inout [Int], _ alone: [Int]) {
        var fits = [Bool](repeating: false, count: best.count)
        for k in captionRows.indices {
            let i = captionRows[k]
            fits[i] = (isCat[left[i]] || isCat[right[i]]) && best[i] > alone[k]
        }
        for i in best.indices where !fits[i] {
            best[i] = best[i] * K.noCat / 100
        }
    }

    /// Each term counts in proportion to its weight, up to 1000 in all. On top: `all` when
    /// every term fits, and less of it the less surely the worst of them does (a loose
    /// association with each word is not the image that has them all); `caption` when the
    /// image's own description has them all, `adjacent`
    /// when two neighbouring query words are neighbours in the description ("blue hat").
    /// Gives back what the word "cat" alone gives each described image, for `catsFirst`, or
    /// nil if the words do not say "cat".
    private func scoreDescription(_ words: [String], _ best: inout [Int]) -> [Int]? {
        let useful = EmojiIndex.useful(words)
        var leftOut: Set<String> = []
        var idle: Set<String> = []
        let terms = self.terms(words, leftOut: &leftOut, idle: &idle)
        let scores = terms.map { termScores($0.alts) }
        // "Cat dressed as a martian": how the cat came to be the thing says little when the
        // thing is said too, so the alien comes before every cat in a costume.
        let asIf = EmojiIndex.asIf(words)
        let told = terms.contains { (t: Term) -> Bool in
            !t.small && !t.slight && !EmojiIndex.cats.contains(t.word) && !EmojiIndex.weak.contains(t.word)
                && !asIf.contains(t.word) && !EmojiIndex.asIfGlue.contains(t.word)
        }
        let faint: Set<String> = told ? asIf : []
        let weights = terms.map { $0.slight || faint.contains($0.word) ? 1 : weight($0) }
        let total = weights.reduce(0, +)
        // Words like "on" and "behind" help the order but an image need not have them, and
        // nor need it have a colour, which is easily misremembered, or a size or the like.
        let loose = terms.map {
            $0.slight || EmojiIndex.weak.contains($0.word) || EmojiIndex.hues.contains($0.word)
                || EmojiIndex.vague.contains($0.word) || faint.contains($0.word)
        }
        let strongCount = loose.filter { !$0 }.count
        let need = strongCount == 0 ? terms.count : strongCount
        let counted = loose.map { !$0 || need == terms.count }
        said = terms.indices.filter { counted[$0] && weights[$0] > 1 && !EmojiIndex.cats.contains(terms[$0].word) }
            .map { Said(weight: weights[$0], emoji: scores[$0].emoji, caption: scores[$0].caption) }
        saidCat = words.contains { EmojiIndex.cats.contains($0) }
        // The whole query names one emoji, e.g. "four leaf clover". A name misspelt is still
        // the name: "eyws" is the eyes emoji, as "eyes" is.
        let phrase = words.joined(separator: " ")
        let slips = mended(useful)
        let whole: [Int] = names.indices.map { (i: Int) -> Int in
            let key = nameKey[i]
            if key == useful { return K.wholeName }
            if !slips.isEmpty && key.count == useful.count {
                var off = 0
                for n in key.indices where off >= 0 && key[n] != useful[n] {
                    if let q = slips[n]?[key[n]] { off += (100 - q) / 10 } else { off = -1 }
                }
                if off >= 0 { return K.wholeName - off }
            }
            if useful.count > 1 && phrases[i].contains(phrase) { return K.wholePhrase }
            return 0
        }

        for i in best.indices {
            let l = left[i]
            let r = right[i]
            var sum = 0
            var matched = 0
            var least = K.allSure // the worst fit of any counted word
            var usesLeft = false
            var usesRight = false
            for t in terms.indices {
                let a = scores[t].emoji[l]
                let b = scores[t].emoji[r]
                if a == 0 && b == 0 { continue }
                sum += max(a, b) * weights[t]
                if counted[t] {
                    matched += 1
                    least = min(least, max(a, b))
                }
                if a >= b { usesLeft = true }
                if b >= a { usesRight = true }
            }
            var score = sum * 10 / total
            if matched == need {
                // Prefer pictures where both halves are part of the description.
                score += K.all * least / K.allSure + (usesLeft && usesRight && l != r ? K.both : 0)
            }
            best[i] = max(score, whole[l], whole[r])
        }

        var adjacent = [Int](repeating: 0, count: captionRows.count)
        if terms.count > 1 {
            let sure: [Set<Int>] = terms.map { term in
                Set(term.alts.filter { $0.value >= K.adjacentMin }.keys)
            }
            for t in 0..<(terms.count - 1) {
                let first = sure[t]
                let second = sure[t + 1]
                for k in adjacent.indices where adjacent[k] < K.adjacentMax {
                    let together = captionPairs[k].contains { (pair: Int) -> Bool in
                        let x = pair >> 32
                        let y = pair & 0xFFFF_FFFF
                        return (first.contains(x) && second.contains(y)) || (second.contains(x) && first.contains(y))
                    }
                    if together { adjacent[k] += 1 }
                }
            }
        }
        var alone = [Int](repeating: 0, count: captionRows.count)
        for k in captionRows.indices {
            let i = captionRows[k]
            var sum = 0
            var cat = 0
            var matched = 0
            var least = K.allSure
            var inCaption = 0
            for t in terms.indices {
                let c = scores[t].caption[k]
                let s = max(c, scores[t].emoji[left[i]], scores[t].emoji[right[i]])
                if s == 0 { continue }
                sum += s * weights[t]
                if EmojiIndex.cats.contains(terms[t].word) { cat += s * weights[t] }
                if !counted[t] { continue }
                matched += 1
                least = min(least, s)
                if c > 0 { inCaption += 1 }
            }
            var score = sum * 10 / total + adjacent[k] * K.adjacent
            if matched == need { score += K.all * least / K.allSure + (inCaption == need ? K.caption : 0) }
            best[i] = max(best[i], score)
            alone[k] = cat * 10 / total
        }

        // The query is the names of both halves of an image and nothing more: "cat with a
        // crown" is cat + crown, but "cat on the house" is not cat + house.
        let said = Set(words.filter { !EmojiIndex.glue.contains($0) })
        let rest = said.subtracting(leftOut) // small talk may be there too: "cat crown i think"
        let named = rest.subtracting(idle) // ... and little words: "cat holding a crown"
        let part = nameWords.map { !$0.isEmpty && $0.isSubset(of: said) }
        // A word for mixing with one name only is a word like any other: "cat half".
        let mixed = said.contains { EmojiIndex.mixing.contains($0) && leftOut.contains($0) }
        for i in best.indices {
            let l = left[i]
            let r = right[i]
            if mixed && l == r { continue }
            if part[l] && part[r] && named.isSubset(of: nameWords[l].union(nameWords[r])) {
                best[i] = max(best[i], K.wholePair)
            }
        }
        if !asIf.isEmpty {
            // "cat dressed as a ghost" is cat + ghost, whether or not it looks dressed up. A
            // name may have a little word of its own: "face in clouds".
            let around = rest.subtracting(asIf)
            let thing = around.subtracting(EmojiIndex.asIfGlue).subtracting(idle)
            let part3 = nameWords.map { $0.isSubset(of: around) && !$0.isDisjoint(with: thing) }
            for i in best.indices {
                let l = left[i]
                let r = right[i]
                if l != r && part3[l] && part3[r] && thing.isSubset(of: nameWords[l].union(nameWords[r])) {
                    best[i] = max(best[i], K.wholePair)
                }
            }
        }
        let saysCat = terms.contains(where: { (t: Term) -> Bool in EmojiIndex.cats.contains(t.word) && !t.alts.isEmpty })
        let catAlone: [Int]? = saysCat ? alone : nil
        // A name misspelt is still the name: "cat eyws" is cat + eyes, before every image that
        // has eyes.
        var wrong: [String: [String: Int]] = [:]
        for (n, meant) in slips { wrong[useful[n]] = meant }
        guard !wrong.isEmpty, wrong.keys.allSatisfy({ rest.contains($0) }) else { return catAlone }
        let allowed = said.subtracting(wrong.keys).union(wrong.values.flatMap { $0.keys })
        let exact = rest.subtracting(wrong.keys).subtracting(idle)
        let part2 = nameWords.map { !$0.isEmpty && $0.isSubset(of: allowed) }
        for i in best.indices {
            let l = left[i]
            let r = right[i]
            if !part2[l] || !part2[r] || mixed && l == r { continue }
            let both = nameWords[l].union(nameWords[r])
            if !exact.isSubset(of: both) { continue }
            var off = 0
            for meant in wrong.values where off >= 0 { // each misspelt word as the likeliest word of the two names
                var q = 0
                for (v, sure) in meant where sure > q && both.contains(v) { q = sure }
                off = q == 0 ? -1 : off + (100 - q) / 10
            }
            if off >= 0 { best[i] = max(best[i], K.wholePair - off) }
        }
        return catAlone
    }

    /// The words of `useful` that are no words, or one of several: where each stands, with the
    /// words of the index it may have been and how sure each is ("eyws" may be "eyes"). Empty
    /// if there is none, or the last is how a word of the index begins.
    private func mended(_ useful: [String]) -> [Int: [String: Int]] {
        var out: [Int: [String: Int]] = [:]
        for n in useful.indices {
            let w = useful[n]
            let last = n == useful.count - 1
            var meant: [String: Int] = [:]
            if w.contains(K.either) {
                // One of several words ("ba g" is "bag" or "bang"): each as if it had been typed.
                for v in w.components(separatedBy: K.either) where lexiconSet.contains(v) { meant[v] = 100 }
                out[n] = meant
                continue
            }
            let found = alternatives(w, last: last)
            if found.known { continue }
            if last && starts(w) { return [:] } // it may still be being typed: "smil"
            for (id, q) in found.alts where q >= K.mended {
                let v = String(decoding: vocab[id], as: UTF8.self)
                if lexiconSet.contains(v) { meant[v] = q }
            }
            out[n] = meant
        }
        return out
    }

    /// A little word misspelt is the little word: "cat wiht a hat" is "cat with a hat", and
    /// "wiht" is not a white cat or one that waits. Not the last word, which may still be being
    /// typed and which no little word is; not a word that some list has; and where the slip is
    /// one that many words are away from each other, not a word that may as well be one of
    /// the index ("wih" may be "win").
    private func little(_ ws: [String]) -> [String] {
        var out = ws
        for (n, w) in ws.enumerated() where n < ws.count - 1 {
            let bytes = Array(w.utf8)
            if bytes.count < 3 || EmojiIndex.filler.contains(w) || !bytes.allSatisfy({ $0 >= 97 && $0 <= 122 }) {
                continue
            }
            if w == "wth" && n > 0 {
                out[n] = "with" // between other words: "with" with a letter left out, before it is "what the hell"
                continue
            }
            guard let slip = EmojiIndex.littleSlip(bytes) else { continue }
            let found = alternatives(w, last: false)
            if !found.known && (slip.sure || (found.alts.values.max() ?? 0) < K.littleUnless) { out[n] = slip.word }
        }
        return out
    }

    /// The word most searches have, with a slip of the finger in it: "cst sad", "cta with a
    /// hat". Not when the search says cat as it is; not a word some image has ("car", "fat"),
    /// but for "ca", which is how "cat" begins; another real word only where "cat" mostly is,
    /// first ("act", "vat"), and not in a saying ("act up"); and not a last word that may be
    /// the start of one ("caf").
    private func catMeant(_ ws: [String], said: [String]) -> [String] {
        if said.contains(where: { EmojiIndex.cats.contains($0) }) { return ws }
        for (n, w) in ws.enumerated() {
            if !EmojiIndex.catSlips.contains(w) || EmojiIndex.filler.contains(w) { continue }
            let real = standing(w, piece: false)
            if (real == 2 && w != "ca") || (real > 0 && n > 0) || (n == ws.count - 1 && starts(w)) { continue }
            var saying = false
            for i in max(n - 2, 0)...n {
                let from = max(i + 2, n + 1), to = min(i + 3, ws.count)
                if from > to { continue }
                for j in from...to where knownPhrase(Array(ws[i..<j]), typing: j == ws.count) != nil {
                    saying = true
                }
            }
            if !saying { return Array(ws[..<n]) + ["cat"] + Array(ws[(n + 1)...]) }
        }
        return ws
    }

    // MARK: - Words

    /// How letters are said. Each "a>b" is applied in turn to "^word$"; what is left is read a
    /// letter at a time by `sound`. X is "sh" or "ch", 0 is "th".
    private static let said: [(String, String)] = (
        "^kn>^n ^wr>^r ^ps>^s ^pn>^n ^pt>^t ^x>^s ^gh>^g "
            + "mb$>m$ mn$>m$ gn>n stle>sl stling>sling sten$>sn$ bt>t pb>b alk>ak alm>am ocean>oXan soccer>soker "
            + "laugh>laf through>0ru thorough>0ro rough>ruf tough>tuf enough>enuf cough>cof ght>t gh> "
            + "tch>X sch>sk ch>X sh>X ph>f th>0 dg>g ck>k x>ks "
            + "cia>Xa cio>Xo tio>Xo tia>Xa sio>Xo sX>X ce>se ci>si cy>sy"
    ).split(separator: " ").map { rule -> (String, String) in
        let parts = rule.split(separator: ">", maxSplits: 1, omittingEmptySubsequences: false)
        return (String(parts[0]), String(parts[1]))
    }
    private static let saidAs: [UInt8: UInt8] = Dictionary(
        uniqueKeysWithValues: zip(Array("bpfvckqgjszdtlmnrX0".utf8), Array("bpffkkkjjssttlmnrX0".utf8))
    )

    /// Roughly how a word is said, so that "sercus" and "circus" come out the same: letters that
    /// sound alike become one, and vowels and silent letters are left out.
    static func sound(_ w: String) -> String {
        var s = "^" + w + "$"
        for (a, b) in said where s.contains(a) { s = s.replacingOccurrences(of: a, with: b) }
        let letters = Array(s.utf8)
        var out: [UInt8] = []
        var before: UInt8 = 0
        for n in 1..<(letters.count - 1) {
            let ch = letters[n]
            var c = saidAs[ch] ?? 0
            if n == 1 && c == 0 { c = ch == 104 || ch == 119 || ch == 121 ? ch : 97 } // h, w and y stay
            if c != before && c != 0 { out.append(c) } // a doubled letter is said once
            before = c
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static let filler = Set((
        "a an the with and of in on is that its very wearing holding has having made looks "
            + "looking like emoji at to for it his her their this some something thing kind sort "
            + "you your my me i are was be as or by from but so when while who which these those "
            + "there here just really also too than then them they he she we us am do does did "
            + "can could would should will get gets got going being been were have had about im "
            // said while describing, and about no image: "kinda looked like", "it wore"
            + "kinda sorta quite basically literally actually probably looked seems seemed wore "
            + "sticker where "
            // what the cat has, said as what it shows: "cat showing its teeth", "cat sporting a hat"
            + "showing sporting featuring displaying"
    ).split(separator: " ").map(String.init))

    /// Words that begin what the image is not: "hat not cowboy", "smiling without teeth".
    private static let nots: Set<String> = [
        "not", "without", "except", "minus", "isnt", "arent", "wasnt", "werent", "aint", "doesnt", "didnt",
        "excluding",
    ]

    /// ... and pairs of words that do: "other than", "apart from". Not "instead of" or "rather
    /// than": "a zipper instead of a mouth" says what the picture looks like.
    private static let notPairs = ["other": "than", "apart": "from", "aside": "from"]

    /// Another way of beginning a saying: "isnt happy" is "not happy", "couldnt wait" is "cant wait".
    private static let begunAs: [String: [String]] = [
        "isnt": ["not"], "arent": ["not"], "wasnt": ["not"], "werent": ["not"], "aint": ["not"], "never": ["not"],
        "dont": ["doesnt", "didnt", "not"], "doesnt": ["dont", "didnt", "not"], "didnt": ["dont", "doesnt", "not"],
        "cant": ["cannot", "couldnt"], "cannot": ["cant", "couldnt"], "couldnt": ["cant", "cannot"],
        "wont": ["wouldnt"], "wouldnt": ["wont"],
    ]

    /// ... and in two words: "does not care" is "doesnt care".
    private static let spelt = [
        "do": "dont", "does": "doesnt", "did": "didnt", "can": "cant", "could": "couldnt",
        "will": "wont", "would": "wouldnt",
    ]

    /// "not cowboy or party": two things it is not.
    private static let notBreaks: Set<String> = ["or", "nor", "and"]

    /// What says a thing is missing, before the thing: "no hope", "without hope".
    private static let lessAfter: Set<String> = ["no", "without", "zero", "lacking"]
    private static let lessSkip: Set<String> = ["a", "an", "any", "the"]

    /// "-less" words that do not mean being without the thing: "no time" is not "timeless".
    private static let lessNot: Set<String> = [
        "time", "price", "count", "number", "tire", "match", "list", "shift", "fruit", "boot", "thank", "doubt",
        "regard", "peer", "art", "care", "self", "pay", "loss", "date", "contact", "nerve", "shit", "thought",
    ]

    /// The parts of a dictionary line that say what a word means: the same or nearly, the word
    /// vectors, images.
    private static let lessTiers = [0, 1, 4, K.images]
    private static let marks: Set<String> = ["*", "+", "-", "!"]

    /// Words for how much of a thing there is, or for a measure of it, with the little word
    /// that follows them.
    private static let much: [String: Set<String>] = [
        "full": ["of"], "filled": ["with"], "covered": ["in", "with", "by"], "surrounded": ["by"],
        "bursting": ["with"], "overflowing": ["with"], "brimming": ["with"],
        "pair": ["of"], "type": ["of"], "pile": ["of"], "row": ["of"], "number": ["of"], "stack": ["of"],
    ]

    /// "trying not to laugh", "not only smiling": nothing is ruled out.
    private static let notApart: Set<String> = ["to", "only", "just"]

    /// Words that point at an image: "the one with a hat".
    private static let pointing: Set<String> = ["the", "that", "this", "which"]

    /// Words for how many there are of something, and the words for a cat.
    private static let amount = Set("lots lot many several multiple loads tons plenty numerous countless".split(separator: " ").map(String.init))
    private static let cats: Set<String> = ["cat", "cats", "kitten", "kittens", "kitty", "kitties"]

    /// Position words: they count a little, and an image is not marked down for lacking them.
    /// Colours: they count in full, but an image is not marked down for lacking them.
    private static let hues = Set("red orange yellow green blue purple pink brown black white grey gray".split(separator: " ").map(String.init))

    /// Words of size and number, of a look that many things have, and of how a thing struck
    /// someone. They are as easily misremembered as a colour, and a description may well not
    /// have them: "cat with a big trophy" is the cat with the trophy. They count in full, but
    /// an image is not marked down for lacking them.
    private static let vague = Set((
        "big large huge giant gigantic enormous massive humongous colossal oversized small little tiny mini lil teeny itty "
            + "whole real single dark round long shiny bright fat strange odd weird funny crazy cool pretty scary good great nice cute "
            + "lovely adorable fancy silly special new old toy two three four five six couple half "
            // how the thing is there: "hearts floating around", "tongue sticking out"
            + "floating flying hanging sticking"
    ).split(separator: " ").map(String.init))

    /// Words that may sit between the names of two emojis.
    private static let glue: Set<String> = ["a", "an", "the", "with", "and"]

    // Words for the mixing itself: "cat plus dog", "half cat half dog", "cat frog hybrid".
    private static let mixing = Set((
        "plus x mixed mix mixing combined combo combination merged fused fusion blended blend "
            + "mashup mashed crossover hybrid meets half part together edition turned turning turns "
            + "into became becomes times collab remix crossed"
    ).split(separator: " ").map(String.init))

    // Words that say the two are one thing: "cat that looks like a rock", "pizza shaped cat",
    // "cat made of cheese", "frog but its a cat".
    private static let same = Set((
        "as like looks looking is its that thing kind sort emoji sticker being version shaped "
            + "shape themed theme style styled but made of"
    ).split(separator: " ").map(String.init))

    // ... and for the cat made to be the other thing: "cat dressed as a ghost", "cat in a frog
    // costume", "cat pretending to be a dog". They say little beside the thing itself.
    private static let asIfAs: Set<String> = ["dressed", "disguised"] // with "as" or "like" after
    private static let asIfAlone: Set<String> = ["pretending", "acting", "cosplaying", "cosplay", "imitating"]
    private static let asIfKind: Set<String> = ["costume", "costumed", "outfit", "suit", "onesie"] // after the thing
    private static let asIfGlue: Set<String> = ["as", "like", "to", "be", "in", "wearing"]

    // ... but not after a word that only describes the costume: "cute costume", "new outfit".
    private static let describing = Set((
        "new cool free nice cute funny scary spooky fancy silly pretty little big tiny small old "
            + "good bad great best weird ugly adorable lovely fun warm cosy cozy matching same full whole "
            + "round square long plain soft furry fluffy fuzzy shiny sparkly puffy padded hooded feathered "
            + "striped spotted colourful colorful bright dark light"
    ).split(separator: " ").map(String.init))

    /// The words of a search that say the cat is made to be the thing named beside them.
    private static func asIf(_ words: [String]) -> Set<String> {
        var out: Set<String> = []
        for (n, w) in words.enumerated() {
            let up = n + 1 < words.count && words[n + 1] == "up"
            if asIfAs.contains(w) {
                let k = up ? n + 2 : n + 1
                if words.count > k + 1 && (words[k] == "as" || words[k] == "like") {
                    out.insert(w)
                    if up { out.insert("up") }
                }
            } else if asIfKind.contains(w) {
                if n == 0 { continue }
                let b = words[n - 1]
                if !filler.contains(b) && !cats.contains(b) && !hues.contains(b) && !weak.contains(b)
                    && !describing.contains(b) {
                    out.insert(w)
                }
            } else if asIfAlone.contains(w) && !up { // "acting up" is something else
                out.insert(w)
            }
        }
        return out
    }

    /// Position words, and words that say little by themselves ("shaped like a loaf",
    /// "saying thank you", "taking a photo"): they count a little, and an image is not
    /// marked down for lacking them.
    private static let weak = Set((
        "inside into onto under underneath over above behind around beside next near front "
            + "top through out off across along among between below beneath within toward towards "
            + "upon against beyond shaped shape themed theme style styled version "
            + "saying says said taking doing getting feeling feels making seeing coming "
            // where on the image, or how much of it: "hearts all over", "a star in the corner"
            + "everywhere background middle corner side sides bottom left right centre center "
            + "all both close far away"
    ).split(separator: " ").map(String.init))

    private static let vowels = Set("aeiou".utf8)
    private static let noDoubling = Set("wxy".utf8)
    private static let takesEs = Set("sxzo".utf8)

    /// Runs of a-z and 0-9, by code point as the Kotlin does: a letter with an accent typed
    /// after it is still that letter.
    private static func words(_ s: String) -> [String] {
        var out: [String] = []
        var word = ""
        for u in s.lowercased().unicodeScalars {
            if u == "'" || u == "\u{2019}" { continue }
            if (u >= "a" && u <= "z") || (u >= "0" && u <= "9") {
                word.unicodeScalars.append(u)
            } else if !word.isEmpty {
                out.append(word)
                word = ""
            }
        }
        if !word.isEmpty { out.append(word) }
        return out
    }

    private static func unique(_ words: [String]) -> [String] {
        var seen = Set<String>()
        return words.filter { seen.insert($0).inserted }
    }

    /// The keys next to each key.
    private static let beside: [Character: String] = [
        "q": "wa", "w": "qeas", "e": "wrsd", "r": "etdf", "t": "ryfg", "y": "tugh", "u": "yihj",
        "i": "uojk", "o": "ipkl", "p": "ol", "a": "qwsz", "s": "awedxz", "d": "serfcx", "f": "drtgvc",
        "g": "ftyhbv", "h": "gyujnb", "j": "huikmn", "k": "jiolm", "l": "kop", "z": "asx", "x": "zsdc",
        "c": "xdfv", "v": "cfgb", "b": "vghn", "n": "bhjm", "m": "njk",
    ]

    /// Letters that sound the same at the start of a word.
    private static let sounds: [Character: String] = ["k": "c", "c": "ks", "s": "cz", "z": "s", "j": "g", "g": "j"]

    /// True if `b` is `a` with one letter typed on the key beside the right one.
    private static func oneKeyOff(_ a: String, _ b: String) -> Bool {
        let (x, y) = (Array(a), Array(b))
        if x.count != y.count { return false }
        let off = x.indices.filter { x[$0] != y[$0] }
        return off.count == 1 && beside[x[off[0]], default: ""].contains(y[off[0]])
    }

    /// A word without its vowels, but for the first letter: "heart" is "hrt".
    private static func bare(_ w: [UInt8]) -> [UInt8] {
        let vowels: Set<UInt8> = [97, 101, 105, 111, 117]
        return Array(w.prefix(1)) + w.dropFirst().filter { !vowels.contains($0) }
    }

    /// What a little word is typed as on the way ("wi", "wit" for "with"; "holdi" for "holding"),
    /// where the image descriptions have a little word beginning so more often than all their
    /// other words together, and at least five words beginning so at all. Not what is a word of
    /// some image as it stands: "nothing to wear" is about clothes.
    private static let beginsLittle = Set(
        "hol holdi holdin lik loo looki lookin th wea weari wearin wi wit".split(separator: " ").map(String.init))

    /// "cat" with one slip of the finger: the key beside the right one, two letters the wrong
    /// way round, a letter left out or twice, or the key beside one typed along with it.
    private static let catSlips = Set((
        "ca ct act caf cag car cay cqt cst cta cwt czt dat fat vat xat caat caft cagt caqt cart cast catf "
            + "catg catr catt caty cawt cayt cazt ccat cdat cfat cqat csat cvat cwat cxat czat dcat fcat vcat xcat"
    ).split(separator: " ").map(String.init))

    /// The little words that are left out of a search: a misspelt one is one still.
    private static let littleWords: [String] = filler.filter { $0.utf8.count >= 4 }.sorted() + ["the", "and", "you", "its"]

    /// The little word that `w` is with one slip of the finger, and whether the slip is one that
    /// says so by itself: two letters the wrong way round ("wiht") or a letter twice ("witth").
    /// Else a letter left out ("wih") or the key beside the right one ("wuth"), in a word of
    /// four letters or more. Nil if it is none.
    private static func littleSlip(_ w: [UInt8]) -> (word: String, sure: Bool)? {
        func without(_ a: [UInt8], _ k: Int) -> [UInt8] {
            var b = a
            b.remove(at: k)
            return b
        }
        var other: String?
        for word in littleWords {
            let f = Array(word.utf8)
            if w.count == f.count {
                let off = w.indices.filter { w[$0] != f[$0] }
                if off.count == 2 && off[1] == off[0] + 1 && w[off[0]] == f[off[1]] && w[off[1]] == f[off[0]] {
                    return (word, true)
                }
                if off.count == 1 && f.count >= 4 && other == nil {
                    let keys = beside[Character(UnicodeScalar(f[off[0]])), default: ""]
                    if keys.utf8.contains(w[off[0]]) { other = word }
                }
            } else if w.count == f.count + 1 {
                if f.indices.contains(where: { w[$0] == w[$0 + 1] && without(w, $0) == f }) { return (word, true) }
            } else if w.count == f.count - 1 && f.count >= 4 && other == nil {
                if (1..<f.count).contains(where: { without(f, $0) == w }) { other = word }
            }
        }
        if let other = other { return (other, false) }
        return nil
    }

    /// The words `w` would be if only its start went wrong: a key beside the right one, a letter
    /// that sounds the same, the first letter missed or doubled, the first two swapped.
    private static func firstSlips(_ w: String) -> [String] {
        guard let first = w.first, w.count > 1 else { return [] }
        let rest = String(w.dropFirst())
        var out = (beside[first, default: ""] + sounds[first, default: ""]).map { String($0) + rest }
        out += "abcdefghijklmnopqrstuvwxyz".map { String($0) + w }
        out.append(rest)
        out.append(String(rest.first!) + String(first) + String(rest.dropFirst()))
        if first == "f" { out.append("ph" + rest) }
        return out
    }

    /// The words that carry meaning, or all of them if none do.
    private static func useful(_ words: [String]) -> [String] {
        let kept = unique(words.indices
            .filter { !filler.contains(words[$0]) && !standsIn(words, $0) && !ofOthers(words, $0) }
            .map { words[$0] })
        return kept.isEmpty ? unique(words) : kept
    }

    /// "the one with a hat", "the angry one": "one" stands for the image, it is not a number.
    private static func standsIn(_ words: [String], _ n: Int) -> Bool {
        if words[n] != "one" || n == 0 { return false }
        if pointing.contains(words[n - 1]) && (n == words.count - 1 || filler.contains(words[n + 1])) { return true }
        return n == words.count - 1 && n >= 2 && !filler.contains(words[n - 1]) // at the end, after what it is like
    }

    /// "lots of tears": how many there are of something else says nothing of how many cats.
    private static func ofOthers(_ words: [String], _ n: Int) -> Bool {
        guard amount.contains(words[n]) else { return false }
        for w in words[(n + 1)...] where !filler.contains(w) && !amount.contains(w) {
            return !cats.contains(w)
        }
        return false
    }

    private static func undouble(_ s: [UInt8]) -> [UInt8] {
        s.count > 2 && s[s.count - 1] == s[s.count - 2] ? Array(s.dropLast()) : s
    }

    /// True for a stem like "star" or "hop", whose -ing and -ed forms double the last letter.
    private static func doubles(_ s: [UInt8]) -> Bool {
        let n = s.count
        if n < 3 || vowels.contains(s[n - 1]) || noDoubling.contains(s[n - 1])
            || !vowels.contains(s[n - 2]) || vowels.contains(s[n - 3]) {
            return false
        }
        return !s.dropLast(2).contains(where: { vowels.contains($0) })
    }

    /// Forms a word may share with its relatives, each with how sure the link is:
    /// "smiling" gives smiling and smile, and "smiles" gives smiles and smile, so the two
    /// match. Unlike cutting every word down to a stem, "staring" never becomes "star".
    static func keys(_ word: String) -> [String: Int] {
        let w = Array(word.utf8)
        let n = w.count
        var out: [String: Int] = [word: 100]
        func add(_ k: [UInt8], _ q: Int) {
            if k.count < 2 { return }
            let key = String(decoding: k, as: UTF8.self)
            if q > out[key, default: 0] { out[key] = q }
        }
        func cut(_ count: Int) -> [UInt8] { Array(w.dropLast(count)) }
        let e = Array("e".utf8)
        let y = Array("y".utf8)
        if n > 4 && (word.hasSuffix("ies") || word.hasSuffix("ied")) { add(cut(3) + y, K.stem) }
        if n > 5 && word.hasSuffix("ing") {
            let base = cut(3)
            if !doubles(base) { // "staring" is not "star" + ing, which is "starring"
                add(base, K.stem)
                add(undouble(base), K.stem)
            }
            add(base + e, K.stem)
        }
        if n > 4 && word.hasSuffix("ed") {
            let base = cut(2)
            if !doubles(base) {
                add(base, K.stem)
                add(undouble(base), K.stem)
            }
            add(cut(1), K.stem)
        }
        if n > 4 && word.hasSuffix("es") {
            let before = String(decoding: w[(n - 4)..<(n - 2)], as: UTF8.self)
            if takesEs.contains(w[n - 3]) || before == "ch" || before == "sh" { add(cut(2), K.stem) }
        }
        if n > 3 && word.hasSuffix("s") && !word.hasSuffix("ss") { add(cut(1), K.stem) }
        if n > 5 && word.hasSuffix("ily") {
            add(cut(3) + y, K.loose)
        } else if n > 5 && word.hasSuffix("ly") {
            add(cut(2), K.loose)
        }
        if n > 4 && word.hasSuffix("y") && !vowels.contains(w[n - 2]) {
            add(cut(1), K.loose)
            add(undouble(cut(1)), K.loose)
            add(cut(1) + e, K.loose)
        }
        for (k, q) in out {
            let other = american(k)
            if other.utf8.count > 1 && q > out[other, default: 0] { out[other] = q }
        }
        return out
    }

    /// `keys`, and the words that `w` is a form of in a way no ending gives away: "ate" is
    /// "eat" as surely as "eats" is, and "mice" are "mouse". A word made from another
    /// ("judgment" from "judge", "pride" and "proud") is a looser form of it, as "sleepy" is
    /// of "sleep", and so are its own forms: "judgments".
    private static func keys(
        _ w: String, _ formOf: [String: [String]], _ madeFrom: [String: [String]]
    ) -> [String: Int] {
        var out = keys(w)
        for v in formOf[w] ?? [] {
            for k in [v, american(v)] where out[k, default: 0] < K.stem { out[k] = K.stem }
        }
        for (k, q) in Array(out) where q >= K.stem {
            for v in madeFrom[k] ?? [] {
                for k2 in [v, american(v)] where out[k2, default: 0] < K.loose * q / 100 {
                    out[k2] = K.loose * q / 100
                }
            }
        }
        return out
    }

    private func keysOf(_ w: String) -> [String: Int] { EmojiIndex.keys(w, formOf, madeFrom) }

    private static let ourEndings: Set<String> = ["", "s", "ed", "ing", "ful", "ite", "ites", "y", "less"]
    private static let iseEndings: Set<String> = ["e", "ed", "es", "ing", "er", "ers", "ation", "ations"]

    /// The other spelling of a word that has two: "colour" as "color", "realise" as "realize".
    static func american(_ word: String) -> String {
        let w = Array(word.utf8)
        func last(_ part: String) -> Int? {
            let p = Array(part.utf8)
            if w.count < p.count { return nil }
            return (0...(w.count - p.count)).last { at in w[at..<(at + p.count)].elementsEqual(p) }
        }
        func text(_ bytes: ArraySlice<UInt8>) -> String { String(decoding: bytes, as: UTF8.self) }
        if let at = last("our"), at >= 2, ourEndings.contains(text(w[(at + 3)...])) {
            return text(w[..<at]) + "or" + text(w[(at + 3)...])
        }
        for (s, z) in [("is", "iz"), ("ys", "yz")] {
            if let at = last(s), at >= 3, iseEndings.contains(text(w[(at + 2)...])) {
                return text(w[..<at]) + z + text(w[(at + 2)...])
            }
        }
        return word
    }

    /// Edits to turn `a` into `b`, counting a swap of neighbours as one; `limit` + 1 if more.
    static func distance(_ a: [UInt8], _ b: [UInt8], _ limit: Int) -> Int {
        if abs(a.count - b.count) > limit { return limit + 1 }
        if a.isEmpty || b.isEmpty { return min(max(a.count, b.count), limit + 1) }
        var before = [Int](repeating: 0, count: b.count + 1)
        var prev = Array(0...b.count)
        var cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            var low = i
            for j in 1...b.count {
                var v = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] {
                    v = min(v, before[j - 2] + 1)
                }
                cur[j] = v
                low = min(low, v)
            }
            if low > limit { return limit + 1 }
            let spare = before
            before = prev
            prev = cur
            cur = spare
        }
        return min(prev[b.count], limit + 1)
    }

    static func distance(_ a: String, _ b: String, _ limit: Int) -> Int {
        distance(Array(a.utf8), Array(b.utf8), limit)
    }

    private static func commonPrefix(_ a: [UInt8], _ b: [UInt8]) -> Int {
        var n = 0
        while n < a.count && n < b.count && a[n] == b[n] { n += 1 }
        return n
    }
}

/// Reads the big-endian values that Java's DataOutputStream layout uses.
private struct Reader {
    let bytes: [UInt8]
    var at = 0
    var short = false // something was asked for past the end of the file

    mutating func u8() -> Int {
        guard at < bytes.count else {
            short = true
            return 0
        }
        at += 1
        return Int(bytes[at - 1])
    }

    mutating func u16() -> Int {
        let high = u8()
        return high << 8 | u8()
    }

    mutating func u32() -> Int {
        let high = u16()
        return high << 16 | u16()
    }

    mutating func string() -> String {
        let n = u16()
        return String(decoding: take(n), as: UTF8.self)
    }

    mutating func take(_ n: Int) -> [UInt8] {
        guard n <= bytes.count - at else {
            short = true
            at = bytes.count
            return []
        }
        at += n
        return Array(bytes[(at - n)..<at])
    }
}
