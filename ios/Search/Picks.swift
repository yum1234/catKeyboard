import Foundation

/// What was typed when an image was chosen, so that the same words bring it back first:
/// however you described an image the last time is how you find it the next time.
/// Kept on the device only. The same code as app/src/main/java/com/catkeyboard/Picks.kt.
struct Picks {
    /// A `guess` was not chosen with these words: they were given up before the image was found.
    private var picks: [(id: String, words: Set<String>, guess: Bool)] = [] // newest first

    init(_ saved: [String] = []) {
        for line in saved {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map { String($0) }
            guard parts.count > 1 else { continue }
            let words = Set(Self.tokens(parts[1]))
            if !parts[0].isEmpty && !words.isEmpty {
                picks.append((parts[0], words, parts.count > 2 && parts[2] == Self.mark))
            }
        }
    }

    /// One line for each pick, newest first, to give back to `init`.
    var lines: [String] {
        picks.map {
            $0.id + "\t" + $0.words.sorted().joined(separator: " ") + ($0.guess ? "\t" + Self.mark : "")
        }
    }

    /// Remembers that the image `id` was chosen after `typed` was searched for.
    mutating func add(_ id: String, typed: String) {
        let words = Set(Self.tokens(typed).filter { !Self.skip.contains($0) })
        if id.isEmpty || words.isEmpty { return }
        // A guess for these words was on the screen: now it is known, right or wrong.
        picks.removeAll { $0.words == words && ($0.guess || $0.id == id) }
        picks.insert((id, words, false), at: 0)
        if picks.count > Self.kept { picks.removeLast(picks.count - Self.kept) }
    }

    /// Remembers that `typed` was searched for and given up, and that the image `id` was then
    /// chosen with other words. It may have been an earlier try at describing the same image,
    /// so the next search with just these words shows the image too: see `guessed`.
    mutating func tried(_ id: String, typed: String) {
        let words = Set(Self.tokens(typed).filter { !Self.skip.contains($0) })
        if id.isEmpty || words.isEmpty { return }
        // Found by them as it is.
        if picks.contains(where: { !$0.guess && $0.id == id && $0.words.isSuperset(of: words) }) { return }
        picks.removeAll { $0.guess && $0.words == words } // one guess for a wording: the latest
        picks.insert((id, words, true), at: 0)
        if picks.count > Self.kept { picks.removeLast(picks.count - Self.kept) }
    }

    /// The images chosen before for a search that had every word of `typed`, newest first.
    /// The last word may still be being typed, so its first letters are enough.
    func first(_ typed: String) -> [String] {
        guard let said = Self.said(typed) else { return [] }
        var out: [String] = []
        for pick in picks where !pick.guess {
            guard said.whole.isSubset(of: pick.words) else { continue }
            if let start = said.start, !pick.words.contains(where: { $0.hasPrefix(start) }) { continue }
            if !out.contains(pick.id) { out.append(pick.id) }
            if out.count == Self.shown { break }
        }
        return out
    }

    /// The images that may be meant by `typed`: chosen with other words after a search with
    /// just these words was given up. Newest first. A guess lasts until an image is chosen
    /// with these words, which makes it a pick like any other or shows it was wrong.
    func guessed(_ typed: String) -> [String] {
        guard let said = Self.said(typed) else { return [] }
        var out: [String] = []
        for pick in picks where pick.guess {
            let rest = pick.words.subtracting(said.whole)
            guard rest.count == pick.words.count - said.whole.count else { continue }
            if let start = said.start {
                guard rest.count == 1, let word = rest.first, word.hasPrefix(start) else { continue }
            } else if !rest.isEmpty {
                continue
            }
            if !out.contains(pick.id) { out.append(pick.id) }
            if out.count == Self.guesses { break }
        }
        return out
    }

    /// The results `found` with the `guessed` images on the first screen: after the first
    /// three, since a guess may be wrong, unless the search shows them there by itself.
    static func withGuesses<T: Equatable>(_ found: [T], _ guessed: [T]) -> [T] {
        let first = Array(found.prefix(Self.screen))
        var add: [T] = []
        for image in guessed where !first.contains(image) && !add.contains(image) { add.append(image) }
        if add.isEmpty { return found }
        let rest = found.filter { !add.contains($0) }
        let at = min(Self.guessAt, rest.count)
        return Array(rest.prefix(at)) + add + Array(rest.dropFirst(at))
    }

    /// The finished words of a search and the beginning of the one still being typed.
    private static func said(_ typed: String) -> (whole: Set<String>, start: String?)? {
        let all = tokens(typed)
        let open = typed.lowercased().unicodeScalars.last.map(isWordLetter) ?? false
        var whole = (open ? Array(all.dropLast()) : all).filter { !skip.contains($0) }
        var begun: String?
        if open, let last = all.last, !skip.contains(last) {
            if last.count >= Self.start {
                begun = last
            } else if whole.isEmpty {
                // Too few letters to go by as the start of a word. After other words it is
                // left out, as a word only just begun; alone it is taken as the whole word: "ok".
                whole = [last]
            }
        }
        if whole.isEmpty && begun == nil { return nil }
        return (Set(whole), begun)
    }

    private static let kept = 300 // picks remembered
    private static let shown = 6 // at most this many go in front of the search's own results
    private static let start = 3 // letters of an unfinished word that are enough to go by
    private static let guesses = 2 // at most this many guesses are shown for a search
    private static let guessAt = 3 // a guess goes after this many of the search's own results
    private static let screen = 10 // images on the first screen
    private static let mark = "?" // the third field of a line that is a guess

    /// Words every search has, which say nothing about which image was meant.
    private static let skip: Set<String> = ["cat", "a", "an", "the", "with", "and"]

    private static func isWordLetter(_ u: Unicode.Scalar) -> Bool {
        (u >= "a" && u <= "z") || (u >= "0" && u <= "9")
    }

    private static func tokens(_ s: String) -> [String] {
        var out: [String] = []
        var word = ""
        for u in s.lowercased().unicodeScalars {
            if u == "'" || u == "\u{2019}" { continue }
            if isWordLetter(u) {
                word.unicodeScalars.append(u)
            } else if !word.isEmpty {
                out.append(word)
                word = ""
            }
        }
        if !word.isEmpty { out.append(word) }
        return out
    }
}

/// The searches of one visit to the keyboard that were looked at and then given up for other
/// words. If the image chosen in the end is one they did not show, they were probably earlier
/// tries at describing it: `Picks.tried` keeps them. The same code as in Picks.kt.
struct Tries {
    private var given: [(typed: String, seen: Set<String>)] = [] // oldest first
    private var text = ""
    private var since = 0 // when the search came to be `text`
    private var shownFor: String?
    private var seen: Set<String> = []

    /// The search box says `now`, typed by hand at the time `at`, in milliseconds.
    mutating func typed(_ now: String, at: Int) {
        let before = text
        let after = now.trimmingCharacters(in: .whitespacesAndNewlines)
        if after == before { return } // a space more or less
        text = after
        // Given up: taken back or replaced, not added to, after it had been there to look at.
        if !before.isEmpty && !after.hasPrefix(before) && at - since >= Self.rest && shownFor == before {
            given.removeAll { $0.typed == before }
            given.append((before, seen))
            if given.count > Self.kept { given.removeFirst() }
        }
        since = at
    }

    /// The search for `typed` is showing the images `ids`, best first.
    mutating func shown(_ typed: String, ids: [String]) {
        shownFor = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        seen = Set(ids.prefix(Self.screen))
    }

    /// The searches given up in this visit whose first screen did not have the image `id`, newest first.
    func before(_ id: String) -> [String] {
        var out: [String] = []
        for one in given.reversed() where !one.seen.contains(id) { out.append(one.typed) }
        return out
    }

    /// A new visit, or an image was chosen: what was given up before is no longer of interest.
    mutating func clear() {
        self = Tries()
    }

    private static let rest = 1000 // milliseconds a search is there before it counts as looked at
    private static let kept = 3 // tries remembered in one visit
    private static let screen = 10 // images on the first screen
}
