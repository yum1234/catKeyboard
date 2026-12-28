package com.catkeyboard

/**
 * What was typed when an image was chosen, so that the same words bring it back first:
 * however you described an image the last time is how you find it the next time.
 * Kept on the device only. ios/Search/Picks.swift is the same code.
 */
class Picks(saved: List<String> = emptyList()) {
    private class Pick(val id: String, val words: Set<String>)

    private val picks = ArrayList<Pick>() // newest first

    init {
        for (line in saved) {
            val id = line.substringBefore('\t')
            val words = tokens(line.substringAfter('\t', "")).toSet()
            if (id.isNotEmpty() && words.isNotEmpty()) picks += Pick(id, words)
        }
    }

    /** One line for each pick, newest first, to give back to the constructor. */
    val lines: List<String>
        get() = picks.map { it.id + "\t" + it.words.sorted().joinToString(" ") }

    /** Remembers that the image [id] was chosen after [typed] was searched for. */
    fun add(id: String, typed: String) {
        val words = tokens(typed).filter { it !in SKIP }.toSet()
        if (id.isEmpty() || words.isEmpty()) return
        picks.removeAll { it.id == id && it.words == words }
        picks.add(0, Pick(id, words))
        while (picks.size > KEPT) picks.removeAt(picks.size - 1)
    }

    /**
     * The images chosen before for a search that had every word of [typed], newest first.
     * The last word may still be being typed, so its first letters are enough.
     */
    fun first(typed: String): List<String> {
        val all = tokens(typed)
        val open = typed.lastOrNull()?.lowercaseChar()?.let { it in 'a'..'z' || it in '0'..'9' } == true
        var whole = (if (open) all.dropLast(1) else all).filter { it !in SKIP }
        var start = if (open) all.last().takeIf { it !in SKIP } else null
        if (start != null && start.length < START) {
            // Too few letters to go by as the start of a word. After other words it is left
            // out, as a word only just begun; alone it is taken as the whole word: "ok".
            if (whole.isEmpty()) whole = listOf(start)
            start = null
        }
        if (whole.isEmpty() && start == null) return emptyList()
        return picks
            .filter { p -> whole.all { it in p.words } && (start == null || p.words.any { it.startsWith(start) }) }
            .map { it.id }
            .distinct()
            .take(SHOWN)
    }

    private companion object {
        const val KEPT = 300 // picks remembered
        const val SHOWN = 6 // at most this many go in front of the search's own results
        const val START = 3 // letters of an unfinished word that are enough to go by

        /** Words every search has, which say nothing about which image was meant. */
        val SKIP = setOf("cat", "a", "an", "the", "with", "and")
        val SEPARATORS = Regex("[^a-z0-9]+")

        fun tokens(s: String) =
            s.lowercase().replace("'", "").replace("\u2019", "").split(SEPARATORS).filter { it.isNotEmpty() }
    }
}
