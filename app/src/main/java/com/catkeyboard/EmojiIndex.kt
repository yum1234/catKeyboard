package com.catkeyboard

import java.io.DataInputStream
import java.io.InputStream

/** One Emoji Kitchen image. Codes are hyphenated hex codepoints, e.g. "2764-fe0f". */
data class Combo(val left: String, val right: String, val date: String, val label: String) {
    private fun part(code: String) = "u" + code.replace("-", "-u")

    val id get() = "${left}_$right"
    val fileName get() = "${date}_${part(left)}_${part(right)}.png"
    val url
        get() = "https://www.gstatic.com/android/keyboard/emojikitchen/" +
            "$date/${part(left)}/${part(left)}_${part(right)}.png"
}

/** In-memory search over every combination. Built by tools/build_index.py. */
class EmojiIndex private constructor(
    private val dates: Array<String>,
    private val emojis: Array<Emoji>, // in Gboard's own order, so index doubles as rank
    private val left: IntArray,
    private val right: IntArray,
    private val date: IntArray,
    private val captions: Map<Int, List<String>>, // position -> words for that exact image
) {
    private class Emoji(val code: String, val name: String, val keywords: List<String>) {
        val nameWords = words(name)
        val keywordWords = keywords.flatMap { words(it) }
        val nameStems = nameWords.map(::stem)
        val keywordStems = keywordWords.map(::stem).toSet()
        val phrases = keywords.map { words(it).joinToString(" ") }
    }

    val size get() = left.size

    private fun combo(i: Int) = emojis[left[i]].let { l ->
        val r = emojis[right[i]]
        Combo(l.code, r.code, dates[date[i]], "${l.name} + ${r.name}")
    }

    fun find(ids: List<String>): List<Combo> {
        if (ids.isEmpty()) return emptyList()
        val wanted = ids.toSet()
        val found = HashMap<String, Combo>()
        for (i in left.indices) {
            val id = "${emojis[left[i]].code}_${emojis[right[i]].code}"
            if (id in wanted) found[id] = combo(i)
        }
        return ids.mapNotNull { found[it] }
    }

    /**
     * "cat" finds everything made with a cat, "cat + fire" needs one of each. Without a plus,
     * the words are tried as one emoji ("red heart"), as every possible pair, and as a loose
     * description of the picture ("sad kitty wearing a crown").
     */
    fun search(query: String, limit: Int = 400): List<Combo> {
        val best = IntArray(left.size)
        val sides = query.split('+').map { words(it) }.filter { it.isNotEmpty() }
        if (sides.isEmpty()) return emptyList()
        if (sides.size > 1) {
            scorePair(sides[0], sides[1], best)
        } else {
            val words = sides[0]
            scoreSingle(words, best)
            for (i in 1 until words.size) scorePair(words.take(i), words.drop(i), best)
            scoreDescription(words, best)
        }

        // Pack (score desc, Gboard rank asc, position) into longs to sort without boxing.
        var count = 0
        val keys = LongArray(left.size)
        for (i in best.indices) {
            if (best[i] == 0) continue
            val rank = (left[i] + right[i]).toLong()
            keys[count++] = ((100_000L - best[i]) shl 40) or (rank shl 20) or i.toLong()
        }
        keys.sort(0, count)
        return List(minOf(count, limit)) { combo((keys[it] and 0xFFFFF).toInt()) }
    }

    private fun scoreSingle(words: List<String>, best: IntArray) {
        val s = scores(words)
        for (i in best.indices) best[i] = maxOf(best[i], s[left[i]], s[right[i]])
    }

    private fun scorePair(a: List<String>, b: List<String>, best: IntArray) {
        val sa = scores(a)
        val sb = scores(b)
        for (i in best.indices) {
            val l = left[i]
            val r = right[i]
            if (sa[l] > 0 && sb[r] > 0) best[i] = maxOf(best[i], sa[l] + sb[r])
            if (sa[r] > 0 && sb[l] > 0) best[i] = maxOf(best[i], sa[r] + sb[l])
        }
    }

    /** Every meaningful word must describe one of the two emojis, in any order. */
    private fun scoreDescription(words: List<String>, best: IntArray) {
        val useful = words.filter { it !in FILLER }.distinct()
        if (useful.isEmpty()) return
        val perWord = useful.map { scores(listOf(it)) }
        for (i in best.indices) {
            var total = 0
            var usesLeft = false
            var usesRight = false
            for (s in perWord) {
                val l = s[left[i]]
                val r = s[right[i]]
                if (l == 0 && r == 0) {
                    total = 0
                    break
                }
                total += maxOf(l, r)
                if (l >= r) usesLeft = true
                if (r >= l) usesRight = true
            }
            // Prefer pictures where both halves are part of the description.
            val score = total / perWord.size + if (total > 0 && usesLeft && usesRight) 40 else 0
            best[i] = maxOf(best[i], score)
        }
        for ((i, caption) in captions) {
            val stems = caption.map(::stem)
            var total = 0
            var captionHits = 0
            for ((n, w) in useful.withIndex()) {
                val fromEmoji = maxOf(perWord[n][left[i]], perWord[n][right[i]])
                val fromCaption = when {
                    w in caption -> 90
                    stem(w) in stems -> 80
                    w.length > 2 && caption.any { it.startsWith(w) } -> 25
                    else -> 0
                }
                if (fromCaption > 0) captionHits++
                if (fromEmoji == 0 && fromCaption == 0) {
                    total = 0
                    break
                }
                total += maxOf(fromEmoji, fromCaption)
            }
            if (total > 0 && captionHits > 0) {
                // An image whose own description has every word is the best possible answer.
                val bonus = if (captionHits == useful.size) 100 else 40
                best[i] = maxOf(best[i], total / useful.size + bonus)
            }
        }
    }

    /** How well each emoji matches all of [words]; 0 means it doesn't. */
    private fun scores(words: List<String>): IntArray {
        val phrase = words.joinToString(" ")
        return IntArray(emojis.size) { i ->
            val e = emojis[i]
            when {
                e.nameWords == words -> 200
                phrase in e.phrases -> 80
                else -> {
                    var total = 0
                    for (w in words) {
                        val s = when {
                            w in e.nameWords -> 60
                            w in e.keywordWords -> 30
                            stem(w) in e.nameStems -> 28
                            stem(w) in e.keywordStems -> 25
                            e.nameWords.any { it.startsWith(w) } -> 20
                            e.keywordWords.any { it.startsWith(w) } -> 10
                            else -> return@IntArray 0
                        }
                        total += s
                    }
                    total / words.size
                }
            }
        }
    }

    companion object {
        private val SEPARATORS = Regex("[^a-z0-9]+")

        private val FILLER = setOf(
            "a", "an", "the", "with", "and", "of", "in", "on", "is", "that", "its", "very",
            "wearing", "holding", "has", "having", "made", "looks", "looking", "like", "emoji",
        )

        /** Just enough to match "cries"/"crying"/"cry" and "smiles"/"smiling"/"smile". */
        private fun stem(w: String): String = when {
            w.length > 4 && w.endsWith("ies") -> w.dropLast(3) + "y"
            w.length > 5 && w.endsWith("ing") -> w.dropLast(3)
            w.length > 4 && (w.endsWith("ed") || w.endsWith("es")) -> w.dropLast(2)
            w.length > 3 && w.endsWith("s") && !w.endsWith("ss") -> w.dropLast(1).removeSuffix("e")
            w.length > 3 && w.endsWith("e") -> w.dropLast(1)
            else -> w
        }

        private fun words(s: String) = s.lowercase().split(SEPARATORS).filter { it.isNotEmpty() }

        fun load(input: InputStream): EmojiIndex = DataInputStream(input.buffered()).use { d ->
            check(d.readInt() == 0x434B4232) { "Not a catKeyboard index" } // "CKB2"
            val dates = Array(d.readUnsignedShort()) { d.readUTF() }
            val emojis = Array(d.readUnsignedShort()) {
                Emoji(d.readUTF(), d.readUTF(), d.readUTF().split('|'))
            }
            val n = d.readInt()
            EmojiIndex(
                dates,
                emojis,
                IntArray(n) { d.readUnsignedShort() },
                IntArray(n) { d.readUnsignedShort() },
                IntArray(n) { d.readUnsignedByte() },
                List(d.readInt()) { d.readInt() to words(d.readUTF()) }.toMap(),
            )
        }
    }
}
