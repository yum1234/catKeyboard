package com.catkeyboard

import java.io.DataInputStream
import java.io.InputStream
import kotlin.math.abs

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
 * ios/Search/EmojiIndex.swift is a port of this file: change both together. All the maths is
 * on whole numbers so the two give the same order. Not thread safe: use from one thread.
 *
 * A search turns each word of the query into the words the index knows that it could stand
 * for, each with a quality from 1 to 100 (see [alternatives]), and scores every image by how
 * well its emojis and its own description fit those words (see [scoreDescription]).
 */
class EmojiIndex private constructor(
    private val dates: Array<String>,
    private val codes: Array<String>,
    private val names: Array<String>, // in Gboard's own order, so index doubles as rank
    keywords: List<List<String>>,
    private val left: IntArray,
    private val right: IntArray,
    private val date: IntArray,
    private val captionRows: IntArray, // rows that have their own description
    captionTexts: List<String>, // "what is seen; other words for it; what it brings to mind"
    groups: List<List<String>>, // tools/synonyms.txt
    private val related: ByteArray, // sorted "word:same;kind of;looser;definition;goes with;images;said the same\n"
    private val alike: Array<IntArray>, // per description: the descriptions of the images most like it
    private val formOf: Map<String, List<String>>, // "ate" -> eat: forms that no ending gives away
    private val madeFrom: Map<String, List<String>>, // "judgment" -> judge: words made from a word of the index
) {
    private class Term(val word: String, val alts: HashMap<Int, Int>, var small: Boolean = false) {
        /** Doubt said last that is an image too: it counts a little, as a word of position does. */
        var slight = false
    }
    private class Alternatives(val alts: HashMap<Int, Int>, val known: Boolean, val small: Boolean)

    private val nameKey = names.map { n -> words(n).filter { it !in FILLER } }
    private val nameWords = names.map { n -> words(n).filter { it !in GLUE }.toSet() }
    private val captionLead = captionTexts.map { it.substringBefore(';').substringBefore(',').trim() }
    private val codeId = codes.withIndex().associate { it.value to it.index }
    private val phrases = keywords.map { list -> list.map { words(it).joinToString(" ") }.toSet() }

    /** Every name and keyword of more than one word, each with a space at both ends. */
    private val ownPhrases by lazy {
        names.indices.flatMap { listOf(names[it].replace('_', ' ')) + phrases[it] }
            .filter { ' ' in it }.map { " $it " }.distinct()
    }

    /** Per emoji, what its own name or keywords say it lacks: the mouth of "face without mouth". */
    private val lacks by lazy {
        names.indices.map { e ->
            val out = HashSet<String>()
            for (text in listOf(names[e].replace('_', ' ')) + phrases[e]) {
                val ws = text.split(' ')
                for (k in 0 until ws.size - 1) if (ws[k] == "no" || ws[k] == "not" || ws[k] == "without") out += ws[k + 1]
            }
            out
        }
    }

    /** Every word an emoji or a description can be found by, sorted. Alternatives refer to these by position. */
    private val vocab: Array<String>
    private val vocabId = HashMap<String, Int>()
    private val emojiPost: Array<IntArray> // per word: emoji, weight, emoji, weight...
    private val captionPost: Array<IntArray> // per word: description, weight...
    private val captionPairs: Array<LongArray> // per description: neighbouring words
    private val byKey = HashMap<String, IntArray>() // shared form -> word, quality...
    private val synonyms = HashMap<String, Set<String>>() // shared form -> words meaning the same
    private val lexicon: List<String> // words a misspelling may be corrected to
    private val lexiconSet: Set<String>
    private val uses = IntArray(names.size) // how many images each emoji is in
    private val cache = HashMap<String, Alternatives>()

    /** The words a misspelling may be corrected to, by how they sound; made when first needed. */
    private val bySound: Map<String, List<String>> by lazy {
        val out = HashMap<String, ArrayList<String>>()
        fun add(key: String, v: String) {
            val list = out.getOrPut(key) { ArrayList() }
            if (v !in list) list += v
        }
        for (v in lexicon) {
            if (v.length < 4 || !v.all { it in 'a'..'z' }) continue
            add(sound(v), v)
            if ("ch" in v) add(sound(v.replace("ch", "k")), v) // "ch" may be said "k": anchor, stomach
        }
        out
    }

    /** The emojis that are a cat, by their place in [names]. */
    private val isCat: BooleanArray by lazy { BooleanArray(names.size) { names[it] in CATS } }

    /** The same words by their consonants ("hrt" for "heart", "blln" and "bln" for "balloon"). */
    private val byBare: Map<String, List<String>> by lazy {
        val out = HashMap<String, ArrayList<String>>()
        for (v in lexicon) {
            if (v.length < 4 || !v.all { it in 'a'..'z' }) continue
            for (k in setOf(bare(v), bare(once(v)))) {
                if (k.length in 3 until v.length) out.getOrPut(k) { ArrayList() } += v
            }
        }
        out
    }

    init {
        val emojiWords = HashMap<String, HashMap<Int, Int>>()
        for (i in names.indices) {
            for (w in nameKey[i]) emojiWords.getOrPut(w) { HashMap() }[i] = NAME
            for (k in keywords[i]) for (w in words(k)) {
                if (w in FILLER) continue
                val found = emojiWords.getOrPut(w) { HashMap() }
                if (i !in found) found[i] = KEYWORD
            }
        }
        val captionWords = HashMap<String, HashMap<Int, Int>>()
        val pairs = ArrayList<List<Pair<String, String>>>()
        val weights = intArrayOf(SEEN, EXTRA, ASSOCIATED, GROUP)
        for ((k, text) in captionTexts.withIndex()) {
            val found = ArrayList<Pair<String, String>>()
            for ((part, weight) in text.split(';').zip(weights.asList())) {
                for (phrase in part.split(',')) {
                    val u = words(phrase).filter { it !in FILLER }
                    for (w in u) {
                        val rows = captionWords.getOrPut(w) { HashMap() }
                        if (weight > (rows[k] ?: 0)) rows[k] = weight
                    }
                    found += u.zipWithNext()
                }
            }
            pairs += found
        }
        vocab = (emojiWords.keys + captionWords.keys).sorted().toTypedArray()
        for ((i, w) in vocab.withIndex()) vocabId[w] = i
        fun flat(m: Map<Int, Int>?) = IntArray(2 * (m?.size ?: 0)).also { out ->
            var n = 0
            m?.forEach { (k, v) -> out[n++] = k; out[n++] = v }
        }
        emojiPost = Array(vocab.size) { flat(emojiWords[vocab[it]]) }
        captionPost = Array(vocab.size) { flat(captionWords[vocab[it]]) }
        captionPairs = Array(pairs.size) { k ->
            pairs[k].map { (a, b) -> (vocabId.getValue(a).toLong() shl 32) or vocabId.getValue(b).toLong() }
                .distinct().toLongArray()
        }

        val forms = HashMap<String, ArrayList<Int>>()
        for ((i, w) in vocab.withIndex()) for ((k, q) in keysOf(w)) forms.getOrPut(k) { ArrayList() }.apply { add(i); add(q) }
        for ((k, list) in forms) byKey[k] = list.toIntArray()
        val same = HashMap<String, HashSet<String>>()
        for (g in groups) for (w in g) for ((k, q) in keysOf(w)) {
            if (q >= STEM) same.getOrPut(k) { HashSet() }.addAll(g.filter { it != w })
        }
        synonyms.putAll(same)
        lexicon = (vocab.toSet() + groups.flatten()).sorted()
        lexiconSet = lexicon.toHashSet()
        for (i in left.indices) {
            uses[left[i]]++
            uses[right[i]]++
        }
    }

    val size get() = left.size

    private fun combo(i: Int) =
        Combo(codes[left[i]], codes[right[i]], dates[date[i]], "${names[left[i]]} + ${names[right[i]]}")

    fun find(ids: List<String>): List<Combo> {
        if (ids.isEmpty()) return emptyList()
        val wanted = ids.toSet()
        // Only rows whose first emoji is the first of one that is wanted are worth an id.
        val firsts = BooleanArray(codes.size)
        for (id in ids) codeId[id.substringBefore('_')]?.let { firsts[it] = true }
        val found = HashMap<String, Combo>()
        for (i in left.indices) {
            if (!firsts[left[i]]) continue
            val id = "${codes[left[i]]}_${codes[right[i]]}"
            if (id in wanted) found[id] = combo(i)
        }
        return ids.mapNotNull { found[it] }
    }

    /**
     * Words that describe [combo], to show how it is found and to search for others like it:
     * the start of its own description if it has one, otherwise the names of its two emojis.
     */
    fun describe(combo: Combo): String {
        val k = described(combo)
        return if (k >= 0) captionLead[k] else combo.label.replace(" + ", " ").replace('_', ' ')
    }

    /**
     * The described images most like [combo], closest first, after the image itself: others
     * of its kind, and of those the ones that look most like it (tools/build_index.py works
     * out which). Nothing for an image without a description of its own.
     */
    fun similar(combo: Combo): List<Combo> {
        val k = described(combo)
        if (k < 0) return emptyList()
        return (listOf(k) + alike[k].filter { it < captionRows.size }).map { combo(captionRows[it]) }
    }

    /** Which description is [combo]'s, or -1 if it has none. */
    private fun described(combo: Combo): Int {
        val l = codeId[combo.left]
        val r = codeId[combo.right]
        for (k in captionRows.indices) {
            val i = captionRows[k]
            if (left[i] == l && right[i] == r) return k
        }
        return -1
    }

    /**
     * "cat + fire" needs one emoji matching each side. Anything else is read as a description
     * of the picture ("cat with a smile"): images that fit every word come first, closest fit
     * first, followed by images that fit only some of the words.
     */
    fun search(query: String, limit: Int = 400): List<Combo> {
        if (cache.size > CACHE_MOST) cache.clear()
        val sides = query.split('+').map { side -> little(rejoined(spelled(words(side)).map { settle(it) })) }
            .filter { it.isNotEmpty() }
        if (sides.isEmpty()) return emptyList()
        val said = sides.flatten()
        val typed = sides.map { catMeant(it, said) }
        val rows = ranked(typed, limit)
        // "car sad" may well be "cat sad": the first of what that finds, after the first three.
        val too = catToo(typed) ?: return rows.map(::combo)
        val first = rows.take(SCREEN)
        val more = ranked(too, SCREEN).filter { it !in first }.take(CAT_TOO)
        val rest = rows.filter { it !in more }
        val at = minOf(CAT_TOO_AT, rest.size)
        return (rest.take(at) + more + rest.drop(at)).map(::combo)
    }

    /**
     * A search that begins with a slip of "cat" which some image has as a word ("car sad",
     * "fat sad"), as it would be with "cat" there: it may be either. Null if it is not one.
     */
    private fun catToo(typed: List<List<String>>): List<List<String>>? {
        val ws = typed[0]
        val w = ws[0]
        if (ws.size < 2 || typed.any { side -> side.any { it in CATS } }) return null
        if (w !in CAT_SLIPS || w == "ca" || w in FILLER || standing(w, false) != 2) return null
        // A saying: "fat chance".
        for (j in 2..minOf(3, ws.size)) if (knownPhrase(ws.subList(0, j), j == ws.size) != null) return null
        return listOf(listOf("cat") + ws.drop(1)) + typed.drop(1)
    }

    /** The rows of the images for a search, best first. */
    private fun ranked(typed: List<List<String>>, limit: Int): IntArray {
        // What the words describe, whatever stands between them: "cat + laughing on its side"
        // names no emoji, and the "+" key is right beside the space bar.
        val described = lacking(lessened(typed.flatten())).flatMapIndexed { i, w -> apart(w, i == 0) }
        val best = IntArray(left.size)
        val cut = unwanted(described)
        var alone: IntArray?
        if (cut == null) {
            alone = scoreDescription(described, best)
        } else { // "hat not cowboy": hats, with the cowboy's sent to the end
            alone = scoreDescription(cut.wanted, best)
            if (!markDown(best, cut.groups)) alone = scoreDescription(described, best)
        }
        if (alone != null) catsFirst(best, alone)
        if (typed.size > 1) {
            val pair = typed.mapIndexed { n, side -> side.flatMapIndexed { i, w -> apart(w, n == 0 && i == 0) } }
            scorePair(pair[0], pair[1], best)
        }

        // Pack (score desc, Gboard rank asc, position) into longs to sort without boxing.
        var count = 0
        val order = LongArray(left.size)
        for (i in best.indices) {
            if (best[i] == 0) continue
            val rank = (left[i] + right[i]).toLong()
            order[count++] = ((100_000L - best[i]) shl 40) or (rank shl 20) or i.toLong()
        }
        order.sort(0, count)
        val rows = IntArray(minOf(count, limit)) { (order[it] and 0xFFFFF).toInt() }
        if (typed.size == 1) cover(rows)
        return rows
    }

    /**
     * Something of everything said. Two things half remembered may be of two images: "cat
     * sitting in a rose" is ten sitting cats, and the cat made with the rose comes after
     * them all. When no image on the first screen has one of the things said, the first
     * image that surely has it is moved up to the third place (the second and third, for
     * two such things). Every image before it keeps its place and the rest come one later.
     */
    private fun cover(rows: IntArray) {
        if (said.size < 2 || rows.size <= SCREEN) return
        val moved = ArrayList<Int>() // places in rows
        for (s in said.sortedByDescending { it.weight }) {
            if (moved.size == COVER_MOST) break
            if ((0 until SCREEN).any { fit(s, rows[it]) >= COVERED }) continue
            val at = (SCREEN until rows.size).firstOrNull { n ->
                val i = rows[n]
                n !in moved && fit(s, i) >= COVER_SURE && (!saidCat || isCat[left[i]] || isCat[right[i]])
            }
            if (at != null) moved += at
        }
        if (moved.isEmpty()) return
        val up = moved.map { rows[it] }
        val rest = rows.filterIndexed { n, _ -> n !in moved }
        val place = COVER_AT - up.size
        val out = rest.take(place) + up + rest.drop(place)
        for (n in rows.indices) rows[n] = out[n]
    }

    /** How well the image in row [i] fits one thing that was said. */
    private fun fit(s: Said, i: Int): Int {
        val k = captionAt[i]
        return maxOf(s.emoji[left[i]], s.emoji[right[i]], if (k < 0) 0 else s.caption[k])
    }

    /** One thing a description said: its weight, and how well each emoji and each caption fits it. */
    private class Said(val weight: Int, val emoji: IntArray, val caption: IntArray)

    /** What the last description said, thing by thing, and whether it said "cat": for [cover]. */
    private var said: List<Said> = emptyList()
    private var saidCat = false

    /** Where a row's own description is among [captionRows], or -1. */
    private val captionAt: IntArray by lazy {
        IntArray(left.size) { -1 }.also { for (k in captionRows.indices) it[captionRows[k]] = k }
    }

    // ---- what a query word may stand for ----------------------------------------------------

    /** Letters typed one at a time, as the word they spell: "s o s" is "sos", "u f o" is "ufo". */
    private fun spelled(ws: List<String>): List<String> {
        val out = ArrayList<String>()
        var i = 0
        while (i < ws.size) {
            var j = i
            while (j < ws.size && ws[j].length == 1 && ws[j][0] in 'a'..'z') j++
            val n = j - i
            // Two letters that begin with "a" or "i" are an article or "I" and a letter.
            if (n >= 3 || (n == 2 && ws[i] != "a" && ws[i] != "i")) {
                val w = ws.subList(i, j).joinToString("")
                if (own(w)) {
                    out += w
                    i = j
                    continue
                }
            }
            out += ws[i++]
        }
        return out
    }

    /** A stretched word as the word it was: "brrr" is "brr", "nooo" is "no". */
    private fun settle(w: String): String {
        if (!STRETCH.containsMatchIn(w) || alternatives(w, true).known) return w
        val two = STRETCH.replace(w) { it.groupValues[1].repeat(2) }
        val one = STRETCH.replace(w) { it.groupValues[1] }
        return listOf(two, one).firstOrNull { alternatives(it, true).known } ?: two
    }

    /**
     * How surely [s] is a word: 2 for one of the index or a form of one, 1 for another real
     * word, else 0. A [piece] of a search has to be a common word to count as one.
     */
    private fun standing(s: String, piece: Boolean): Int {
        if (piece && s in FILLER) return 1
        if (s in lexiconSet) return 2
        if (s.length < 3) return 0
        var best = 0
        for ((k, q) in keysOf(s)) {
            if (q < STEM) continue
            if (k in lexiconSet) return 2
            val entry = relatedTo(k) ?: continue
            val common = entry[0] == PLAIN_WORD || entry[0].firstOrNull() == USUAL_WORD
            val real = entry.take(4).any { it.isNotEmpty() } || entry.size > IMAGES && entry[IMAGES].isNotEmpty()
            if (common || !piece && real) best = 1
        }
        return best
    }

    /**
     * The words that [a] and [b] are the pieces of, if the space between them was typed in the
     * middle of a word or for a key of the row above the space bar; null if they are two words.
     * Several words it could be come with [EITHER] between them. [last] says [b] ends the search.
     */
    private fun pieced(a: String, b: String, last: Boolean): String? {
        if (a.length + b.length < 3 || !(a + b).all { it in 'a'..'z' } || relatedTo(a + "_" + b) != null) return null
        val sa = standing(a, true)
        val sb = standing(b, true)
        if (sa > 0 && (a in CATS || last && b.length == 1)) return null // a word and the start of the next
        val found = LinkedHashMap<String, Int>()
        for (key in MISSED_KEYS) {
            val w = a + key + b
            if (w.length >= 3 && w !in FILLER) found[w] = standing(w, false)
        }
        if (sa > 0 && (sb > 0 || last && starts(b))) {
            // Two words, or a word and what may be the start of the next: they are pieces only
            // of a word of the index, and only if it takes the missed key to make one.
            val words = sb > 0 && (a in FILLER || b in FILLER)
            if (a.length == 1 || words || a + b in FILLER || (found[a + b] ?: 0) > 0) return null
            return found.filterValues { it == 2 }.keys.joinToString(EITHER).ifEmpty { null }
        }
        val top = found.values.maxOrNull() ?: 0
        val need = if (last && b.length <= 2) 2 else maxOf(1, sa, sb) // the last word may be half typed
        return if (top >= need) found.filterValues { it == top }.keys.joinToString(EITHER) else null
    }

    /**
     * A word with the space bar hit in the middle of it, or for a key of the row above it, as
     * the word it was: "smi le" is "smile", "ca dy" is "candy", "ba g" is "bag" or "bang". And
     * two words with the space bar hit a keystroke too soon or too late, as [shifted] has them.
     */
    private fun rejoined(ws: List<String>): List<String> {
        val out = ArrayList<String>()
        var i = 0
        while (i < ws.size) {
            var w = if (i + 1 < ws.size) pieced(ws[i], ws[i + 1], i + 2 == ws.size) else null
            // "cat s ile" is "cat smile", not "cats ile".
            val held = w != null && i + 2 < ws.size && standing(ws[i], true) > 0 && standing(ws[i + 2], true) == 0 &&
                pieced(ws[i + 1], ws[i + 2], i + 3 == ws.size) != null
            if (held) w = null
            val two = if (w == null && !held && i + 1 < ws.size) shifted(ws[i], ws[i + 1], i + 2 == ws.size, i == 0) else null
            if (two != null) {
                out += two
                i += 2
                continue
            }
            out += w ?: ws[i]
            i += if (w != null) 2 else 1
        }
        return out
    }

    /**
     * [a] and [b] with the space between them typed a keystroke too soon or too late, as the
     * two words they were: "ca tsad" is "cat sad", "happyc at" is "happy cat". Null if they
     * are not that. [last] says [b] ends the search, [first] that [a] begins it.
     */
    private fun shifted(a: String, b: String, last: Boolean, first: Boolean): List<String>? {
        if (!(a + b).all { it in 'a'..'z' }) return null
        fun word(s: String) = s in FILLER && s.length >= 2 || s.length >= 3 && standing(s, false) == 2
        fun none(s: String) = s.length >= 3 && s !in FILLER && standing(s, true) == 0
        val rest = b.substring(1)
        // Most searches begin with "cat": "ca train" is a cat and rain, or a cat and a train.
        if (first && a == "ca" && b[0] == 't' && word(rest)) return listOf("cat", if (none(b)) rest else rest + EITHER + b)
        // ... and "cats mile" is a cat's smile, if "mile" is no word of the index.
        if (first && a == "cats" && b !in FILLER && standing(b, false) < 2 && side("s$b", true)) {
            return listOf("cat", if (standing(b, true) == 0) "s$b" else b + EITHER + "s" + b)
        }
        // Not onto "cat", which "cats" says no more than; nor while the word may still be
        // being typed: "cat sto" is not "cats to".
        if (a !in CATS && none(b) && !(last && (starts(b) || begins(b))) && word(a + b[0]) && word(rest)) {
            return listOf(a + b[0], rest)
        }
        if (none(a) && word(a.dropLast(1)) && word(a.last() + b)) return listOf(a.dropLast(1), a.last() + b)
        return null
    }

    /**
     * A word no list has that says by its ending what is missing, as the words for that:
     * "hatless cat" is "cat without hat". The ones a list has mean something else, or more:
     * "heartless", "speechless".
     */
    private fun lacking(ws: List<String>): List<String> {
        val gone = ws.filter {
            it.length > 6 && it.endsWith("less") && !own(it) && family(it.dropLast(4), 100, HashMap())
        }
        if (gone.isEmpty()) return ws
        val rest = ws.filter { it !in gone }
        return rest.ifEmpty { listOf("cat") } + gone.flatMap { listOf("without", it.dropLast(4)) }
    }

    /**
     * What is said to be missing, as the one word there is for it: "no hope", "without hope"
     * and "not any hope" are "hopeless". Only where nothing was described before it ("laughing
     * no tears" is laughing, without the tears), not where a saying or a name has the words
     * ("no way", "no mouth"), and not where the word means something else ("timeless").
     */
    private fun lessened(ws: List<String>): List<String> {
        if (ws.none { it in LESS_AFTER || it == "not" }) return ws
        val out = ArrayList<String>()
        var n = 0
        while (n < ws.size) {
            val w = ws[n]
            var k = if (w in LESS_AFTER) 1 else if (w == "not" && ws.getOrNull(n + 1) == "any") 2 else 0
            if (k == 1 && n + 2 < ws.size && ws[n + 1] in LESS_SKIP) k = 2 // "without a hope", "without any fear"
            val word = if (k > 0 && n + k < ws.size) less(ws[n + k]) else null
            if (word != null && !spokenFor(ws, n, n + k + 1) && !told(out)) {
                out += word
                n += k + 1
            } else {
                out += w
                n++
            }
        }
        return out
    }

    /**
     * The word for being without [x], if there is one that means something: the index has it,
     * or a list gives another word for it ("hopeless: desperate"), or images of its own. A
     * loose link alone says too little: "tearless: eyed", "boneless: bee".
     */
    private fun less(x: String): String? {
        val stems = if (x.length > 3 && x.endsWith("s") && !x.endsWith("ss")) listOf(x, x.dropLast(1)) else listOf(x)
        for (s in stems) {
            if (s in LESS_NOT || s.length < 3) continue
            for (c in if (s.endsWith("y")) listOf(s + "less", s.dropLast(1) + "iless") else listOf(s + "less")) {
                if (family(c, 100, HashMap())) return c
                val entry = relatedTo(c) ?: continue
                if (LESS_TIERS.any { tier -> entry.getOrNull(tier)?.any { it !in MARKS } == true }) return c
            }
        }
        return null
    }

    /** True if a saying or an emoji's name has the words from [a] up to [b] among its own. */
    private fun spokenFor(ws: List<String>, a: Int, b: Int): Boolean {
        for (i in maxOf(0, a - 6)..a) {
            for (j in maxOf(b, i + 2)..minOf(i + PHRASE_WORDS, ws.size)) {
                if (knownPhrase(ws.subList(i, j), j == ws.size) != null) return true
            }
        }
        val said = " " + ws.subList(a, b).joinToString(" ") + " "
        return ownPhrases.any { said in it }
    }

    /** True if the words describe something, the cat aside. */
    private fun told(ws: List<String>) =
        !ws.all { it in FILLER || it in CATS } && terms(ws).any { !it.small && it.word !in CATS && it.word !in WEAK }

    /**
     * A word typed without its spaces, as the words it was: "bluehalo" is "blue halo". [first]
     * says that it begins the search.
     */
    private fun apart(w: String, first: Boolean): List<String> {
        if (w.length < 5 || !w.all { it in 'a'..'z' } || own(w) || starts(w) || begins(w)) return listOf(w)
        for (k in 2 until w.length - 1) { // a phrase that a list has: "crystalball"
            val (a, b) = w.substring(0, k) to w.substring(k)
            if (relatedTo(a + "_" + b) != null) return listOf(a, b)
        }
        // Most searches begin with "cat": with its "t" taken by the backspace key, which is
        // above the right end of the space bar, it is "ca" and the next word in one: "casad".
        val rest = w.substring(2)
        if (first && w.startsWith("ca") && (rest in FILLER || side(rest, true))) return listOf("cat", rest)
        val two = halves(w)
        // Two words of the index around a key of the row above the space bar say more than a
        // likeness to one word does: "catbfish" is "cat fish", "highvfive" is "high five".
        if (two.isEmpty()) missed(w, true)?.let { return it }
        // With a word that sounds like it, or is one slip away, it is more likely one word misspelt.
        if (alternatives(w, true).alts.values.any { it >= SOUND_NEAR }) return listOf(w)
        if (two.isNotEmpty()) return evenest(two) ?: missed(w, false) ?: listOf(w)
        return missed(w, false) ?: evenest(thirds(w)) ?: dropped(w) ?: listOf(w)
    }

    /** True for a word that the index or a list has, in some form. */
    private fun own(w: String) =
        family(w, 100, HashMap()) || keysOf(w).any { it.value >= STEM && relatedTo(it.key) != null }

    /** True if [w] is how a word of the index begins: it may still be being typed. */
    private fun starts(w: String): Boolean {
        var lo = 0
        var hi = lexicon.size
        while (lo < hi) {
            val mid = (lo + hi) ushr 1
            if (lexicon[mid] < w) lo = mid + 1 else hi = mid
        }
        return lo < lexicon.size && lexicon[lo].startsWith(w)
    }

    /** True if [w] is how a word or phrase of the dictionary begins: "carpen" is not "car pen". */
    private fun begins(w: String): Boolean {
        val at = firstLineFrom(w) // the first line not before w: the one that begins with it, if any does
        if (at >= related.size) return false
        for (k in w.indices) if (related[at + k] != w[k].code.toByte()) return false
        return true
    }

    private fun word(s: String) = s.length >= 3 && (s in FILLER || s in lexiconSet)

    /**
     * True for what may stand beside a space that was missed: a word of the index, a form of
     * one, or a little word; if [sure], a word of the index of three letters or more and no
     * little word.
     */
    private fun side(s: String, sure: Boolean) =
        if (sure) s.length >= 3 && s !in FILLER && standing(s, false) == 2
        else s.length >= 2 && (s in FILLER || standing(s, false) == 2)

    /**
     * [w] as two words with a key of the row above the space bar typed for the space between
     * them: "catbsad" is "cat sad". [sure] is how [side] is to judge the two.
     */
    private fun missed(w: String, sure: Boolean): List<String>? =
        evenest(
            (1 until w.length - 2).filter { w[it] in ABOVE_SPACE }
                .map { listOf(w.substring(0, it), w.substring(it + 1)) }
                .filter { p -> p.all { side(it, sure) } },
        )

    /**
     * [w] as two words with the backspace key, above the right end of the space bar, hit for
     * the space between them, so that the first lost its last letter: "golcrown" is "gold
     * crown" or "golf crown". Null if it is as likely one word misspelt.
     */
    private fun dropped(w: String): List<String>? {
        val found = ArrayList<List<String>>()
        for (k in 2 until w.length - 2) {
            val a = w.substring(0, k)
            val b = w.substring(k)
            if (!side(b, true)) continue
            val whole = if (a == "ca") listOf("cat") // the word most searches have
            else ('a'..'z').map { a + it }.filter { it in FILLER || a.length >= 3 && standing(it, false) == 2 }
            if (whole.isNotEmpty() && whole.size <= DROPPED_MOST) found += listOf(whole.joinToString(EITHER), b)
        }
        val best = found.minByOrNull { p ->
            (if (p[0] == "cat") 0 else 1_000) + abs(p[0].substringBefore(EITHER).length - p[1].length)
        } ?: return null
        // A word two slips away that is not the one cut off: more likely that word misspelt.
        val said = best[0].split(EITHER)
        return if (alternatives(w, true).alts.any { it.value >= TYPO2 && vocab[it.key] !in said }) null else best
    }

    /** [w] as two words of the index, every way there is. */
    private fun halves(w: String) =
        (3..w.length - 3).filter { word(w.substring(0, it)) && word(w.substring(it)) }
            .map { listOf(w.substring(0, it), w.substring(it)) }

    /** [w] as three words of the index, where the middle one may be "on" or "of". */
    private fun thirds(w: String): List<List<String>> {
        val n = w.length
        return (3..n - 5).filter { word(w.substring(0, it)) }.flatMap { i ->
            (i + 2..n - 3).filter { j ->
                val middle = w.substring(i, j)
                word(w.substring(j)) && (word(middle) || j - i == 2 && middle in FILLER)
            }.map { j -> listOf(w.substring(0, i), w.substring(i, j), w.substring(j)) }
        }
    }

    /** Of the ways to cut a word in pieces: "cat" and a word if that is one, else the most even. */
    private fun evenest(found: List<List<String>>) =
        found.filter { p -> p.any { it !in FILLER } }.minByOrNull { p ->
            (if (p[0] == "cat") 0 else 1_000) + p.maxOf { it.length } - p.minOf { it.length }
        }

    /**
     * [keys], and the words that [w] is a form of in a way no ending gives away: "ate" is
     * "eat" as surely as "eats" is, and "mice" are "mouse". A word made from another
     * ("judgment" from "judge", "pride" and "proud") is a looser form of it, as "sleepy" is
     * of "sleep", and so are its own forms: "judgments".
     */
    private fun keysOf(w: String): Map<String, Int> {
        val regular = keys(w)
        val whole = formOf[w]
        if (whole == null && regular.none { (k, q) -> q >= STEM && k in madeFrom }) return regular
        val out = LinkedHashMap(regular)
        fun add(v: String, q: Int) {
            for (k in listOf(v, american(v))) if ((out[k] ?: 0) < q) out[k] = q
        }
        whole?.forEach { add(it, STEM) }
        for ((k, q) in out.entries.toList()) {
            if (q >= STEM) madeFrom[k]?.forEach { add(it, LOOSE * q / 100) }
        }
        return out
    }

    /** Adds the words that are forms of [w], and of words meaning the same. False if there are none. */
    private fun family(w: String, quality: Int, alts: HashMap<Int, Int>): Boolean {
        var found = false
        fun add(list: IntArray, q: Int, scale: Int) {
            for (n in list.indices step 2) {
                val q2 = scale * minOf(q, list[n + 1]) / 100
                if (q2 > (alts[list[n]] ?: 0)) alts[list[n]] = q2
            }
            found = true
        }
        for ((k, q) in keysOf(w)) {
            byKey[k]?.let { add(it, q, quality) }
            if (q < STEM) continue
            for (other in synonyms[k] ?: continue) {
                for ((k2, q2) in keysOf(other)) byKey[k2]?.let { add(it, q2, quality * SYNONYM / 100) }
            }
        }
        return found
    }

    /** What is known about a word the index lacks: lists of words it has, closest in meaning first. */
    private fun relatedTo(word: String): List<List<String>>? {
        val at = firstLineFrom(word)
        if (at >= related.size || compareKey(at, word) != 0) return null
        return tiers(at)
    }

    /** Start of the first dictionary line whose word is not before [word]. */
    private fun firstLineFrom(word: String): Int {
        var lo = 0
        var hi = related.size
        while (lo < hi) {
            var mid = (lo + hi) ushr 1
            while (mid > lo && related[mid - 1] != NEWLINE) mid--
            if (compareKey(mid, word) < 0) lo = lineEnd(mid) + 1 else hi = mid
        }
        return lo
    }

    private fun lineEnd(start: Int): Int {
        var i = start
        while (related[i] != NEWLINE) i++
        return i
    }

    private fun compareKey(start: Int, word: String): Int {
        var i = start
        var k = 0
        while (true) {
            val ended = related[i] == COLON
            if (ended || k == word.length) return if (ended && k == word.length) 0 else if (ended) -1 else 1
            val d = related[i] - word[k].code
            if (d != 0) return d
            i++
            k++
        }
    }

    /**
     * Start of the dictionary line for what [prefix] is the beginning of: a word or saying
     * that at most [most] more letters finish, with no further word ("cant_wai" is
     * "cant_wait"). One that a saying names images for comes before any other ("not awa" is
     * "not awake", not "not away"), then the shortest. -1 if there is none.
     */
    private fun completed(prefix: String, most: Int): Int {
        var at = firstLineFrom(prefix)
        var best = -1
        var least = Int.MAX_VALUE
        while (at < related.size) {
            var i = at
            var k = 0
            while (k < prefix.length && related[i].toInt() == prefix[k].code) {
                i++
                k++
            }
            if (k < prefix.length) break // the lines that begin with it have ended
            var more = 0
            var oneWord = true
            while (related[i] != COLON) {
                if (related[i] == UNDERSCORE) oneWord = false
                i++
                more++
            }
            val end = lineEnd(i)
            var parts = 0
            while (i < end && parts < IMAGES) if (related[i++] == SEMICOLON) parts++
            val named = parts == IMAGES && i < end && related[i] != OPPOSITE_MARK
            val rank = if (named) more else more + UNNAMED
            if (oneWord && more <= most && rank < least) {
                best = at
                least = rank
            }
            at = end + 1
        }
        return best
    }

    private fun tiers(lineStart: Int): List<List<String>> {
        var from = lineStart
        while (related[from] != COLON) from++
        val text = String(related, from + 1, lineEnd(from) - from - 1, Charsets.US_ASCII)
        return text.split(';').map { tier -> tier.split(' ').filter { it.isNotEmpty() } }
    }

    /** Dictionary entries for the words one slip away from [w]. */
    private fun relatedNear(w: String): List<List<List<String>>> {
        val out = ArrayList<List<List<String>>>()
        var at = firstLineFrom(w.substring(0, 1))
        while (at < related.size && related[at].toInt() == w[0].code) {
            var colon = at
            while (related[colon] != COLON) colon++
            val length = colon - at
            if (length >= 5 && abs(length - w.length) <= 1 &&
                distance(w, String(related, at, length, Charsets.US_ASCII), 1) <= 1
            ) {
                out += tiers(at)
            }
            at = lineEnd(colon) + 1
        }
        return out
    }

    /**
     * Adds the word a misspelling was meant to be and whatever else that word means, as much
     * less surely as the fix is unsure: "rythm" is rhythm, and so a beat. The images a
     * saying means by the word are only for a close fix: "wissle" is a whistle before it is
     * "wise" with two slips, and the light bulb that goes with wise.
     */
    private fun mend(v: String, quality: Int, alts: HashMap<Int, Int>) {
        val known = family(v, quality, alts)
        val close = quality >= SOUND_NEAR
        if (close) addImages(relatedTo(v)?.getOrNull(IMAGES) ?: emptyList(), quality, alts)
        if (!known) return // only a list has it ("yoghurt"): it would be looked at as a misspelling in turn
        for ((id, q) in alternatives(v, false).alts) {
            if (!close && vocab[id][0] == IMAGE_MARK) continue
            val q2 = q * quality / 100
            if (q2 > 0 && q2 > (alts[id] ?: 0)) alts[id] = q2
        }
    }

    /**
     * Adds the words that are said just like the one typed, each as if it had been typed:
     * "flew" may be "flu", "stake" the "steak" a saying has images for. A word that means
     * something itself means that first: "pear" is seldom "pair", nor "knew" "new".
     */
    private fun addHeard(entry: List<List<String>>, known: Boolean, scale: Int, alts: HashMap<Int, Int>) {
        val same = entry.getOrNull(SAME_SOUND) ?: return
        val means = known || (0..IMAGES).any { entry[it].isNotEmpty() && entry[it] != PLAIN_WORD }
        val quality = (if (means) HEARD_KNOWN else HEARD) * scale / 100
        for (v in same) {
            family(v, quality, alts)
            addImages(relatedTo(v)?.getOrNull(IMAGES) ?: emptyList(), quality, alts)
        }
    }

    /** Adds what a dictionary entry leads to. */
    private fun addRelated(entry: List<List<String>>, tiers: IntArray, scale: Int, alts: HashMap<Int, Int>) {
        for ((tier, targets) in entry.withIndex()) {
            if (tier >= tiers.size || tiers[tier] == 0) continue
            val quality = tiers[tier] * scale / 100
            if (tier == IMAGES) addImages(targets, quality, alts) else for (t in targets) if (t != USUAL_WORD) kin(t, quality, alts)
        }
    }

    /**
     * [family] for a word the dictionary led to. One that fits a great many of the described
     * images says little about which is meant: "cowardly" is also "yellow", and most of the
     * cats are yellow.
     */
    private fun kin(w: String, quality: Int, alts: HashMap<Int, Int>) {
        val mine = HashMap<Int, Int>()
        family(w, quality, mine)
        for ((v, q) in mine) {
            val share = captionPost[v].size / 2 * 100 / maxOf(captionRows.size, 1)
            val fit = if (share > BROAD) q * BROAD / share else q
            if (fit > (alts[v] ?: 0)) alts[v] = fit
        }
    }

    /**
     * Adds the images a saying means, which come best first: each fits a little less than
     * the one before ("very angry" is the red face first), unless "=" in front of it says
     * that it fits as well. A "-" in front of them all marks small talk, and is no image;
     * nor is "--", which marks doubt that is small talk when it is said last.
     */
    private fun addImages(images: List<String>, quality: Int, alts: HashMap<Int, Int>) {
        var fit = quality
        var first = true
        for (image in images) {
            if (image == SMALL_TALK || image == LAST_TALK) continue
            if (!first && !image.startsWith("=")) fit = fit * NEXT / 100
            first = false
            family(image.removePrefix("="), fit, alts)
        }
    }

    /**
     * The words of the index that [w] may stand for, each with a quality from 1 to 100: the
     * word itself and its other endings, words that mean the same (synonyms.txt), what the
     * dictionary says it is ("stallion" is a horse), what it goes with ("barista" and coffee),
     * a likely misspelling, and words that start the same way. [last] says the word is the
     * one still being typed, so it may be only the beginning of a word.
     */
    private fun alternatives(w: String, last: Boolean): Alternatives {
        val cacheKey = if (last) w else "$w "
        cache[cacheKey]?.let { return it }
        if (EITHER in w) { // one of several words: "ba g" is "bag" or "bang"
            val each = w.split(EITHER).map { alternatives(it, false) }
            val merged = HashMap<Int, Int>()
            for (one in each) for ((v, q) in one.alts) if (q > (merged[v] ?: 0)) merged[v] = q
            return Alternatives(merged, each.any { it.known }, false).also { cache[cacheKey] = it }
        }
        val alts = HashMap<Int, Int>()
        var known = family(w, 100, alts)
        // The dictionary entry for the word itself, else for the word it is a form of.
        var real = false
        var listed = false // some list has the word, if only the word vectors
        var small = false // said about no image: "now", "honestly"
        var plain = false // a common word, so not another word misspelt: "less" is not "legs"
        var usual = false // a common word that a list explains, and as little a misspelling
        val forms = keysOf(w).entries.filter { it.value >= STEM }
            .sortedWith(compareBy({ -it.value }, { american(it.key) != it.key }, { it.key }))
        for ((k, q) in forms) {
            val entry = relatedTo(k) ?: continue
            usual = entry[0].firstOrNull() == USUAL_WORD
            if (entry[0] == PLAIN_WORD) {
                plain = true
                // Nothing more on its line: the word it is a form of may have one.
                if (entry.drop(1).all { it.isEmpty() }) continue
            }
            listed = true
            // A word the dictionary or a saying has is a real word; one that only the word
            // vectors have may be a misspelling they picked up.
            real = entry.take(4).any { it.isNotEmpty() } || entry.size > IMAGES && entry[IMAGES].isNotEmpty()
            val tiers = if (known) RELATED_KNOWN else RELATED
            addRelated(entry, tiers, q, alts)
            addHeard(entry, known, q, alts)
            small = entry.getOrNull(IMAGES)?.firstOrNull() == SMALL_TALK
            if (entry.getOrNull(IMAGES).isNullOrEmpty()) {
                // "legends" has a line of its own, but the saying is for "legend".
                for ((k2, q2) in forms) {
                    val images = if (k2 == k) null else relatedTo(k2)?.getOrNull(IMAGES)
                    if (images.isNullOrEmpty()) continue
                    addImages(images, tiers[IMAGES] * q2 / 100, alts)
                    real = true
                    small = images[0] == SMALL_TALK
                    break
                }
            }
            break
        }
        if (!known) {
            // A saying typed without its space: "slowcoach" is "slow coach".
            for (k in 2 until w.length - 1) {
                val entry = relatedTo(w.substring(0, k) + "_" + w.substring(k)) ?: continue
                real = true
                listed = true
                addRelated(entry, PHRASE, 100, alts)
            }
        }
        if (last && !known && !real && !plain && w.length >= 4) {
            // Still being typed, and how a word of the dictionary begins: "stallio" is a horse.
            val at = completed(w, COMPLETE_WORD_MOST)
            if (at >= 0) {
                val entry = tiers(at)
                val said = if (entry[0] == PLAIN_WORD) listOf(emptyList<String>()) + entry.drop(1) else entry
                addRelated(said, RELATED, COMPLETE_WORD, alts)
            }
        }
        if (plain) {
            real = true
            listed = true
            if (alts.isEmpty()) small = true // it says nothing about any image: left out like small talk
        }
        if (!known && !plain && !usual && w.length >= 4) {
            // Not a word the index has: try it as a misspelling. A real but unlisted word
            // ("moose") is less likely to be a slip for a listed one ("mouse"), and a common
            // one is none: "depth" is not "death", nor a "president" a "present".
            val limit = if (w.length < 6) 1 else 2
            var best = limit + 1
            val closest = ArrayList<String>()
            for (v in lexicon) {
                if (v[0] != w[0] || v.length < 4) continue
                val d = distance(w, v, limit)
                if (d > limit || d > best) continue
                if (d < best) closest.clear()
                best = d
                closest += v
            }
            if (!real) {
                // The one slip may be at the start of the word: "nalloon", "mbrella".
                val slips = firstSlips(w).filter { it.length >= 4 && it in lexiconSet }
                if (slips.isNotEmpty()) {
                    if (best > 1) closest.clear()
                    best = 1
                    closest += slips
                }
            }
            // A word spelt the way it sounds: "sercus", "kristal". Not for a word that some
            // list has, which was more likely meant as it is.
            val sounds = ArrayList<Pair<String, Int>>()
            var key = ""
            if (!listed && w.all { it in 'a'..'z' }) {
                key = sound(w)
                if (key.length >= 2) {
                    // Those spelt nearly the same, else all of them unless the word is short,
                    // where many sound the same.
                    val same = bySound[key] ?: emptyList()
                    val close = same.filter { distance(w, it, 2) <= 2 }
                    if (close.isNotEmpty()) {
                        for (v in close) sounds += v to if (best > 1) SOUND_NEAR else SOUND_FAR
                    } else if (key.length >= SOUND_LONG) {
                        for (v in same) sounds += v to SOUND_FAR
                    }
                }
            }
            // A slip in a word only the dictionary knows: "aligator" -> "alligator" -> reptile.
            val near = if (best > 1 && !real && w.length >= 5 && sounds.isEmpty()) relatedNear(w) else emptyList()
            for (entry in near) addRelated(entry, RELATED, TYPO_REAL, alts)
            if (key.length >= SOUND_ALMOST_LONG && sounds.isEmpty() && near.isEmpty() && best > limit) {
                // ... or nearly the way it sounds, one sound out in a long word: "anaversy".
                var low = 4
                for ((k, same) in bySound) {
                    if (k.length < SOUND_ALMOST_LONG || distance(key, k, 1) > 1) continue
                    for (v in same) {
                        val d = distance(w, v, 3)
                        if (d < low) {
                            sounds.clear()
                            low = d
                        }
                        if (d == low && d < 4) sounds += v to SOUND_ALMOST
                    }
                }
            }
            if (near.isEmpty()) {
                for (v in closest) {
                    // The likeliest slip is the key next to the one meant: "nask" is "mask" before "nasa".
                    val q = if (best > 1) TYPO2 else if (oneKeyOff(w, v)) TYPO1 + NEXT_KEY else TYPO1
                    mend(v, if (real) q * TYPO_REAL / 100 else q, alts)
                }
            }
            for ((v, q) in sounds) mend(v, q, alts)
        }
        if (w.length in 2..4 && !known && !listed && !plain && !usual && w.all { it in 'a'..'z' } && !(last && starts(w))) {
            // A few letters that no list has ("sry" is one that some do): a short word of the
            // index with one slip in it, which the search for misspellings above leaves alone
            // because so many short words are one slip from each other.
            val tries = ArrayList<String>()
            if (w.length == 3) {
                for (j in w.indices) { // one key beside the right one: "dpg"
                    for (c in BESIDE[w[j]] ?: "") tries += w.substring(0, j) + c + w.substring(j + 1)
                }
                tries += "" + w[1] + w[0] + w[2] // two letters the wrong way round: "sda"
                tries += "" + w[0] + w[2] + w[1]
            }
            if (w.length <= 3) { // a letter left out, not the first: "lck", "sd"
                for (j in 1..(if (w.length == 3) 3 else 1)) {
                    for (c in 'a'..'z') tries += w.substring(0, j) + c + w.substring(j)
                }
            }
            for (v in tries) if (v in lexiconSet) mend(v, SHORT_SLIP, alts)
            if (w.length == 4) {
                for (j in 0..2) { // a letter twice: "saad"
                    val v = w.removeRange(j, j + 1)
                    if (w[j] == w[j + 1] && v in lexiconSet) mend(v, SHORT_TWICE, alts)
                }
                for (j in 0..3) { // two keys at once, the right one and the one beside it: "dogf"
                    val v = w.removeRange(j, j + 1)
                    val by = listOfNotNull(w.getOrNull(j - 1), w.getOrNull(j + 1))
                    if (v in lexiconSet && by.any { w[j] in (BESIDE[it] ?: "") }) mend(v, SHORT_SLIP, alts)
                }
            }
        }
        if (w.length >= 3 && !known && !plain && !usual && (!listed || 'y' !in w) && w.all { it in 'a'..'z' } &&
            bare(w) == w && !(last && starts(w))
        ) {
            // Only the consonants, as a text typed fast has them: "hrt", "drgn", "blln" or "bln".
            // Some list has many such as the short name of something ("hrt" is a treatment,
            // "llm" a degree): that is kept, and comes after.
            for (v in byBare[w] ?: emptyList()) mend(v, BARE, alts)
        }
        known = known || real
        if (w.length >= 2) {
            // A word still being typed that is no word yet: one it is most of is likelier than
            // one it would be a slip for ("rocke" is the rocket, not a rock misspelt).
            val nearly = last && !known && !plain && w.length >= 4
            for ((id, v) in vocab.withIndex()) {
                if (v[0] != w[0]) continue
                val has = alts[id]
                if (v.startsWith(w)) {
                    if (nearly && v.length - w.length <= NEARLY_LEFT) {
                        if ((has ?: 0) < NEARLY) alts[id] = NEARLY
                    } else if (has == null) {
                        alts[id] = when {
                            w.length >= 4 && v.length - w.length <= 3 -> ROOT
                            last -> PREFIX
                            else -> PREFIX_INNER
                        }
                    }
                } else if (has == null && w.length >= 4) {
                    val c = commonPrefix(w, v)
                    // A word the dictionary explains is less likely another word's form:
                    // a "sweater" is clothing before it is "sweat" with another ending.
                    if (c >= 4 && w.length - c <= 3 && v.length - c <= 3) alts[id] = if (real && !plain) ROOT_REAL else ROOT
                }
            }
        }
        return Alternatives(alts, known, small).also { cache[cacheKey] = it }
    }

    /**
     * The query as terms to look for; also splits "icecream" and joins "sun glasses". The
     * words of small talk that were left out are added to [leftOut].
     */
    private fun terms(
        words: List<String>,
        leftOut: MutableSet<String>? = null,
        idle: MutableSet<String>? = null,
    ): List<Term> {
        val useful = useful(words)
        val out = ArrayList<Term>()
        val typed = ArrayList<String>() // the word as typed that each term came from
        for ((n, w) in useful.withIndex()) {
            val found = alternatives(w, n == useful.size - 1)
            // Not while it is the start of a word the dictionary has: "carpen" is not "car pen".
            if (!found.known && w.length >= 5 && found.alts.values.none { it >= TYPO2 } && !begins(w)) {
                var split: Pair<String, String>? = null
                for (k in 2 until w.length - 1) {
                    val a = w.substring(0, k)
                    val b = w.substring(k)
                    if (a !in vocabId || b !in vocabId) continue
                    val now = split
                    if (now == null || abs(a.length - b.length) < abs(now.first.length - now.second.length)) split = a to b
                }
                if (split != null) {
                    out += Term(split.first, HashMap(alternatives(split.first, true).alts))
                    out += Term(split.second, HashMap(alternatives(split.second, true).alts))
                    typed += w
                    typed += w
                    continue
                }
            }
            out += Term(w, HashMap(found.alts), found.small)
            typed += w
        }
        for (k in 0 until out.size - 1) {
            // Not across "not": "trying not to laugh" is not the saying "not laughing".
            if (out[k].word == "not" || out[k].word in BEGUN_AS) continue
            val joined = alternatives(out[k].word + out[k + 1].word, true)
            if (!joined.known) continue
            for ((v, q) in joined.alts) {
                if (q < STRONG) continue
                for (t in listOf(out[k], out[k + 1])) if (q > (t.alts[v] ?: 0)) t.alts[v] = q
            }
        }
        // "first aid", "snake eyes", "moby dick": a phrase the dictionary knows says more than
        // its words do. The longest phrases are taken first, each word going to one at most.
        val found = ArrayList<Phrase>()
        for (i in 0 until words.size - 1) {
            for (n in minOf(PHRASE_WORDS, words.size - i) downTo 2) {
                val (entry, scale) = knownPhrase(words.subList(i, i + n), i + n == words.size) ?: continue
                found += Phrase(i, n, entry, scale)
                break
            }
        }
        found.sortWith(compareBy({ -it.size }, { it.at }))
        val taken = BooleanArray(words.size)
        val spoken = HashSet<String>() // every word of the small talk, the filler ones too
        val claimed = HashSet<String>() // the words of sayings that mean something: the "x" of "x eyes"
        val doubted = HashSet<String>() // the words of doubt said last that is an image as well
        for (f in found) {
            val places = f.at until f.at + f.size
            if (places.any { taken[it] }) continue
            for (k in places) taken[k] = true
            val span = words.subList(f.at, f.at + f.size)
            val images = f.entry.getOrNull(IMAGES) ?: emptyList()
            val alts = HashMap<Int, Int>()
            if (images.firstOrNull() == OPPOSITE) {
                // "not awake": whatever "asleep" means, as if that had been typed.
                for (other in f.entry[0]) for ((v, q) in alternatives(other, false).alts) {
                    val fit = q * f.scale / 100
                    if (fit > (alts[v] ?: 0)) alts[v] = fit
                }
            } else {
                addRelated(f.entry, PHRASE, f.scale, alts)
            }
            // A saying that means certain images: those fit each of its words fully, and
            // images that only fit the words as they stand fit them less.
            val means = images.any { it != SMALL_TALK && it != LAST_TALK && it != OPPOSITE }
            // Doubt said last ("cat with a hat i forget") is about the search. If it is an
            // image too (the forgetful face), it counts a little, as a word of position does:
            // "cat arms out dont know" is still the shrug. Anywhere else it is the
            // description: "cat i forgot my keys".
            val saidLast = images.firstOrNull() == LAST_TALK &&
                (f.at + f.size until words.size).all { words[it] in FILLER }
            val doubt = saidLast && means
            val talk = images.firstOrNull() == SMALL_TALK || saidLast && !means
            if (talk) spoken += span else claimed += span
            if (doubt) doubted += span
            // "not awake", "doesnt care": what its words mean on their own is what is not meant.
            val denied = alts.isNotEmpty() &&
                (span[0] == "not" || span[0] in BEGUN_AS || (span[0] in SPELT && span[1] == "not"))
            val inSpan = out.indices.filter { typed[it] in span }
            if (means && !denied && inSpan.isNotEmpty() && inSpan.all { out[it].word in WEAK }) {
                // A saying of position words only ("on top of something", "around it"): they
                // are what is described here, so the saying counts as any other word does.
                val key = span.joinToString("_")
                val merged = HashMap<Int, Int>()
                for (k in inSpan) for ((v, q) in out[k].alts) {
                    val fit = q * LITERAL / 100
                    if (fit > (merged[v] ?: 0)) merged[v] = fit
                }
                for ((v, q) in alts) if (q > (merged[v] ?: 0)) merged[v] = q
                out[inSpan[0]] = Term(key, merged, talk)
                typed[inSpan[0]] = key
                for (k in inSpan.drop(1).asReversed()) {
                    out.removeAt(k)
                    typed.removeAt(k)
                }
                continue
            }
            var used = false
            for ((k, t) in out.withIndex()) {
                if (typed[k] !in span) continue
                used = true
                t.small = talk
                // The cat of a saying is still a cat: "cat nap" is a cat asleep, and an image
                // with no cat in it is not all of "cat sleeping on a pizza". Only the images
                // a saying names fit the word as a cat does.
                val own = t.word in CATS
                if (denied) {
                    t.alts.clear()
                } else if (means && !own) {
                    for (e in t.alts.entries) e.setValue(e.value * LITERAL / 100)
                }
                for ((v, q) in alts) if (q > (t.alts[v] ?: 0) && (!own || vocab[v].startsWith(IMAGE_MARK))) t.alts[v] = q
            }
            if (means && !used) { // "as if": no word of it counts on its own
                val key = span.joinToString("_")
                out += Term(key, alts, talk)
                typed += key
                if (doubt) doubted += key
            }
        }
        // How much of a thing there is says little beside the thing: "full of rage" is the
        // rage, "covered in hearts" the hearts and "a pair of sunglasses" the sunglasses,
        // before whatever else is full, covered or a pair.
        val much = HashSet<String>()
        for (n in 0 until words.size - 2) {
            if (words[n] !in claimed && MUCH[words[n]]?.contains(words[n + 1]) == true) much += words[n]
        }
        if (much.isNotEmpty() && out.any { !it.small && it.word !in CATS && it.word !in WEAK && it.word !in much }) {
            for (t in out) if (t.word in much) t.slight = true
        }
        // Between two names, a word for the mixing says nothing more: "cat x dog" is cat + dog.
        // So does a word that says the two are one thing: "cat that looks like a rock".
        if (leftOut != null) {
            for ((n, w) in words.withIndex()) {
                if (w in MIXING && w !in claimed || w in SAME || standsIn(words, n)) leftOut += w
            }
        }
        // The little words that no saying has say no more than "with" does: "cat holding a
        // crown", "cat on a cloud" and "cat crown or something" name both halves of an image.
        if (idle != null) for (w in words) if (w in FILLER && w !in claimed) idle += w
        // "The ghost one", "the one with a hat", "those heart ones": the word stands for the
        // image and says nothing about it. Before what it counts ("one eye", "one big tooth")
        // it is the number.
        for ((k, t) in out.withIndex()) {
            val o = typed[k]
            if (o != "one" && o != "ones" || o in claimed || o in spoken) continue
            val talk = out.indices.filter { out[it].small }.map { typed[it] }.toSet() + spoken
            val at = words.indices.filter { words[it] == o }
            if (at.isNotEmpty() && at.all { n ->
                    o == "ones" || n == words.size - 1 ||
                        words[n + 1].let { it in FILLER || it in WEAK || it in CATS || it in talk }
                }
            ) {
                t.small = true
            }
        }
        // A little word while it is being typed says nothing yet: "happy cat wit" is on the
        // way to "happy cat with a bow", and what "happy cat" found is still what is meant.
        // Nor does the first letter of the next word: "happy cat w". A letter that is in no
        // image is no more than "cat" even when nothing else is said: "cat b".
        val last = words.lastOrNull()
        if (last != null && !taken[words.size - 1]) {
            if (last in BEGINS_LITTLE) {
                for ((k, t) in out.withIndex()) if (typed[k] == last) t.small = true
            } else if (words.size > 1 && last.length == 1 && last[0] in 'a'..'z') {
                for (k in out.indices.reversed()) {
                    if (typed[k] != last) continue
                    out[k].small = true
                    if (out[k].alts.isEmpty()) {
                        out.removeAt(k)
                        typed.removeAt(k)
                        leftOut?.add(last)
                    }
                }
            }
        }
        // Small talk ("right now", "i think") is left out when something else in the search
        // describes the image; alone, it means what it always did.
        val described = out.indices.any { k ->
            !out[k].small && out[k].word !in CATS && out[k].word !in WEAK && typed[k] !in doubted
        }
        if (described) {
            if (leftOut != null) {
                leftOut += spoken
                leftOut += doubted
                for ((k, t) in out.withIndex()) if (t.small) leftOut += typed[k]
            }
            for ((k, t) in out.withIndex()) if (typed[k] in doubted) t.slight = true
            out.removeAll { it.small }
        }
        return out
    }

    private class Phrase(val at: Int, val size: Int, val entry: List<List<String>>, val scale: Int)

    private class Unwanted(val wanted: List<String>, val groups: List<List<String>>)

    /**
     * Where a description turns to what the image is not: "hat not cowboy or party" wants a
     * hat that is neither a cowboy's nor a party one. Null if it never does. A saying is left
     * alone: "sorry not sorry", "no way", and "not happy" when nothing is described before it.
     */
    private fun unwanted(words: List<String>): Unwanted? {
        val text = " " + words.joinToString(" ") + " "
        for (n in 1 until words.size - 1) {
            val w = words[n]
            if ((w !in NOTS && w != "no" && (w to words[n + 1]) !in NOT_PAIRS) || words[n + 1] in NOT_APART) continue
            // Part of a saying or a name that began before it: "sorry not sorry", "see no evil".
            if ((maxOf(0, n - PHRASE_WORDS + 1) until n).any { i ->
                    (n - i + 1..minOf(PHRASE_WORDS, words.size - i)).any {
                        knownPhrase(words.subList(i, i + it), i + it == words.size) != null
                    }
                }
            ) {
                continue
            }
            if (ownPhrases.any { " $w " in it && it in text }) continue
            val starts = (2..minOf(PHRASE_WORDS, words.size - n)).any {
                knownPhrase(words.subList(n, n + it), n + it == words.size) != null
            }
            val described = terms(words.subList(0, n)).any { !it.small && it.word !in CATS && it.word !in WEAK }
            if (starts && (w == "no" || !described)) continue // a saying: "no way", "cat not happy"
            if (w == "no" && !described) continue // "cat with no face": the one that has none, not all the others
            val wanted = ArrayList(words.subList(0, n))
            val groups = ArrayList<List<String>>()
            var group = ArrayList<String>()
            var not = true
            for (x in words.subList(n + 1, words.size)) {
                if (x in NOTS || x == "no" || x == "but" || (not && x in NOT_BREAKS)) {
                    not = x != "but" // "not smiling but angry": angry is wanted again
                    if (group.isNotEmpty()) groups += group
                    group = ArrayList()
                } else if (not) {
                    group += x
                } else {
                    wanted += x
                }
            }
            if (group.isNotEmpty()) groups += group
            groups.removeAll { g -> g.all { it in FILLER } }
            if (groups.isEmpty()) continue
            if (!described && wanted.none { it in CATS }) wanted.add(0, "cat")
            return Unwanted(wanted, groups)
        }
        return null
    }

    /**
     * Sends the images that are what was not wanted to the end, the surer the further. False,
     * and [best] is as it was, if the words give nothing to go by.
     */
    private fun markDown(best: IntArray, groups: List<List<String>>): Boolean {
        val worst = IntArray(best.size)
        val spare = BooleanArray(names.size) // named for lacking it: the one that was meant
        var told = false
        for (g in groups) {
            val terms = terms(g).filter { it.word !in CATS }
            if (terms.isEmpty()) continue
            // Words that mean the same count ("not crying" is not sobbing either), unless that
            // takes in too many images: "not gold" is then not every yellow cat, and "without a
            // face" says too little to go by.
            var fit: IntArray? = null
            for (least in intArrayOf(UNWANTED, STEM)) {
                val found = fitsAll(terms, least)
                if (captionRows.count { found[it] >= UNWANTED } * 100 <= captionRows.size * UNWANTED_MOST) {
                    fit = found
                    break
                }
            }
            if (fit == null) continue
            told = true
            for (i in worst.indices) worst[i] = maxOf(worst[i], fit[i])
            val said = g.filter { it !in FILLER }
            for (e in names.indices) if (lacks[e].containsAll(said)) spare[e] = true
        }
        if (!told) return false
        for (i in best.indices) {
            if (best[i] == 0) continue
            if (spare[left[i]] || spare[right[i]]) {
                best[i] += ALL
            } else if (worst[i] >= UNWANTED) {
                best[i] = maxOf(1, best[i] * (100 - worst[i]) / 100)
            }
        }
        return true
    }

    /** How well each image fits every one of [terms], 0 to 100, going by words at least [least] sure. */
    private fun fitsAll(terms: List<Term>, least: Int): IntArray {
        val fit = IntArray(left.size) { 100 }
        for (t in terms) {
            val (e, c) = termScores(t.alts, least)
            val one = IntArray(left.size) { maxOf(e[left[it]], e[right[it]]) }
            for (k in captionRows.indices) one[captionRows[k]] = maxOf(one[captionRows[k]], c[k])
            for (i in fit.indices) fit[i] = minOf(fit[i], one[i])
        }
        return fit
    }

    /**
     * The dictionary entry for a run of words, allowing other endings on the first and last.
     * With [typing], the last word may be unfinished: the saying is then the one it begins,
     * so that "cant wai" already shows what "cant wait" will.
     */
    private fun knownPhrase(span: List<String>, typing: Boolean = false): Pair<List<List<String>>, Int>? {
        // "does not care" is "doesnt care".
        val joined = if (span.size > 2 && span[1] == "not") SPELT[span[0]] else null
        if (joined != null) knownPhrase(listOf(joined) + span.subList(2, span.size), typing)?.let { return it }
        val middle = span.subList(1, span.size - 1)
        // "isnt happy", "never smiling": the saying is listed as "not happy", "not smiling".
        val firsts = endings(span.first()) + (BEGUN_AS[span.first()] ?: emptyList()).map { it to 100 }
        for ((a, qa) in firsts) for ((b, qb) in endings(span.last())) {
            val entry = relatedTo((listOf(a) + middle + b).joinToString("_")) ?: continue
            return entry to minOf(qa, qb)
        }
        // Not when it is two words and the last is a word already: "red car" is not "red card"
        // unfinished. After "not" it may be: "not coo" is on the way to "not cool".
        val done = span.size == 2 && span[0] != "not" && span[0] !in BEGUN_AS && whole(span[1])
        if (typing && !done && span.last().length >= COMPLETE_FROM) {
            for ((a, qa) in firsts) {
                val at = completed((listOf(a) + span.subList(1, span.size)).joinToString("_"), COMPLETE_MOST)
                if (at >= 0) return tiers(at) to qa * COMPLETE / 100
            }
        }
        return null
    }

    /**
     * True for a word that the index or the dictionary has just as it is typed. One that only
     * the word vectors have may be anything: "wai" is no word.
     */
    private fun whole(w: String): Boolean {
        if (w in lexiconSet) return true
        val entry = relatedTo(w) ?: return false
        return entry.take(4).any { it.isNotEmpty() } || !entry.getOrNull(IMAGES).isNullOrEmpty()
    }

    /** A word, then the words it may be a form of: "blowing" -> blowing, blow, blowe. */
    private fun endings(w: String): List<Pair<String, Int>> = listOf(w to 100) +
        keysOf(w).entries.filter { it.key != w && it.value >= STEM }
            .sortedWith(compareBy({ -it.value }, { it.key })).map { it.key to it.value }

    /** How well each emoji fits a term (0 to 80), and how well each description does (0 to 100). */
    private fun termScores(alts: Map<Int, Int>, least: Int = 0): Pair<IntArray, IntArray> {
        val e = IntArray(names.size)
        val c = IntArray(captionRows.size)
        for ((v, q) in alts) {
            if (q < least) continue
            val ep = emojiPost[v]
            for (n in ep.indices step 2) e[ep[n]] = maxOf(e[ep[n]], ep[n + 1] * q / 100)
            val cp = captionPost[v]
            for (n in cp.indices step 2) c[cp[n]] = maxOf(c[cp[n]], cp[n + 1] * q / 100)
        }
        return e to c
    }

    /** Rare words say more about which picture is meant than common ones. */
    private fun weight(term: Term): Int {
        if (term.word in WEAK) return 1
        val least = if (term.alts.values.any { it >= STRONG }) STRONG else 0
        val (e, c) = termScores(term.alts, least)
        var found = c.count { it > 0 }
        for (i in e.indices) if (e[i] > 0) found += uses[i]
        val ratio = size / maxOf(found, 1)
        return WEIGHT_BASE + 32 - Integer.numberOfLeadingZeros(ratio)
    }

    // ---- scoring ----------------------------------------------------------------------------

    /** "cat + fire": the images made of an emoji that [a] names and one that [b] names go first. */
    private fun scorePair(a: List<String>, b: List<String>, best: IntArray) {
        val sa = phraseScores(a)
        val sb = phraseScores(b)
        for (i in best.indices) {
            val l = left[i]
            val r = right[i]
            var pair = 0
            if (sa[l] >= SIDE_NAMES && sb[r] >= SIDE_NAMES) pair = sa[l] + sb[r]
            if (sa[r] >= SIDE_NAMES && sb[l] >= SIDE_NAMES) pair = maxOf(pair, sa[r] + sb[l])
            if (pair > 0) best[i] = PAIR_FIRST + pair
        }
    }

    /** How well each emoji, on its own, matches a whole phrase; 0 means it doesn't. */
    private fun phraseScores(words: List<String>): IntArray {
        val phrase = words.joinToString(" ")
        val useful = useful(words)
        val per = terms(words).map { termScores(it.alts).first }
        return IntArray(names.size) { i ->
            if (nameKey[i] == useful) return@IntArray SIDE_NAMES + 80
            var total = 0
            for (e in per) {
                if (e[i] == 0) {
                    total = 0
                    break
                }
                total += e[i]
            }
            val score = total / per.size
            if (phrase in phrases[i]) maxOf(score, SIDE_NAMES) else score
        }
    }

    /**
     * A search that says "cat" is for an image with a cat in it: one without counts for less,
     * however well it fits the other words. (Not the lion, nor the paw prints, which the word
     * "cat" also finds.) Nor does a cat that fits nothing else that was said come before an
     * image of what was said: "cat marriage" has no cat with a ring to show. [alone] is what
     * the word "cat" alone gives each described image.
     */
    private fun catsFirst(best: IntArray, alone: IntArray) {
        val fits = BooleanArray(best.size)
        for (k in captionRows.indices) {
            val i = captionRows[k]
            fits[i] = (isCat[left[i]] || isCat[right[i]]) && best[i] > alone[k]
        }
        for (i in best.indices) if (!fits[i]) best[i] = best[i] * NO_CAT / 100
    }

    /**
     * Each term counts in proportion to its weight, up to 1000 in all. On top: [ALL] when
     * every term fits, and less of it the less surely the worst of them does (a loose
     * association with each word is not the image that has them all); [CAPTION] when the
     * image's own description has them all, [ADJACENT]
     * when two neighbouring query words are neighbours in the description ("blue hat").
     * Gives back what the word "cat" alone gives each described image, for [catsFirst], or
     * null if the words do not say "cat".
     */
    private fun scoreDescription(words: List<String>, best: IntArray): IntArray? {
        val useful = useful(words)
        val leftOut = HashSet<String>()
        val idle = HashSet<String>()
        val terms = terms(words, leftOut, idle)
        val scores = terms.map { termScores(it.alts) }
        // "Cat dressed as a martian": how the cat came to be the thing says little when the
        // thing is said too, so the alien comes before every cat in a costume.
        val asIf = asIf(words)
        val told = terms.any {
            !it.small && !it.slight && it.word !in CATS && it.word !in WEAK && it.word !in asIf && it.word !in AS_IF_GLUE
        }
        val faint = if (told) asIf else emptySet()
        val weights = IntArray(terms.size) { if (terms[it].slight || terms[it].word in faint) 1 else weight(terms[it]) }
        val total = weights.sum()
        // Words like "on" and "behind" help the order but an image need not have them, and
        // nor need it have a colour, which is easily misremembered, or a size or the like.
        val loose = BooleanArray(terms.size) {
            terms[it].slight || terms[it].word.let { w -> w in WEAK || w in HUES || w in VAGUE || w in faint }
        }
        val need = loose.count { !it }.let { if (it == 0) terms.size else it }
        val counted = BooleanArray(terms.size) { !loose[it] || need == terms.size }
        said = terms.indices.filter { counted[it] && weights[it] > 1 && terms[it].word !in CATS }
            .map { Said(weights[it], scores[it].first, scores[it].second) }
        saidCat = words.any { it in CATS }
        // The whole query names one emoji, e.g. "four leaf clover". A name misspelt is still
        // the name: "eyws" is the eyes emoji, as "eyes" is.
        val phrase = words.joinToString(" ")
        val slips = mended(useful)
        val whole = IntArray(names.size) {
            val key = nameKey[it]
            var off = if (slips.isEmpty() || key.size != useful.size) -1 else 0
            for (n in key.indices) {
                if (off < 0 || key[n] == useful[n]) continue
                val q = slips[n]?.get(key[n])
                off = if (q == null) -1 else off + (100 - q) / 10
            }
            when {
                key == useful -> WHOLE_NAME
                off >= 0 -> WHOLE_NAME - off
                useful.size > 1 && phrase in phrases[it] -> WHOLE_PHRASE
                else -> 0
            }
        }

        for (i in best.indices) {
            val l = left[i]
            val r = right[i]
            var sum = 0
            var matched = 0
            var least = ALL_SURE // the worst fit of any counted word
            var usesLeft = false
            var usesRight = false
            for (t in terms.indices) {
                val e = scores[t].first
                val a = e[l]
                val b = e[r]
                if (a == 0 && b == 0) continue
                sum += maxOf(a, b) * weights[t]
                if (counted[t]) {
                    matched++
                    least = minOf(least, maxOf(a, b))
                }
                if (a >= b) usesLeft = true
                if (b >= a) usesRight = true
            }
            var score = sum * 10 / total
            if (matched == need) {
                // Prefer pictures where both halves are part of the description.
                score += ALL * least / ALL_SURE + if (usesLeft && usesRight && l != r) BOTH else 0
            }
            best[i] = maxOf(score, whole[l], whole[r])
        }

        val adjacent = IntArray(captionRows.size)
        if (terms.size > 1) {
            val sure = terms.map { t -> t.alts.filterValues { it >= ADJACENT_MIN }.keys }
            for (t in 0 until terms.size - 1) {
                val first = sure[t]
                val second = sure[t + 1]
                for (k in adjacent.indices) {
                    if (adjacent[k] < ADJACENT_MAX && captionPairs[k].any { pair ->
                            val x = (pair ushr 32).toInt()
                            val y = pair.toInt()
                            (x in first && y in second) || (x in second && y in first)
                        }
                    ) {
                        adjacent[k]++
                    }
                }
            }
        }
        val alone = IntArray(captionRows.size)
        for (k in captionRows.indices) {
            val i = captionRows[k]
            var sum = 0
            var cat = 0
            var matched = 0
            var least = ALL_SURE
            var inCaption = 0
            for (t in terms.indices) {
                val c = scores[t].second[k]
                val s = maxOf(c, scores[t].first[left[i]], scores[t].first[right[i]])
                if (s == 0) continue
                sum += s * weights[t]
                if (terms[t].word in CATS) cat += s * weights[t]
                if (!counted[t]) continue
                matched++
                least = minOf(least, s)
                if (c > 0) inCaption++
            }
            var score = sum * 10 / total + adjacent[k] * ADJACENT
            if (matched == need) score += ALL * least / ALL_SURE + if (inCaption == need) CAPTION else 0
            best[i] = maxOf(best[i], score)
            alone[k] = cat * 10 / total
        }

        // The query is the names of both halves of an image and nothing more: "cat with a
        // crown" is cat + crown, but "cat on the house" is not cat + house.
        val said = words.filter { it !in GLUE }.toSet()
        val rest = said.filter { it !in leftOut } // small talk may be there too: "cat crown i think"
        val part = BooleanArray(names.size) { nameWords[it].isNotEmpty() && said.containsAll(nameWords[it]) }
        // A word for mixing with one name only is a word like any other: "cat half".
        val mixed = said.any { it in MIXING && it in leftOut }
        for (i in best.indices) {
            val l = left[i]
            val r = right[i]
            if (mixed && l == r) continue
            if (part[l] && part[r] && rest.all { it in idle || it in nameWords[l] || it in nameWords[r] }) {
                best[i] = maxOf(best[i], WHOLE_PAIR)
            }
        }
        if (asIf.isNotEmpty()) {
            // "cat dressed as a ghost" is cat + ghost, whether or not it looks dressed up. A
            // name may have a little word of its own: "face in clouds".
            val around = rest.filter { it !in asIf }.toSet()
            val thing = around.filter { it !in AS_IF_GLUE && it !in idle }.toSet()
            val part3 = BooleanArray(names.size) { e -> around.containsAll(nameWords[e]) && nameWords[e].any { it in thing } }
            for (i in best.indices) {
                val l = left[i]
                val r = right[i]
                if (l != r && part3[l] && part3[r] && thing.all { it in nameWords[l] || it in nameWords[r] }) {
                    best[i] = maxOf(best[i], WHOLE_PAIR)
                }
            }
        }
        val catAlone = if (terms.any { it.word in CATS && it.alts.isNotEmpty() }) alone else null
        // A name misspelt is still the name: "cat eyws" is cat + eyes, before every image that
        // has eyes.
        val wrong = slips.mapKeys { useful[it.key] }
        if (wrong.isEmpty() || !rest.containsAll(wrong.keys)) return catAlone
        val allowed = said - wrong.keys + wrong.values.flatMap { it.keys }
        val exact = rest.filter { it !in wrong && it !in idle }
        val part2 = BooleanArray(names.size) { nameWords[it].isNotEmpty() && allowed.containsAll(nameWords[it]) }
        for (i in best.indices) {
            val l = left[i]
            val r = right[i]
            if (!part2[l] || !part2[r] || mixed && l == r) continue
            if (!exact.all { it in nameWords[l] || it in nameWords[r] }) continue
            var off = 0
            for (meant in wrong.values) { // each misspelt word as the likeliest word of the two names
                val q = meant.maxOfOrNull { (v, sure) -> if (v in nameWords[l] || v in nameWords[r]) sure else 0 } ?: 0
                off = if (q == 0 || off < 0) -1 else off + (100 - q) / 10
            }
            if (off >= 0) best[i] = maxOf(best[i], WHOLE_PAIR - off)
        }
        return catAlone
    }

    /**
     * The words of [useful] that are no words, or one of several: where each stands, with the
     * words of the index it may have been and how sure each is ("eyws" may be "eyes"). Empty
     * if there is none, or the last is how a word of the index begins.
     */
    private fun mended(useful: List<String>): Map<Int, Map<String, Int>> {
        val out = HashMap<Int, Map<String, Int>>()
        for (n in useful.indices) {
            val w = useful[n]
            val last = n == useful.size - 1
            if (EITHER in w) { // one of several words ("ba g" is "bag" or "bang"): each as if it had been typed
                out[n] = w.split(EITHER).filter { it in lexiconSet }.associateWith { 100 }
                continue
            }
            val found = alternatives(w, last)
            if (found.known) continue
            if (last && starts(w)) return emptyMap() // it may still be being typed: "smil"
            val meant = HashMap<String, Int>()
            for ((id, q) in found.alts) if (q >= MENDED && vocab[id] in lexiconSet) meant[vocab[id]] = q
            out[n] = meant
        }
        return out
    }

    /**
     * A little word misspelt is the little word: "cat wiht a hat" is "cat with a hat", and
     * "wiht" is not a white cat or one that waits. Not the last word, which may still be being
     * typed and which no little word is; not a word that some list has; and where the slip is
     * one that many words are away from each other, not a word that may as well be one of
     * the index ("wih" may be "win").
     */
    private fun little(ws: List<String>): List<String> = ws.mapIndexed { n, w ->
        if (n == ws.size - 1 || w.length < 3 || w in FILLER || !w.all { it in 'a'..'z' }) return@mapIndexed w
        // Between other words: "with" with a letter left out, before it is "what the hell".
        if (w == "wth" && n > 0) return@mapIndexed "with"
        val (f, sure) = littleSlip(w) ?: return@mapIndexed w
        val found = alternatives(w, false)
        if (!found.known && (sure || (found.alts.values.maxOrNull() ?: 0) < LITTLE_UNLESS)) f else w
    }

    /**
     * The word most searches have, with a slip of the finger in it: "cst sad", "cta with a
     * hat". Not when the search says cat as it is; not a word some image has ("car", "fat"),
     * but for "ca", which is how "cat" begins; another real word only where "cat" mostly is,
     * first ("act", "vat"), and not in a saying ("act up"); and not a last word that may be
     * the start of one ("caf").
     */
    private fun catMeant(ws: List<String>, said: List<String>): List<String> {
        if (said.any { it in CATS }) return ws
        for ((n, w) in ws.withIndex()) {
            if (w !in CAT_SLIPS || w in FILLER) continue
            val real = standing(w, false)
            if ((real == 2 && w != "ca") || (real > 0 && n > 0) || (n == ws.size - 1 && starts(w))) continue
            var saying = false
            for (i in maxOf(n - 2, 0)..n) {
                for (j in maxOf(i + 2, n + 1)..minOf(i + 3, ws.size)) {
                    if (knownPhrase(ws.subList(i, j), j == ws.size) != null) saying = true
                }
            }
            if (!saying) return ws.subList(0, n) + "cat" + ws.subList(n + 1, ws.size)
        }
        return ws
    }

    companion object {
        // How sure a match is, out of 100.
        private const val STEM = 90 // another ending of the same word: "smiles" for "smile"
        private const val LOOSE = 75 // "sleepy" for "sleep"
        private const val SYNONYM = 60 // same group in synonyms.txt
        // related.txt: means the same, a kind of, looser, in its definition; nearby.txt: goes with;
        // sayings.txt: the images a saying means.
        private val RELATED = intArrayOf(55, 45, 30, 22, 30, 100)
        // ... for a word the index already has: less than any image that has the word itself
        private val RELATED_KNOWN = intArrayOf(38, 30, 0, 0, 0, 100)
        private val PHRASE = intArrayOf(60, 45, 30, 22, 0, 100) // ... for a phrase, which has fewer meanings
        private const val LITERAL = 60 // scales the plain meaning of words typed as a saying
        private const val NO_CAT = 50 // in a search that says "cat": scales all but the cats that fit more of it
        private const val SCREEN = 10 // the images seen without scrolling
        private const val CAT_TOO = 3 // images shown for "cat" in place of a first word that may be a slip of it
        private const val CAT_TOO_AT = 3 // ... after this many for the word as it is
        private const val COVERED = 60 // how well one of them must fit a thing said for it to be there
        private const val COVER_SURE = 80 // how well an image further down must fit it to be moved up
        private const val COVER_AT = 3 // the place it is moved up to
        private const val COVER_MOST = 2 // how many are moved up at most
        private const val IMAGE_MARK = '0' // begins the word that stands for one image in a saying
        private const val CACHE_MOST = 400 // typed words kept with what they may stand for, about 10 KB each
        private const val IMAGES = 5 // the part of a dictionary line with the images a saying names
        private const val SAME_SOUND = 6 // the part with the words that are said just like the word (homophones.txt)
        private const val HEARD = 55 // such a word, "flu" for "flew", when nothing else is known of the word typed
        private const val HEARD_KNOWN = 22 // ... when it means something itself: after all that it means
        private const val NEXT = 90 // how well each of those fits, as a percentage of the one before
        private const val SMALL_TALK = "-" // in front of the images of a saying that is said about no image
        private const val LAST_TALK = "--" // ... of one that is said about no image when it is said last
        private const val OPPOSITE = "!" // in their place: the saying means what the opposite words listed mean
        private val PLAIN_WORD = listOf("+") // what a common word means the same as, if no list has it
        private const val USUAL_WORD = "*" // leads what a common word means the same as, if a list has it
        private const val SIDE_NAMES = 120 // how well a side of "cat + fire" fits an emoji whose name or keyword it is
        private const val PAIR_FIRST = 50_000 // more than any description scores: such a pair comes before them
        private const val ABOVE_SPACE = "cvbnm" // the keys right above the space bar
        private val MISSED_KEYS = listOf("") + ABOVE_SPACE.map { it.toString() } // what a space in a word may stand for
        private const val EITHER = "|" // between the words that the pieces of one may have been
        private const val DROPPED_MOST = 4 // words that a word with its last letter lost may have been
        private const val UNWANTED = 50 // how well an image must fit what was not wanted to be marked down
        private const val UNWANTED_MOST = 40 // ... unless more than this share of the descriptions do, in percent
        private const val BROAD = 15 // a related word fitting more than this share of the descriptions, in percent, counts for less
        private const val PHRASE_WORDS = 8 // the longest saying looked for; build_index.py allows no longer
        private const val TYPO_REAL = 60 // scales a spelling fix that is less certain
        private const val TYPO1 = 55 // one slip
        private const val TYPO2 = 40 // two slips
        private const val NEXT_KEY = 5 // more for one slip onto the key beside the right one
        private const val BARE = 55 // only the consonants of a word: "hrt"
        private const val SHORT_SLIP = 50 // ... in a word of two or three letters, where only certain slips are mended
        private const val SHORT_TWICE = 55 // a letter twice in a word of three: "saad"
        private const val LITTLE_UNLESS = 50 // a little word misspelt, unless it is this surely another word
        private const val MENDED = 50 // how sure a misspelt name has to be to count as the name
        private const val SOUND_NEAR = 50 // sounds the same and is spelt nearly the same
        private const val SOUND_FAR = 40 // sounds the same
        private const val SOUND_ALMOST = 35 // sounds nearly the same
        private const val SOUND_LONG = 3 // sounds in a word before sounding the same is enough
        private const val SOUND_ALMOST_LONG = 4
        private const val ROOT = 40 // same beginning, a different short ending
        private const val ROOT_REAL = 24 // ... for a word the dictionary explains: after its looser meanings
        private const val PREFIX = 35 // the word being typed starts a longer word
        private const val PREFIX_INNER = 15 // ... but it is not the last word, so it was finished
        private const val NEARLY = 70 // the word being typed, not yet a word, is all but NEARLY_LEFT letters of one
        private const val NEARLY_LEFT = 2
        private const val COMPLETE = 90 // a saying whose last word is still being typed
        private const val COMPLETE_FROM = 2 // ... once it has this many letters
        private const val COMPLETE_MOST = 99 // ... however many are still to come
        private const val COMPLETE_WORD = 80 // a dictionary word still being typed
        private const val COMPLETE_WORD_MOST = 3 // ... with at most this many letters to come

        // How much a word says about an image, by where it was found.
        private const val NAME = 80
        private const val KEYWORD = 60
        private const val SEEN = 100
        private const val EXTRA = 70
        private const val ASSOCIATED = 50
        private const val GROUP = 40

        private const val ALL = 300
        private const val ALL_SURE = 40 // a word fits at least this well for the image to have it surely
        private const val BOTH = 50
        private const val CAPTION = 100
        private const val ADJACENT = 40
        private const val ADJACENT_MAX = 2
        private const val ADJACENT_MIN = 50
        private const val WHOLE_PAIR = 1600 // more than any description can score
        private const val WHOLE_NAME = 1300
        private const val WHOLE_PHRASE = 1250
        private const val WEIGHT_BASE = 2
        private const val STRONG = 60

        private const val NEWLINE: Byte = 10
        private const val COLON: Byte = 58
        private const val UNDERSCORE: Byte = 95
        private const val SEMICOLON: Byte = 59
        private const val OPPOSITE_MARK: Byte = 33 // "!", see OPPOSITE
        private const val UNNAMED = 1000 // how much later a completion comes that no saying names images for
        private const val VOWELS = "aeiou"
        private val SEPARATORS = Regex("[^a-z0-9]+")
        private val STRETCH = Regex("([a-z])\\1{2,}") // a letter three or more times over

        /** The keys next to each key. */
        private val BESIDE = mapOf(
            'q' to "wa", 'w' to "qeas", 'e' to "wrsd", 'r' to "etdf", 't' to "ryfg", 'y' to "tugh",
            'u' to "yihj", 'i' to "uojk", 'o' to "ipkl", 'p' to "ol", 'a' to "qwsz", 's' to "awedxz",
            'd' to "serfcx", 'f' to "drtgvc", 'g' to "ftyhbv", 'h' to "gyujnb", 'j' to "huikmn",
            'k' to "jiolm", 'l' to "kop", 'z' to "asx", 'x' to "zsdc", 'c' to "xdfv", 'v' to "cfgb",
            'b' to "vghn", 'n' to "bhjm", 'm' to "njk",
        )

        /** Letters that sound the same at the start of a word. */
        private val SOUNDS = mapOf('k' to "c", 'c' to "ks", 's' to "cz", 'z' to "s", 'j' to "g", 'g' to "j")

        /** True if [b] is [a] with one letter typed on the key beside the right one. */
        private fun oneKeyOff(a: String, b: String): Boolean {
            if (a.length != b.length) return false
            val off = a.indices.filter { a[it] != b[it] }
            return off.size == 1 && b[off[0]] in (BESIDE[a[off[0]]] ?: "")
        }

        /** A word without its vowels, but for the first letter: "heart" is "hrt". */
        private fun bare(w: String): String = w.take(1) + w.drop(1).filter { it !in "aeiou" }

        /** A word with each doubled letter once: "balloon" is "balon". */
        private fun once(w: String): String {
            val out = StringBuilder()
            var j = 0
            while (j < w.length) {
                out.append(w[j])
                j += if (j + 1 < w.length && w[j + 1] == w[j]) 2 else 1
            }
            return out.toString()
        }

        /**
         * The little word that [w] is with one slip of the finger, and whether the slip is one
         * that says so by itself: two letters the wrong way round ("wiht") or a letter twice
         * ("witth"). Else a letter left out ("wih") or the key beside the right one ("wuth"),
         * in a word of four letters or more. Null if it is none.
         */
        private fun littleSlip(w: String): Pair<String, Boolean>? {
            var other: String? = null
            for (f in LITTLE) {
                if (w.length == f.length) {
                    val off = w.indices.filter { w[it] != f[it] }
                    if (off.size == 2 && off[1] == off[0] + 1 && w[off[0]] == f[off[1]] && w[off[1]] == f[off[0]]) {
                        return f to true
                    }
                    if (off.size == 1 && f.length >= 4 && w[off[0]] in (BESIDE[f[off[0]]] ?: "")) other = other ?: f
                } else if (w.length == f.length + 1) {
                    if (f.indices.any { w[it] == w[it + 1] && w.removeRange(it, it + 1) == f }) return f to true
                } else if (w.length == f.length - 1 && f.length >= 4) {
                    if ((1 until f.length).any { f.removeRange(it, it + 1) == w }) other = other ?: f
                }
            }
            return other?.let { it to false }
        }

        /**
         * The words [w] would be if only its start went wrong: a key beside the right one, a
         * letter that sounds the same, the first letter missed or doubled, the first two swapped.
         */
        private fun firstSlips(w: String): List<String> {
            val rest = w.substring(1)
            val out = ArrayList<String>()
            for (c in (BESIDE[w[0]] ?: "") + (SOUNDS[w[0]] ?: "")) out += c + rest
            for (c in 'a'..'z') out += c + w
            out += rest
            out += "" + w[1] + w[0] + w.substring(2)
            if (w[0] == 'f') out += "ph$rest"
            return out
        }

        /**
         * How letters are said. Each "a>b" is applied in turn to "^word$"; what is left is read
         * a letter at a time by [sound]. X is "sh" or "ch", 0 is "th".
         */
        private val SAID = (
            "^kn>^n ^wr>^r ^ps>^s ^pn>^n ^pt>^t ^x>^s ^gh>^g " +
                "mb\$>m\$ mn\$>m\$ gn>n stle>sl stling>sling sten\$>sn\$ bt>t pb>b alk>ak alm>am ocean>oXan soccer>soker " +
                "laugh>laf through>0ru thorough>0ro rough>ruf tough>tuf enough>enuf cough>cof ght>t gh> " +
                "tch>X sch>sk ch>X sh>X ph>f th>0 dg>g ck>k x>ks " +
                "cia>Xa cio>Xo tio>Xo tia>Xa sio>Xo sX>X ce>se ci>si cy>sy"
            ).split(' ').map { it.substringBefore('>') to it.substringAfter('>') }
        private const val SAID_FROM = "bpfvckqgjszdtlmnrX0"
        private const val SAID_AS = "bpffkkkjjssttlmnrX0"

        /**
         * Roughly how a word is said, so that "sercus" and "circus" come out the same: letters
         * that sound alike become one, and vowels and silent letters are left out.
         */
        internal fun sound(w: String): String {
            var s = "^$w\$"
            for ((a, b) in SAID) if (a in s) s = s.replace(a, b)
            val out = StringBuilder()
            var before = ' '
            for (n in 1 until s.length - 1) {
                val at = SAID_FROM.indexOf(s[n])
                var c = if (at >= 0) SAID_AS[at] else ' '
                if (n == 1 && c == ' ') c = if (s[n] in "hwy") s[n] else 'a'
                if (c != before && c != ' ') out.append(c) // a doubled letter is said once
                before = c
            }
            return out.toString()
        }

        private val FILLER = (
            "a an the with and of in on is that its very wearing holding has having made looks " +
                "looking like emoji at to for it his her their this some something thing kind sort " +
                "you your my me i are was be as or by from but so when while who which these those " +
                "there here just really also too than then them they he she we us am do does did " +
                "can could would should will get gets got going being been were have had about im " +
                // said while describing, and about no image: "kinda looked like", "it wore"
                "kinda sorta quite basically literally actually probably looked seems seemed wore " +
                "sticker where " +
                // what the cat has, said as what it shows: "cat showing its teeth", "cat sporting a hat"
                "showing sporting featuring displaying"
            ).split(' ').toSet()

        /**
         * What a little word is typed as on the way ("wi", "wit" for "with"; "holdi" for
         * "holding"), where the image descriptions have a little word beginning so more often
         * than all their other words together, and at least five words beginning so at all.
         * Not what is a word of some image as it stands: "nothing to wear" is about clothes.
         */
        private val BEGINS_LITTLE =
            "hol holdi holdin lik loo looki lookin th wea weari wearin wi wit".split(' ').toSet()

        /**
         * "cat" with one slip of the finger: the key beside the right one, two letters the
         * wrong way round, a letter left out or twice, or the key beside one typed along with it.
         */
        private val CAT_SLIPS = (
            "ca ct act caf cag car cay cqt cst cta cwt czt dat fat vat xat caat caft cagt caqt cart cast catf " +
                "catg catr catt caty cawt cayt cazt ccat cdat cfat cqat csat cvat cwat cxat czat dcat fcat vcat xcat"
            ).split(' ').toSet()

        /** The little words that are left out of a search: a misspelt one is one still. */
        private val LITTLE = FILLER.filter { it.length >= 4 }.sorted() + listOf("the", "and", "you", "its")

        /** Words that begin what the image is not: "hat not cowboy", "smiling without teeth". */
        private val NOTS =
            "not without except minus isnt arent wasnt werent aint doesnt didnt excluding".split(' ').toSet()

        /**
         * ... and pairs of words that do: "other than", "apart from". Not "instead of" or
         * "rather than": "a zipper instead of a mouth" says what the picture looks like.
         */
        private val NOT_PAIRS = setOf("other" to "than", "apart" to "from", "aside" to "from")

        /** Another way of beginning a saying: "isnt happy" is "not happy", "couldnt wait" is "cant wait". */
        private val BEGUN_AS = mapOf(
            "isnt" to listOf("not"), "arent" to listOf("not"), "wasnt" to listOf("not"),
            "werent" to listOf("not"), "aint" to listOf("not"), "never" to listOf("not"),
            "dont" to listOf("doesnt", "didnt", "not"), "doesnt" to listOf("dont", "didnt", "not"),
            "didnt" to listOf("dont", "doesnt", "not"),
            "cant" to listOf("cannot", "couldnt"), "cannot" to listOf("cant", "couldnt"),
            "couldnt" to listOf("cant", "cannot"), "wont" to listOf("wouldnt"), "wouldnt" to listOf("wont"),
        )

        /** ... and in two words: "does not care" is "doesnt care". */
        private val SPELT = mapOf(
            "do" to "dont", "does" to "doesnt", "did" to "didnt", "can" to "cant", "could" to "couldnt",
            "will" to "wont", "would" to "wouldnt",
        )

        /** "not cowboy or party": two things it is not. */
        private val NOT_BREAKS = setOf("or", "nor", "and")

        // What says a thing is missing, before the thing: "no hope", "without hope".
        private val LESS_AFTER = setOf("no", "without", "zero", "lacking")
        private val LESS_SKIP = setOf("a", "an", "any", "the")

        // "-less" words that do not mean being without the thing: "no time" is not "timeless".
        private val LESS_NOT = setOf(
            "time", "price", "count", "number", "tire", "match", "list", "shift", "fruit", "boot", "thank", "doubt",
            "regard", "peer", "art", "care", "self", "pay", "loss", "date", "contact", "nerve", "shit", "thought",
        )

        // The parts of a dictionary line that say what a word means: the same or nearly, the
        // word vectors, images.
        private val LESS_TIERS = intArrayOf(0, 1, 4, IMAGES)
        private val MARKS = setOf("*", "+", "-", "!")

        // Words for how much of a thing there is, or for a measure of it, with the little word
        // that follows them.
        private val MUCH = mapOf(
            "full" to setOf("of"), "filled" to setOf("with"), "covered" to setOf("in", "with", "by"),
            "surrounded" to setOf("by"), "bursting" to setOf("with"), "overflowing" to setOf("with"),
            "brimming" to setOf("with"), "pair" to setOf("of"), "type" to setOf("of"), "pile" to setOf("of"),
            "row" to setOf("of"), "number" to setOf("of"), "stack" to setOf("of"),
        )

        /** "trying not to laugh", "not only smiling": nothing is ruled out. */
        private val NOT_APART = setOf("to", "only", "just")

        /** Words that point at an image: "the one with a hat". */
        private val POINTING = setOf("the", "that", "this", "which")

        /** Words for how many there are of something, and the words for a cat. */
        private val AMOUNT = "lots lot many several multiple loads tons plenty numerous countless".split(' ').toSet()
        private val CATS = "cat cats kitten kittens kitty kitties".split(' ').toSet()

        /** Colours: they count in full, but an image is not marked down for lacking them. */
        private val HUES = "red orange yellow green blue purple pink brown black white grey gray".split(' ').toSet()

        /**
         * Words of size and number, of a look that many things have, and of how a thing struck
         * someone. They are as easily misremembered as a colour, and a description may well
         * not have them: "cat with a big trophy" is the cat with the trophy. They count in
         * full, but an image is not marked down for lacking them.
         */
        private val VAGUE = (
            "big large huge giant gigantic enormous massive humongous colossal oversized small little tiny mini lil teeny itty " +
                "whole real single dark round long shiny bright fat strange odd weird funny crazy cool pretty scary good great nice cute " +
                "lovely adorable fancy silly special new old toy two three four five six couple half " +
                // how the thing is there: "hearts floating around", "tongue sticking out"
                "floating flying hanging sticking"
            ).split(' ').toSet()

        /** Words that may sit between the names of two emojis. */
        private val GLUE = setOf("a", "an", "the", "with", "and")

        // Words for the mixing itself: "cat plus dog", "half cat half dog", "cat frog hybrid".
        private val MIXING = (
            "plus x mixed mix mixing combined combo combination merged fused fusion blended blend " +
                "mashup mashed crossover hybrid meets half part together edition turned turning turns " +
                "into became becomes times collab remix crossed"
            ).split(' ').toSet()

        // Words that say the two are one thing: "cat that looks like a rock", "pizza shaped
        // cat", "cat made of cheese", "frog but its a cat".
        private val SAME = (
            "as like looks looking is its that thing kind sort emoji sticker being version shaped " +
                "shape themed theme style styled but made of"
            ).split(' ').toSet()

        // ... and for the cat made to be the other thing: "cat dressed as a ghost", "cat in a
        // frog costume", "cat pretending to be a dog". They say little beside the thing itself.
        private val AS_IF_AS = setOf("dressed", "disguised") // with "as" or "like" after: "dressed up as a bee"
        private val AS_IF_ALONE = setOf("pretending", "acting", "cosplaying", "cosplay", "imitating")
        private val AS_IF_KIND = setOf("costume", "costumed", "outfit", "suit", "onesie") // after the thing: "bee costume"
        private val AS_IF_GLUE = setOf("as", "like", "to", "be", "in", "wearing")

        // ... but not after a word that only describes the costume: "cute costume", "new outfit".
        private val DESCRIBING = (
            "new cool free nice cute funny scary spooky fancy silly pretty little big tiny small old " +
                "good bad great best weird ugly adorable lovely fun warm cosy cozy matching same full whole " +
                "round square long plain soft furry fluffy fuzzy shiny sparkly puffy padded hooded feathered " +
                "striped spotted colourful colorful bright dark light"
            ).split(' ').toSet()

        /** The words of a search that say the cat is made to be the thing named beside them. */
        private fun asIf(words: List<String>): Set<String> {
            val out = HashSet<String>()
            for ((n, w) in words.withIndex()) {
                if (w in AS_IF_AS) {
                    val k = if (words.getOrNull(n + 1) == "up") n + 2 else n + 1
                    if (words.size > k + 1 && (words[k] == "as" || words[k] == "like")) {
                        out += w
                        if (k == n + 2) out += "up"
                    }
                } else if (w in AS_IF_KIND) {
                    val b = words.getOrNull(n - 1) ?: continue
                    if (b !in FILLER && b !in CATS && b !in HUES && b !in WEAK && b !in DESCRIBING) out += w
                } else if (w in AS_IF_ALONE && words.getOrNull(n + 1) != "up") { // "acting up" is something else
                    out += w
                }
            }
            return out
        }

        /**
         * Position words, and words that say little by themselves ("shaped like a loaf",
         * "saying thank you", "taking a photo"): they count a little, and an image is not
         * marked down for lacking them.
         */
        private val WEAK = (
            "inside into onto under underneath over above behind around beside next near front " +
                "top through out off across along among between below beneath within toward towards " +
                "upon against beyond shaped shape themed theme style styled version " +
                "saying says said taking doing getting feeling feels making seeing coming " +
                // where on the image, or how much of it: "hearts all over", "a star in the corner"
                "everywhere background middle corner side sides bottom left right centre center " +
                "all both close far away"
            ).split(' ').toSet()

        private fun words(s: String) =
            s.lowercase().replace("'", "").replace("\u2019", "").split(SEPARATORS).filter { it.isNotEmpty() }

        /** The words that carry meaning, or all of them if none do. */
        private fun useful(words: List<String>) =
            words.filterIndexed { n, w -> w !in FILLER && !standsIn(words, n) && !ofOthers(words, n) }.distinct()
                .ifEmpty { words.distinct() }

        /** "the one with a hat", "the angry one": "one" stands for the image, it is not a number. */
        private fun standsIn(words: List<String>, n: Int): Boolean {
            if (words[n] != "one" || n == 0) return false
            if (words[n - 1] in POINTING && (n == words.size - 1 || words[n + 1] in FILLER)) return true
            return n == words.size - 1 && n >= 2 && words[n - 1] !in FILLER // at the end, after what it is like
        }

        /** "lots of tears": how many there are of something else says nothing of how many cats. */
        private fun ofOthers(words: List<String>, n: Int): Boolean {
            if (words[n] !in AMOUNT) return false
            for (k in n + 1 until words.size) {
                val w = words[k]
                if (w !in FILLER && w !in AMOUNT) return w !in CATS
            }
            return false
        }

        private fun undouble(s: String) =
            if (s.length > 2 && s[s.length - 1] == s[s.length - 2]) s.dropLast(1) else s

        /** True for a stem like "star" or "hop", whose -ing and -ed forms double the last letter. */
        private fun doubles(s: String): Boolean {
            val n = s.length
            if (n < 3 || s[n - 1] in VOWELS || s[n - 1] in "wxy" || s[n - 2] !in VOWELS || s[n - 3] in VOWELS) return false
            return s.dropLast(2).none { it in VOWELS }
        }

        /**
         * Forms a word may share with its relatives, each with how sure the link is:
         * "smiling" gives smiling and smile, and "smiles" gives smiles and smile, so the two
         * match. Unlike cutting every word down to a stem, "staring" never becomes "star".
         */
        internal fun keys(w: String): Map<String, Int> {
            val out = LinkedHashMap<String, Int>()
            out[w] = 100
            fun add(k: String, q: Int) {
                if (k.length > 1 && q > (out[k] ?: 0)) out[k] = q
            }
            val n = w.length
            if (n > 4 && (w.endsWith("ies") || w.endsWith("ied"))) add(w.dropLast(3) + "y", STEM)
            if (n > 5 && w.endsWith("ing")) {
                val base = w.dropLast(3)
                if (!doubles(base)) { // "staring" is not "star" + ing, which is "starring"
                    add(base, STEM)
                    add(undouble(base), STEM)
                }
                add(base + "e", STEM)
            }
            if (n > 4 && w.endsWith("ed")) {
                val base = w.dropLast(2)
                if (!doubles(base)) {
                    add(base, STEM)
                    add(undouble(base), STEM)
                }
                add(w.dropLast(1), STEM)
            }
            if (n > 4 && w.endsWith("es") && (w[n - 3] in "sxzo" || w.substring(n - 4, n - 2).let { it == "ch" || it == "sh" })) {
                add(w.dropLast(2), STEM)
            }
            if (n > 3 && w.endsWith("s") && !w.endsWith("ss")) add(w.dropLast(1), STEM)
            if (n > 5 && w.endsWith("ily")) {
                add(w.dropLast(3) + "y", LOOSE)
            } else if (n > 5 && w.endsWith("ly")) {
                add(w.dropLast(2), LOOSE)
            }
            if (n > 4 && w.endsWith("y") && w[n - 2] !in VOWELS) {
                add(w.dropLast(1), LOOSE)
                add(undouble(w.dropLast(1)), LOOSE)
                add(w.dropLast(1) + "e", LOOSE)
            }
            for ((k, q) in out.entries.toList()) add(american(k), q)
            return out
        }

        private val OUR = setOf("", "s", "ed", "ing", "ful", "ite", "ites", "y", "less")
        private val ISE = setOf("e", "ed", "es", "ing", "er", "ers", "ation", "ations")

        /** The other spelling of a word that has two: "colour" as "color", "realise" as "realize". */
        internal fun american(w: String): String {
            var at = w.lastIndexOf("our")
            if (at >= 2 && w.substring(at + 3) in OUR) return w.substring(0, at) + "or" + w.substring(at + 3)
            for ((s, z) in listOf("is" to "iz", "ys" to "yz")) {
                at = w.lastIndexOf(s)
                if (at >= 3 && w.substring(at + 2) in ISE) return w.substring(0, at) + z + w.substring(at + 2)
            }
            return w
        }

        /** Edits to turn [a] into [b], counting a swap of neighbours as one; [limit] + 1 if more. */
        internal fun distance(a: String, b: String, limit: Int): Int {
            if (abs(a.length - b.length) > limit) return limit + 1
            var before = IntArray(b.length + 1)
            var prev = IntArray(b.length + 1) { it }
            var cur = IntArray(b.length + 1)
            for (i in 1..a.length) {
                cur[0] = i
                var low = i
                for (j in 1..b.length) {
                    var v = minOf(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + if (a[i - 1] == b[j - 1]) 0 else 1)
                    if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1]) v = minOf(v, before[j - 2] + 1)
                    cur[j] = v
                    low = minOf(low, v)
                }
                if (low > limit) return limit + 1
                val spare = before
                before = prev
                prev = cur
                cur = spare
            }
            return minOf(prev[b.length], limit + 1)
        }

        private fun commonPrefix(a: String, b: String): Int {
            var n = 0
            while (n < a.length && n < b.length && a[n] == b[n]) n++
            return n
        }

        fun load(input: InputStream): EmojiIndex = DataInputStream(input.buffered()).use { d ->
            check(d.readInt() == 0x434B4237) { "Not a catKeyboard index" } // "CKB7"
            val dates = Array(d.readUnsignedShort()) { d.readUTF() }
            val count = d.readUnsignedShort()
            val codes = ArrayList<String>(count)
            val names = ArrayList<String>(count)
            val keywords = ArrayList<List<String>>(count)
            repeat(count) {
                codes += d.readUTF()
                names += d.readUTF()
                keywords += d.readUTF().split('|')
            }
            val n = d.readInt()
            val left = IntArray(n) { d.readUnsignedShort() }
            val right = IntArray(n) { d.readUnsignedShort() }
            val date = IntArray(n) { d.readUnsignedByte() }
            val captionRows = IntArray(d.readInt())
            val captionTexts = ArrayList<String>(captionRows.size)
            for (k in captionRows.indices) {
                captionRows[k] = d.readInt()
                captionTexts += d.readUTF()
            }
            val groups = List(d.readUnsignedShort()) { words(d.readUTF()) }
            val related = ByteArray(d.readInt()).also { d.readFully(it) }
            val alike = Array(captionRows.size) { IntArray(d.readUnsignedByte()) { d.readUnsignedShort() } }
            // One line for each word that no ending gives away: the word, then what it is a
            // form of ("ate eat") and, after a "~", what it is made from ("judgment ~judge").
            val formOf = HashMap<String, List<String>>()
            val madeFrom = HashMap<String, List<String>>()
            for (line in String(ByteArray(d.readInt()).also { d.readFully(it) }, Charsets.US_ASCII).lineSequence()) {
                val parts = line.split(' ')
                val (made, forms) = parts.drop(1).partition { it.startsWith("~") }
                if (forms.isNotEmpty()) formOf[parts[0]] = forms
                if (made.isNotEmpty()) madeFrom[parts[0]] = made.map { it.substring(1) }
            }
            EmojiIndex(
                dates, codes.toTypedArray(), names.toTypedArray(), keywords, left, right, date,
                captionRows, captionTexts, groups, related, alike, formOf, madeFrom,
            )
        }
    }
}
