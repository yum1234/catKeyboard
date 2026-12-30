import XCTest
@testable import CatSearch

/// How much memory the search index takes. A keyboard extension is allowed far less than an
/// app, and is closed without a word when it takes more. Named to run before the other
/// tests, so that what they leave behind is not counted.
final class AAMemoryTests: XCTestCase {
    #if canImport(Darwin)
    /// What the system counts against the limit, and the most it has been, in bytes.
    private static func footprint() -> (now: Int, peak: Int) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        if result != KERN_SUCCESS { return (-1, -1) }
        return (Int(info.phys_footprint), Int(info.ledger_phys_footprint_peak))
    }

    func testWhatTheIndexHolds() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("app/src/main/assets/kitchen.bin")
        let before = Self.footprint()
        let index = try EmojiIndex(data: Data(contentsOf: file))
        let loaded = Self.footprint()
        _ = index.search("cat")
        let first = Self.footprint()
        // A sitting at the keyboard: searches typed a letter at a time, some with slips in them.
        for text in [
            "cat sad", "cat with a hat", "happy cat with brown hair around its face", "cat rythm",
            "cat saftey", "cst sad", "cat aligator", "cat sercus", "cat holding a red heart and crying",
            "cat hrt", "sad", "cat + fire", "grumpy cat wearing sunglasses at the beach", "cat kristal",
            "cat champange", "cat xylophonne", "sleepy cat under a blanket", "cat pizza", "cat ghost",
            "angry cat with a knife",
        ] {
            for k in 1...text.count { _ = index.search(String(text.prefix(k))) }
        }
        let used = Self.footprint()
        // ... and a long one: more words than are kept, so the most that is kept shows.
        for text in [
            "cat wearing a party hat", "cat with heart eyes", "cat crying a river", "purple cat with horns",
            "cat in a spacesuit", "cat eating spaghetti", "cat holding a balloon", "frozen blue cat",
            "cat with a monocle", "cat reading a newspaper", "cat under an umbrella", "cat on a skateboard",
            "cat blowing a kiss", "cat with a bandage", "robot cat", "cat with a mustache",
            "cat in a teacup", "cat made of cheese", "cat with rainbow", "cat in the moon",
            "cat when the wifi goes down", "cat thing that sticks to the fridge", "cat good luck",
            "cat brb", "cat on my way", "cat this is fine", "cat stuck in a box", "cat not awake",
            "cat ballon", "cat mbrella", "upside down cat", "cat with a crown and a cape",
            "cat laughing so hard it cries", "cat waving goodbye", "cat with a thermometer",
            "cat zipping its mouth", "cat with dollar signs", "cat sneezing", "cat in a wizard hat",
            "cat exploding head",
        ] {
            for k in 1...text.count { _ = index.search(String(text.prefix(k))) }
        }
        let long = Self.footprint()
        func mb(_ bytes: Int) -> String { String(format: "%.1f", Double(bytes) / 1_048_576) }
        print("MEMORY before \(mb(before.now)) MB; the index \(mb(loaded.now - before.now)) MB, " +
              "at most \(mb(loaded.peak - before.now)) MB while it was read; " +
              "after the first search \(mb(first.now - before.now)) MB; " +
              "after 20 searches typed out \(mb(used.now - before.now)) MB; " +
              "after 60, \(mb(long.now - before.now)) MB, at most \(mb(long.peak - before.now)) MB")
        XCTAssertGreaterThan(loaded.now, 0)
    }
    #endif
}
