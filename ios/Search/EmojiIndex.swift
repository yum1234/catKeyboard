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
final class EmojiIndex {
    struct BadIndex: Error {}

    private struct Emoji {
        let code: String
        let name: String
        let nameWords: [String]
        let nameKey: [String]
        let nameStems: Set<String>
        let keywordWords: Set<String>
        let keywordStems: Set<String>
        let phrases: Set<String>

        init(code: String, name: String, keywords: [String]) {
            self.code = code
            self.name = name
            nameWords = EmojiIndex.words(name)
            nameKey = nameWords.filter { !EmojiIndex.filler.contains($0) }
            nameStems = Set(nameWords.map(EmojiIndex.stem))
            keywordWords = Set(keywords.flatMap(EmojiIndex.words))
            keywordStems = Set(keywordWords.map(EmojiIndex.stem))
            phrases = Set(keywords.map { EmojiIndex.words($0).joined(separator: " ") })
        }

        /// How well one word describes this emoji, 0 to 80.
        func score(_ w: String, _ stem: String) -> Int {
            if nameWords.contains(w) { return 80 }
            if nameStems.contains(stem) { return 70 }
            if keywordWords.contains(w) { return 60 }
            if keywordStems.contains(stem) { return 50 }
            if nameWords.contains(where: { $0.hasPrefix(w) }) { return 30 }
            if keywordWords.contains(where: { $0.hasPrefix(w) }) { return 20 }
            return 0
        }
    }

    /// A hand-written line from tools/captions.txt: "what you see; extra search words".
    private struct Caption {
        let seen: Set<String>
        let seenStems: Set<String>
        let extra: Set<String>
        let extraStems: Set<String>

        init(_ text: String) {
            let parts = text.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
            seen = Set(EmojiIndex.words(String(parts[0])))
            seenStems = Set(seen.map(EmojiIndex.stem))
            extra = parts.count > 1 ? Set(EmojiIndex.words(String(parts[1]))) : []
            extraStems = Set(extra.map(EmojiIndex.stem))
        }

        /// How well one word describes this image, 0 to 100.
        func score(_ w: String, _ stem: String) -> Int {
            if seen.contains(w) { return 100 }
            if seenStems.contains(stem) { return 90 }
            if extra.contains(w) { return 70 }
            if extraStems.contains(stem) { return 60 }
            if w.count > 2, seen.contains(where: { $0.hasPrefix(w) })
                || extra.contains(where: { $0.hasPrefix(w) }) { return 25 }
            return 0
        }
    }

    private let dates: [String]
    private let emojis: [Emoji] // in Gboard's own order, so index doubles as rank
    private let left: [Int]
    private let right: [Int]
    private let date: [Int]
    private let captions: [(position: Int, caption: Caption)] // descriptions of exact images

    var size: Int { left.count }

    init(data: Data) throws {
        var r = Reader(bytes: [UInt8](data))
        guard r.u32() == 0x434B_4233 else { throw BadIndex() } // "CKB3"
        let dateCount = r.u16()
        dates = (0..<dateCount).map { _ in r.string() }
        let emojiCount = r.u16()
        emojis = (0..<emojiCount).map { _ in
            let code = r.string()
            let name = r.string()
            let keywords = r.string().split(separator: "|").map(String.init)
            return Emoji(code: code, name: name, keywords: keywords)
        }
        let n = r.u32()
        left = (0..<n).map { _ in r.u16() }
        right = (0..<n).map { _ in r.u16() }
        date = (0..<n).map { _ in r.u8() }
        let captionCount = r.u32()
        captions = (0..<captionCount).map { _ in
            let position = r.u32()
            return (position, Caption(r.string()))
        }
    }

    private func combo(_ i: Int) -> Combo {
        let l = emojis[left[i]]
        let r = emojis[right[i]]
        return Combo(left: l.code, right: r.code, date: dates[date[i]], label: "\(l.name) + \(r.name)")
    }

    func find(_ ids: [String]) -> [Combo] {
        if ids.isEmpty { return [] }
        let wanted = Set(ids)
        var found: [String: Combo] = [:]
        for i in left.indices {
            let id = "\(emojis[left[i]].code)_\(emojis[right[i]].code)"
            if wanted.contains(id) { found[id] = combo(i) }
        }
        return ids.compactMap { found[$0] }
    }

    /// "cat + fire" needs one emoji matching each side. Anything else is read as a description
    /// of the picture ("cat with a smile"): images that fit every word come first, closest fit
    /// first, followed by images that fit only some of the words.
    func search(_ query: String, limit: Int = 400) -> [Combo] {
        let sides = query.split(separator: "+").map { EmojiIndex.words(String($0)) }.filter { !$0.isEmpty }
        if sides.isEmpty { return [] }
        var best = [Int](repeating: 0, count: left.count)
        if sides.count > 1 {
            scorePair(sides[0], sides[1], &best)
        } else {
            scoreDescription(sides[0], &best)
        }

        // Pack (score desc, Gboard rank asc, position) into one number to sort on.
        var keys: [Int64] = []
        for i in best.indices where best[i] != 0 {
            let rank = Int64(left[i] + right[i])
            keys.append(((100_000 - Int64(best[i])) << 40) | (rank << 20) | Int64(i))
        }
        keys.sort()
        return keys.prefix(limit).map { combo(Int($0 & 0xFFFFF)) }
    }

    private func scorePair(_ a: [String], _ b: [String], _ best: inout [Int]) {
        let sa = phraseScores(a)
        let sb = phraseScores(b)
        for i in best.indices {
            let l = left[i]
            let r = right[i]
            if sa[l] > 0 && sb[r] > 0 { best[i] = max(best[i], sa[l] + sb[r]) }
            if sa[r] > 0 && sb[l] > 0 { best[i] = max(best[i], sa[r] + sb[l]) }
        }
    }

    /// How well each emoji, on its own, matches a whole phrase; 0 means it doesn't.
    private func phraseScores(_ words: [String]) -> [Int] {
        let phrase = words.joined(separator: " ")
        let useful = EmojiIndex.useful(words)
        let stems = useful.map(EmojiIndex.stem)
        return emojis.map { e in
            if e.nameKey == useful { return 200 }
            if e.phrases.contains(phrase) { return 120 }
            var total = 0
            for n in useful.indices {
                let s = e.score(useful[n], stems[n])
                if s == 0 { return 0 }
                total += s
            }
            return total / useful.count
        }
    }

    /// Scores: under 100 when only some words fit, 100 to 200 when every word fits one of the
    /// two emojis, up to 250 when the image's own description has every word.
    private func scoreDescription(_ words: [String], _ best: inout [Int]) {
        let useful = EmojiIndex.useful(words)
        let stems = useful.map(EmojiIndex.stem)
        let perWord: [[Int]] = useful.indices.map { n in
            emojis.map { $0.score(useful[n], stems[n]) }
        }
        // The whole query names one emoji, e.g. "four leaf clover".
        let phrase = words.joined(separator: " ")
        let whole: [Int] = emojis.map { e in
            if e.nameKey == useful { return 230 }
            if useful.count > 1 && e.phrases.contains(phrase) { return 210 }
            return 0
        }

        for i in best.indices {
            let l = left[i]
            let r = right[i]
            var total = 0
            var matched = 0
            var usesLeft = false
            var usesRight = false
            for s in perWord {
                let a = s[l]
                let b = s[r]
                if a == 0 && b == 0 { continue }
                total += max(a, b)
                matched += 1
                if a >= b { usesLeft = true }
                if b >= a { usesRight = true }
            }
            var score = total / useful.count
            if matched == useful.count {
                // Prefer pictures where both halves are part of the description.
                score += 100 + (usesLeft && usesRight && l != r ? 20 : 0)
            }
            best[i] = max(score, whole[l], whole[r])
        }

        for (i, caption) in captions {
            var total = 0
            var matched = 0
            var inCaption = 0
            for n in useful.indices {
                let c = caption.score(useful[n], stems[n])
                let s = max(c, perWord[n][left[i]], perWord[n][right[i]])
                if s == 0 { continue }
                total += s
                matched += 1
                if c > 0 { inCaption += 1 }
            }
            var score = total / useful.count
            if matched == useful.count { score += 100 + (inCaption == useful.count ? 50 : 0) }
            best[i] = max(best[i], score)
        }
    }

    private static let filler: Set<String> = [
        "a", "an", "the", "with", "and", "of", "in", "on", "is", "that", "its", "very",
        "wearing", "holding", "has", "having", "made", "looks", "looking", "like", "emoji",
    ]

    private static func words(_ s: String) -> [String] {
        s.lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.map(String.init)
    }

    private static func unique(_ words: [String]) -> [String] {
        var seen = Set<String>()
        return words.filter { seen.insert($0).inserted }
    }

    /// The words that carry meaning, or all of them if none do.
    private static func useful(_ words: [String]) -> [String] {
        let kept = unique(words.filter { !filler.contains($0) })
        return kept.isEmpty ? unique(words) : kept
    }

    /// Just enough to match "cries"/"crying"/"cry" and "smiles"/"smiling"/"smile".
    static func stem(_ w: String) -> String {
        var s = w
        if w.count > 4 && (w.hasSuffix("ies") || w.hasSuffix("ied")) {
            s = String(w.dropLast(3)) + "y"
        } else if w.count > 5 && w.hasSuffix("ing") {
            s = String(w.dropLast(3))
        } else if w.count > 4 && (w.hasSuffix("ed") || w.hasSuffix("es")) {
            s = String(w.dropLast(2))
        } else if w.count > 3 && w.hasSuffix("s") && !w.hasSuffix("ss") {
            s = String(w.dropLast(1))
            if s.hasSuffix("e") { s.removeLast() }
        } else if w.count > 2 && w.hasSuffix("e") {
            s = String(w.dropLast(1))
        }
        // "hugging" -> "hugg" -> "hug", and "kiss" -> "kis" so it still equals "kissing".
        let end = Array(s.suffix(2))
        if s.count > 2 && end[0] == end[1] { s.removeLast() }
        return s
    }
}

/// Reads the big-endian values that Java's DataOutputStream layout uses.
private struct Reader {
    let bytes: [UInt8]
    var at = 0

    mutating func u8() -> Int {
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
        at += n
        return String(decoding: bytes[(at - n)..<at], as: UTF8.self)
    }
}
