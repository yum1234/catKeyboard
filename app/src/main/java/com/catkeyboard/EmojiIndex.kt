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

/**
 * In-memory search over every combination. Built by tools/build_index.py.
 * ios/Search/EmojiIndex.swift is a port of this file: change both together.
 */
class EmojiIndex private constructor(
    private val dates: Array<String>,
    private val emojis: Array<Emoji>, // in Gboard's own order, so index doubles as rank
    private val left: IntArray,
    private val right: IntArray,
    private val date: IntArray,
    private val captions: Map<Int, Caption>, // position -> description of that exact image
) {
    private class Emoji(val code: String, val name: String, keywords: List<String>) {
        val nameWords = words(name)
        val nameKey = nameWords.filter { it !in FILLER }
        val nameStems = nameWords.map(::stem).toSet()
        val keywordWords = keywords.flatMap { words(it) }.toSet()
        val keywordStems = keywordWords.map(::stem).toSet()
        val phrases = keywords.map { words(it).joinToString(" ") }.toSet()

        /** How well one word describes this emoji, 0 to 80. */
        fun score(w: String, stem: String) = when {
            w in nameWords -> 80
            stem in nameStems -> 70
            w in keywordWords -> 60
            stem in keywordStems -> 50
            nameWords.any { it.startsWith(w) } -> 30
            keywordWords.any { it.startsWith(w) } -> 20
            else -> 0
        }
    }

    /** A hand-written line from tools/captions.txt: "what you see; extra search words". */
    private class Caption(text: String) {
        private val seen = words(text.substringBefore(';')).toSet()
        private val seenStems = seen.map(::stem).toSet()
        private val extra = words(text.substringAfter(';', "")).toSet()
        private val extraStems = extra.map(::stem).toSet()

        /** How well one word describes this image, 0 to 100. */
        fun score(w: String, stem: String) = when {
            w in seen -> 100
            stem in seenStems -> 90
            w in extra -> 70
            stem in extraStems -> 60
            w.length > 2 && (seen.any { it.startsWith(w) } || extra.any { it.startsWith(w) }) -> 25
            else -> 0
        }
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
     * "cat + fire" needs one emoji matching each side. Anything else is read as a description
     * of the picture ("cat with a smile"): images that fit every word come first, closest fit
     * first, followed by images that fit only some of the words.
     */
    fun search(query: String, limit: Int = 400): List<Combo> {
        val sides = query.split('+').map { words(it) }.filter { it.isNotEmpty() }
        if (sides.isEmpty()) return emptyList()
        val best = IntArray(left.size)
        if (sides.size > 1) scorePair(sides[0], sides[1], best) else scoreDescription(sides[0], best)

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

    private fun scorePair(a: List<String>, b: List<String>, best: IntArray) {
        val sa = phraseScores(a)
        val sb = phraseScores(b)
        for (i in best.indices) {
            val l = left[i]
            val r = right[i]
            if (sa[l] > 0 && sb[r] > 0) best[i] = maxOf(best[i], sa[l] + sb[r])
            if (sa[r] > 0 && sb[l] > 0) best[i] = maxOf(best[i], sa[r] + sb[l])
        }
    }

    /** How well each emoji, on its own, matches a whole phrase; 0 means it doesn't. */
    private fun phraseScores(words: List<String>): IntArray {
        val phrase = words.joinToString(" ")
        val useful = useful(words)
        val stems = useful.map(::stem)
        return IntArray(emojis.size) { i ->
            val e = emojis[i]
            when {
                e.nameKey == useful -> 200
                phrase in e.phrases -> 120
                else -> {
                    var total = 0
                    for (n in useful.indices) {
                        val s = e.score(useful[n], stems[n])
                        if (s == 0) return@IntArray 0
                        total += s
                    }
                    total / useful.size
                }
            }
        }
    }

    /**
     * Scores: under 100 when only some words fit, 100 to 200 when every word fits one of the
     * two emojis, up to 250 when the image's own description has every word.
     */
    private fun scoreDescription(words: List<String>, best: IntArray) {
        val useful = useful(words)
        val stems = useful.map(::stem)
        val perWord = useful.indices.map { n ->
            IntArray(emojis.size) { emojis[it].score(useful[n], stems[n]) }
        }
        // The whole query names one emoji, e.g. "four leaf clover".
        val phrase = words.joinToString(" ")
        val whole = IntArray(emojis.size) {
            when {
                emojis[it].nameKey == useful -> 230
                useful.size > 1 && phrase in emojis[it].phrases -> 210
                else -> 0
            }
        }

        for (i in best.indices) {
            val l = left[i]
            val r = right[i]
            var total = 0
            var matched = 0
            var usesLeft = false
            var usesRight = false
            for (s in perWord) {
                val a = s[l]
                val b = s[r]
                if (a == 0 && b == 0) continue
                total += maxOf(a, b)
                matched++
                if (a >= b) usesLeft = true
                if (b >= a) usesRight = true
            }
            var score = total / useful.size
            if (matched == useful.size) {
                // Prefer pictures where both halves are part of the description.
                score += 100 + if (usesLeft && usesRight && l != r) 20 else 0
            }
            best[i] = maxOf(score, whole[l], whole[r])
        }

        for ((i, caption) in captions) {
            var total = 0
            var matched = 0
            var inCaption = 0
            for (n in useful.indices) {
                val c = caption.score(useful[n], stems[n])
                val s = maxOf(c, perWord[n][left[i]], perWord[n][right[i]])
                if (s == 0) continue
                total += s
                matched++
                if (c > 0) inCaption++
            }
            var score = total / useful.size
            if (matched == useful.size) score += 100 + if (inCaption == useful.size) 50 else 0
            best[i] = maxOf(best[i], score)
        }
    }

    companion object {
        private val SEPARATORS = Regex("[^a-z0-9]+")
        private val FILLER = setOf(
            "a", "an", "the", "with", "and", "of", "in", "on", "is", "that", "its", "very",
            "wearing", "holding", "has", "having", "made", "looks", "looking", "like", "emoji",
        )

        private fun words(s: String) = s.lowercase().split(SEPARATORS).filter { it.isNotEmpty() }

        /** The words that carry meaning, or all of them if none do. */
        private fun useful(words: List<String>) =
            words.filter { it !in FILLER }.distinct().ifEmpty { words.distinct() }

        /** Just enough to match "cries"/"crying"/"cry" and "smiles"/"smiling"/"smile". */
        internal fun stem(w: String): String {
            val s = when {
                w.length > 4 && (w.endsWith("ies") || w.endsWith("ied")) -> w.dropLast(3) + "y"
                w.length > 5 && w.endsWith("ing") -> w.dropLast(3)
                w.length > 4 && (w.endsWith("ed") || w.endsWith("es")) -> w.dropLast(2)
                w.length > 3 && w.endsWith("s") && !w.endsWith("ss") -> w.dropLast(1).removeSuffix("e")
                w.length > 2 && w.endsWith("e") -> w.dropLast(1)
                else -> w
            }
            // "hugging" -> "hugg" -> "hug", and "kiss" -> "kis" so it still equals "kissing".
            return if (s.length > 2 && s[s.length - 1] == s[s.length - 2]) s.dropLast(1) else s
        }

        fun load(input: InputStream): EmojiIndex = DataInputStream(input.buffered()).use { d ->
            check(d.readInt() == 0x434B4233) { "Not a catKeyboard index" } // "CKB3"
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
                List(d.readInt()) { d.readInt() to Caption(d.readUTF()) }.toMap(),
            )
        }
    }
}
