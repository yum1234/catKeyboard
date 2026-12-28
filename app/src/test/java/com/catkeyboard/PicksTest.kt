package com.catkeyboard

import org.junit.Assert.assertEquals
import org.junit.Test

/** ios/SearchTests/PicksTests.swift checks the same cases against the Swift port. */
class PicksTest {
    private val none = emptyList<String>()

    @Test fun theSameWordsBringTheImageBack() {
        val picks = Picks()
        picks.add("a_b", "cat spiral thing")
        assertEquals(listOf("a_b"), picks.first("cat spiral thing"))
        assertEquals(listOf("a_b"), picks.first("thing spiral "))
        assertEquals(listOf("a_b"), picks.first("Cat with a SPIRAL"))
        assertEquals(none, picks.first("cat spiral hat"))
        assertEquals(none, picks.first("cat dizzy"))
    }

    @Test fun theWordEverySearchHasIsNotEnough() {
        val picks = Picks()
        picks.add("a_b", "cat")
        picks.add("c_d", "cat spiral")
        assertEquals(none, picks.first("cat"))
        assertEquals(none, picks.first("cat "))
        assertEquals(none, picks.first(""))
        assertEquals(1, picks.lines.size)
        picks.add("e_f", "cat catnip")
        assertEquals(none, picks.first("cat"))
        assertEquals(listOf("e_f"), picks.first("cat catn"))
    }

    @Test fun anUnfinishedWordGoesByItsFirstLetters() {
        val picks = Picks()
        picks.add("a_b", "cat spiral thing")
        assertEquals(none, picks.first("cat sp"))
        assertEquals(listOf("a_b"), picks.first("cat spi"))
        assertEquals(listOf("a_b"), picks.first("cat thing spir"))
        assertEquals(listOf("a_b"), picks.first("cat spiral t")) // one letter says nothing yet
        assertEquals(none, picks.first("cat spiral tha"))
        assertEquals(none, picks.first("cat spira ")) // finished, and not a word that was typed
    }

    @Test fun aShortWordAloneIsTakenWhole() {
        val picks = Picks()
        picks.add("a_b", "cat ok")
        picks.add("c_d", "cat okay then")
        assertEquals(listOf("a_b"), picks.first("cat ok"))
        assertEquals(listOf("a_b"), picks.first("ok"))
        assertEquals(listOf("a_b"), picks.first("cat ok "))
        assertEquals(none, picks.first("cat o"))
        assertEquals(listOf("c_d", "a_b"), picks.first("cat oka").plus(picks.first("cat ok")))
        assertEquals(listOf("c_d"), picks.first("cat then ok")) // after another word it is left out
        assertEquals(none, picks.first("cat a"))
    }

    @Test fun theNewestPickComesFirst() {
        val picks = Picks()
        picks.add("a_b", "sad rain")
        picks.add("c_d", "sad")
        assertEquals(listOf("c_d", "a_b"), picks.first("sad"))
        picks.add("a_b", "sad rain")
        assertEquals(listOf("a_b", "c_d"), picks.first("sad"))
        assertEquals(2, picks.lines.size)
        assertEquals(listOf("a_b"), picks.first("rain sad"))
    }

    @Test fun picksAreKeptAsLines() {
        val picks = Picks()
        picks.add("a_b", "cat spiral thing")
        picks.add("c_d", "sad")
        assertEquals(listOf("c_d\tsad", "a_b\tspiral thing"), picks.lines)
        val again = Picks(picks.lines + listOf("", "no tab", "\tno id", "e_f\t"))
        assertEquals(picks.lines, again.lines)
        assertEquals(listOf("a_b"), again.first("spiral"))
    }

    @Test fun onlySoManyAreKeptAndShown() {
        val picks = Picks()
        for (i in 1..400) picks.add("i_$i", "word$i same")
        assertEquals(300, picks.lines.size)
        assertEquals(none, picks.first("word100 "))
        assertEquals(listOf("i_101"), picks.first("word101 "))
        assertEquals(listOf("i_400", "i_399", "i_398", "i_397", "i_396", "i_395"), picks.first("same"))
    }
}
