import Foundation

/// What was typed when an image was chosen, so that the same words bring it back first:
/// however you described an image the last time is how you find it the next time.
/// Kept on the device only. The same code as app/src/main/java/com/catkeyboard/Picks.kt.
struct Picks {
    private var picks: [(id: String, words: Set<String>)] = [] // newest first

    init(_ saved: [String] = []) {
        for line in saved {
            guard let tab = line.firstIndex(of: "\t") else { continue }
            let id = String(line[..<tab])
            let words = Set(Self.tokens(String(line[line.index(after: tab)...])))
            if !id.isEmpty && !words.isEmpty { picks.append((id, words)) }
        }
    }

    /// One line for each pick, newest first, to give back to `init`.
    var lines: [String] {
        picks.map { $0.id + "\t" + $0.words.sorted().joined(separator: " ") }
    }

    /// Remembers that the image `id` was chosen after `typed` was searched for.
    mutating func add(_ id: String, typed: String) {
        let words = Set(Self.tokens(typed).filter { !Self.skip.contains($0) })
        if id.isEmpty || words.isEmpty { return }
        picks.removeAll { $0.id == id && $0.words == words }
        picks.insert((id, words), at: 0)
        if picks.count > Self.kept { picks.removeLast(picks.count - Self.kept) }
    }

    /// The images chosen before for a search that had every word of `typed`, newest first.
    /// The last word may still be being typed, so its first letters are enough.
    func first(_ typed: String) -> [String] {
        let all = Self.tokens(typed)
        let open = typed.lowercased().unicodeScalars.last.map(Self.isWordLetter) ?? false
        var whole = (open ? Array(all.dropLast()) : all).filter { !Self.skip.contains($0) }
        var start: String?
        if open, let last = all.last, !Self.skip.contains(last) {
            if last.count >= Self.start {
                start = last
            } else if whole.isEmpty {
                // Too few letters to go by as the start of a word. After other words it is
                // left out, as a word only just begun; alone it is taken as the whole word: "ok".
                whole = [last]
            }
        }
        if whole.isEmpty && start == nil { return [] }
        var out: [String] = []
        for pick in picks {
            guard whole.allSatisfy({ pick.words.contains($0) }) else { continue }
            if let start, !pick.words.contains(where: { $0.hasPrefix(start) }) { continue }
            if !out.contains(pick.id) { out.append(pick.id) }
            if out.count == Self.shown { break }
        }
        return out
    }

    private static let kept = 300 // picks remembered
    private static let shown = 6 // at most this many go in front of the search's own results
    private static let start = 3 // letters of an unfinished word that are enough to go by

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
