package com.catkeyboard

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** ios/SearchTests/EmojiIndexTests.swift checks the same cases against the Swift port. */
class EmojiIndexTest {
    private val index = File("src/main/assets/kitchen.bin").inputStream().use { EmojiIndex.load(it) }
    private val cat = "1f431"
    private val fire = "1f525"

    private fun Combo.uses(code: String) = left == code || right == code

    /** Where the cat image made with [other] lands in the results, or -1. */
    private fun place(query: String, other: String) =
        index.search(query).indexOfFirst { it.uses(cat) && it.uses(other) }

    @Test fun singleWordPutsTheExactEmojiFirst() {
        val found = index.search("cat")
        assertTrue(found.size > 50)
        assertTrue(found.take(50).all { it.uses(cat) })
    }

    @Test fun plusRequiresBothInEitherOrder() {
        for (q in listOf("cat + fire", "fire+cat", "cat fire")) {
            val top = index.search(q).first()
            assertTrue("$q gave $top", top.uses(cat) && top.uses(fire))
        }
    }

    @Test fun unfinishedPlusStillSearchesTheFirstWord() =
        assertEquals(index.search("cat"), index.search("cat + "))

    @Test fun multiWordNamesCountAsOneEmoji() =
        assertTrue(index.search("four leaf clover").first().uses("1f340"))

    @Test fun moodsAndPrefixesMatch() {
        assertTrue(index.search("sad").isNotEmpty())
        assertTrue(index.search("ca").isNotEmpty())
    }

    @Test fun nonsenseAndBlankFindNothing() {
        for (q in listOf("", " ", "+", "zzzzqq", "cat + zzzzqq")) assertTrue(index.search(q).isEmpty())
    }

    @Test fun findKeepsOrder() {
        val ids = index.search("cat", 3).map { it.id }.reversed()
        assertEquals(ids, index.find(ids).map { it.id })
    }

    @Test fun urlsHandleMultiPartCodepoints() = assertEquals(
        "https://www.gstatic.com/android/keyboard/emojikitchen/20201001/u2764-ufe0f/u2764-ufe0f_u1f431.png",
        Combo("2764-fe0f", cat, "20201001", "").url,
    )

    @Test fun descriptionsOfThePictureMatch() {
        val expected = mapOf(
            "crying cat" to "1f62d",
            "cat that cries" to "1f622",
            "a cat wearing a crown" to "1f451",
            "burning kitty" to "1f525",
            "cowboy cat" to "1f920",
            "cat with sunglasses" to "1f60e",
            "purple evil cat" to "1f608",
            "farmer cat" to "1f69c",
            "cat dancing disco" to "1faa9",
            "mermaid" to "1f41f",
            "tuxedo cat" to "1f427",
            "blue paw prints" to "1f463",
            "cat hugs" to "1f917",
            "kitten reading a book" to "1f4da",
            "cat stuck in a box" to "1faa4",
        )
        for ((q, other) in expected) {
            assertTrue("$q put it at ${place(q, other)}", place(q, other) in 0..9)
        }
    }

    @Test fun closestLooksComeFirst() {
        val q = "cat with a smile"
        val smile = place(q, "1f604")
        val smirk = place(q, "1f60f")
        val frown = place(q, "2639-fe0f")
        assertTrue("smile $smile, smirk $smirk, frown $frown", smile in 0 until smirk && smirk < frown)
        // Everything before the smirk is a cat whose description mentions smiling.
        assertTrue(index.search(q).take(smirk).all { it.uses(cat) })
    }

    @Test fun wordsThatMatchNothingDoNotHideTheRest() {
        val found = index.search("cat riding a zzzzqq")
        assertTrue(found.size > 50)
        assertTrue(found.take(50).all { it.uses(cat) })
    }

    @Test fun wordEndingsDoNotMatter() {
        for (group in listOf("smile smiles smiling", "cry cries crying cried", "eye eyes",
            "hug hugs hugging", "kiss kisses kissing", "dance dancing")) {
            assertEquals(group, 1, group.split(' ').map(EmojiIndex::stem).distinct().size)
        }
    }
}
