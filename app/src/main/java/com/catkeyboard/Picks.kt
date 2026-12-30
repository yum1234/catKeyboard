package com.catkeyboard

/**
 * What was typed when an image was chosen, so that the same words bring it back first:
 * however you described an image the last time is how you find it the next time.
 * Kept on the device only. ios/Search/Picks.swift is the same code.
 */
class Picks(saved: List<String> = emptyList()) {
    /** A [guess] was not chosen with these words: they were given up before the image was found. */
    private class Pick(val id: String, val words: Set<String>, val guess: Boolean = false)

    private val picks = ArrayList<Pick>() // newest first

    init {
        for (line in saved) {
            val parts = line.split('\t')
            val words = tokens(parts.getOrElse(1) { "" }).toSet()
            if (parts[0].isNotEmpty() && words.isNotEmpty()) {
                picks += Pick(parts[0], words, parts.getOrNull(2) == GUESS)
            }
        }
    }

    /** One line for each pick, newest first, to give back to the constructor. */
    val lines: List<String>
        get() = picks.map {
            it.id + "\t" + it.words.sorted().joinToString(" ") + if (it.guess) "\t" + GUESS else ""
        }

    /** Remembers that the image [id] was chosen after [typed] was searched for. */
    fun add(id: String, typed: String) {
        val words = tokens(typed).filter { it !in SKIP }.toSet()
        if (id.isEmpty() || words.isEmpty()) return
        // A guess for these words was on the screen: now it is known, right or wrong.
        picks.removeAll { it.words == words && (it.guess || it.id == id) }
        picks.add(0, Pick(id, words))
        while (picks.size > KEPT) picks.removeAt(picks.size - 1)
    }

    /**
     * Remembers that [typed] was searched for and given up, and that the image [id] was then
     * chosen with other words. It may have been an earlier try at describing the same image,
     * so the next search with just these words shows the image too: see [guessed].
     */
    fun tried(id: String, typed: String) {
        val words = tokens(typed).filter { it !in SKIP }.toSet()
        if (id.isEmpty() || words.isEmpty()) return
        if (picks.any { !it.guess && it.id == id && it.words.containsAll(words) }) return // found by them as it is
        picks.removeAll { it.guess && it.words == words } // one guess for a wording: the latest
        picks.add(0, Pick(id, words, guess = true))
        while (picks.size > KEPT) picks.removeAt(picks.size - 1)
    }

    /**
     * The images chosen before for a search that had every word of [typed], newest first.
     * The last word may still be being typed, so its first letters are enough.
     */
    fun first(typed: String): List<String> {
        val (whole, start) = said(typed) ?: return emptyList()
        return picks
            .filter { p ->
                !p.guess && whole.all { it in p.words } && (start == null || p.words.any { it.startsWith(start) })
            }
            .map { it.id }
            .distinct()
            .take(SHOWN)
    }

    /**
     * The images that may be meant by [typed]: chosen with other words after a search with
     * just these words was given up. Newest first. A guess lasts until an image is chosen
     * with these words, which makes it a pick like any other or shows it was wrong.
     */
    fun guessed(typed: String): List<String> {
        val (whole, start) = said(typed) ?: return emptyList()
        return picks
            .filter { p ->
                val rest = p.words - whole
                p.guess && rest.size == p.words.size - whole.size &&
                    if (start == null) rest.isEmpty() else rest.size == 1 && rest.first().startsWith(start)
            }
            .map { it.id }
            .distinct()
            .take(GUESSES)
    }

    /** The finished words of a search and the beginning of the one still being typed. */
    private fun said(typed: String): Pair<Set<String>, String?>? {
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
        if (whole.isEmpty() && start == null) return null
        return whole.toSet() to start
    }

    companion object {
        private const val KEPT = 300 // picks remembered
        private const val SHOWN = 6 // at most this many go in front of the search's own results
        private const val START = 3 // letters of an unfinished word that are enough to go by
        private const val GUESSES = 2 // at most this many guesses are shown for a search
        private const val GUESS_AT = 3 // a guess goes after this many of the search's own results
        private const val SCREEN = 10 // images on the first screen
        private const val GUESS = "?" // the third field of a line that is a guess

        /** Words every search has, which say nothing about which image was meant. */
        private val SKIP = setOf("cat", "a", "an", "the", "with", "and")
        private val SEPARATORS = Regex("[^a-z0-9]+")

        private fun tokens(s: String) =
            s.lowercase().replace("'", "").replace("\u2019", "").split(SEPARATORS).filter { it.isNotEmpty() }

        /**
         * The results [found] with the [guessed] images on the first screen: after the first
         * three, since a guess may be wrong, unless the search shows them there by itself.
         */
        fun <T> withGuesses(found: List<T>, guessed: List<T>): List<T> {
            val first = found.take(SCREEN)
            val add = guessed.filter { it !in first }.distinct()
            if (add.isEmpty()) return found
            val rest = found.filter { it !in add }
            val at = minOf(GUESS_AT, rest.size)
            return rest.take(at) + add + rest.drop(at)
        }
    }
}

/**
 * The searches of one visit to the keyboard that were looked at and then given up for other
 * words. If the image chosen in the end is one they did not show, they were probably earlier
 * tries at describing it: [Picks.tried] keeps them. ios/Search/Picks.swift has the same code.
 */
class Tries {
    private class Try(val typed: String, val seen: Set<String>)

    private val given = ArrayList<Try>() // oldest first
    private var text = ""
    private var since = 0L // when the search came to be [text]
    private var shownFor: String? = null
    private var seen: Set<String> = emptySet()

    /** The search box says [now], typed by hand at the time [at], in milliseconds. */
    fun typed(now: String, at: Long) {
        val before = text
        val after = now.trim()
        if (after == before) return // a space more or less
        text = after
        // Given up: taken back or replaced, not added to, after it had been there to look at.
        if (before.isNotEmpty() && !after.startsWith(before) && at - since >= REST && shownFor == before) {
            given.removeAll { it.typed == before }
            given += Try(before, seen)
            if (given.size > KEPT) given.removeAt(0)
        }
        since = at
    }

    /** The search for [typed] is showing the images [ids], best first. */
    fun shown(typed: String, ids: List<String>) {
        shownFor = typed.trim()
        seen = ids.take(SCREEN).toSet()
    }

    /** The searches given up in this visit whose first screen did not have the image [id], newest first. */
    fun before(id: String): List<String> = given.filter { id !in it.seen }.map { it.typed }.reversed()

    /** A new visit, or an image was chosen: what was given up before is no longer of interest. */
    fun clear() {
        given.clear()
        text = ""
        since = 0
        shownFor = null
        seen = emptySet()
    }

    private companion object {
        const val REST = 1000L // milliseconds a search is there before it counts as looked at
        const val KEPT = 3 // tries remembered in one visit
        const val SCREEN = 10 // images on the first screen
    }
}
