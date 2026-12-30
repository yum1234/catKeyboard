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

    @Test fun wordsGivenUpFindTheImageTheNextTime() {
        val picks = Picks()
        picks.add("a_b", "cat blank face")
        picks.tried("a_b", "cat stony")
        assertEquals(none, picks.first("cat stony")) // not chosen with them
        assertEquals(listOf("a_b"), picks.guessed("cat stony"))
        assertEquals(listOf("a_b"), picks.guessed("Stony cat "))
        assertEquals(listOf("a_b"), picks.guessed("cat sto")) // still being typed
        assertEquals(none, picks.guessed("cat st"))
        assertEquals(listOf("a_b"), picks.guessed("cat stony f")) // one letter says nothing yet
        assertEquals(none, picks.guessed("cat stony face")) // more was said: another search
        assertEquals(none, picks.guessed("cat stony hat "))
        assertEquals(none, picks.guessed("cat"))
        assertEquals(none, picks.guessed(""))
        assertEquals(none, picks.guessed("cat blank face")) // a pick, not a guess
        assertEquals(listOf("a_b\tstony\t?", "a_b\tblank face"), picks.lines)
        val again = Picks(picks.lines)
        assertEquals(picks.lines, again.lines)
        assertEquals(listOf("a_b"), again.guessed("stony"))
        assertEquals(none, again.first("stony"))

        picks.tried("c_d", "cat grumpy fluff")
        assertEquals(none, picks.guessed("cat grumpy")) // only the whole of what was tried
        assertEquals(none, picks.guessed("cat grumpy "))
        assertEquals(listOf("c_d"), picks.guessed("cat grumpy flu"))
        assertEquals(listOf("c_d"), picks.guessed("fluff grumpy"))
        picks.tried("c_d", "cat")
        picks.tried("", "cat fluff")
        assertEquals(3, picks.lines.size)
    }

    @Test fun aGuessLastsUntilAnImageIsChosenWithItsWords() {
        val picks = Picks()
        picks.tried("a_b", "cat stony")
        picks.add("a_b", "cat stony") // chosen with them: a pick like any other
        assertEquals(none, picks.guessed("cat stony"))
        assertEquals(listOf("a_b"), picks.first("cat stony"))
        assertEquals(listOf("a_b\tstony"), picks.lines)

        picks.tried("c_d", "cat fluff")
        picks.add("e_f", "fluff cat") // another image chosen with them: the guess was wrong
        assertEquals(none, picks.guessed("cat fluff"))
        assertEquals(listOf("e_f"), picks.first("cat fluff"))

        picks.tried("c_d", "cat odd")
        picks.add("e_f", "cat odd one") // other words: nothing new is known about the guess
        assertEquals(listOf("c_d"), picks.guessed("cat odd"))
        picks.tried("g_h", "odd cat") // given up again, for another image: the latest guess
        assertEquals(listOf("g_h"), picks.guessed("cat odd"))
        picks.tried("e_f", "cat one") // these words find it as it is
        assertEquals(none, picks.guessed("cat one"))
        assertEquals(listOf("e_f"), picks.first("cat one"))
    }

    @Test fun aGuessGoesAfterTheFirstThree() {
        val found = (1..20).map { "i$it" }
        assertEquals(listOf("i1", "i2", "i3", "x", "i4"), Picks.withGuesses(found, listOf("x")).take(5))
        assertEquals(21, Picks.withGuesses(found, listOf("x")).size)
        assertEquals(found, Picks.withGuesses(found, listOf("i7"))) // on the first screen by itself
        assertEquals(found, Picks.withGuesses(found, emptyList()))
        val moved = Picks.withGuesses(found, listOf("i15", "x", "i2"))
        assertEquals(listOf("i1", "i2", "i3", "i15", "x", "i4"), moved.take(6))
        assertEquals(21, moved.size) // moved up, not shown twice
        assertEquals(listOf("i1", "x"), Picks.withGuesses(listOf("i1"), listOf("x")))
        assertEquals(listOf("x"), Picks.withGuesses(emptyList(), listOf("x")))
    }

    @Test fun aSearchLookedAtAndTakenBackIsATry() {
        val tries = Tries()
        var at = 0L
        fun type(text: String, wait: Long = 200) {
            at += wait
            tries.typed(text, at)
        }
        for (n in 1..9) type("cat stony".take(n))
        tries.shown("cat stony", listOf("x_1", "x_2"))
        type("cat ston", 3000) // looked at, then taken back
        for (n in 7 downTo 4) type("cat stony".take(n))
        for (n in 5..14) type("cat blank face".take(n))
        tries.shown("cat blank face", listOf("a_b", "x_1"))
        assertEquals(listOf("cat stony"), tries.before("a_b"))
        assertEquals(none, tries.before("x_1")) // it showed that one: something else was wanted
        tries.clear()
        assertEquals(none, tries.before("a_b"))
    }

    @Test fun whatWasNotLookedAtIsNoTry() {
        val tries = Tries()
        tries.typed("cat sda", 0)
        tries.shown("cat sda", listOf("x_1"))
        tries.typed("cat sd", 400) // a slip put right at once
        tries.typed("cat s", 600)
        tries.typed("cat sa", 800)
        tries.typed("cat sad", 1000)
        tries.shown("cat sad", listOf("x_2"))
        tries.typed("cat sad ", 5000) // a space gives nothing up
        tries.typed("cat sad face", 9000) // nor does saying more
        tries.shown("cat sad face ", listOf("x_3"))
        assertEquals(none, tries.before("a_b"))
        tries.typed("", 12000) // cleared after a look
        assertEquals(listOf("cat sad face"), tries.before("a_b"))
        tries.typed("cat grin", 13000)
        tries.typed("", 20000) // its results never came: there was nothing to look at
        assertEquals(listOf("cat sad face"), tries.before("a_b"))
    }

    @Test fun onlyTheLastFewTriesAreKept() {
        val tries = Tries()
        var at = 0L
        for (word in listOf("one", "two", "three", "two", "four")) {
            at += 5000
            tries.typed("cat $word", at)
            tries.shown("cat $word", listOf("x_$word"))
            at += 5000
            tries.typed("", at)
        }
        assertEquals(listOf("cat four", "cat two", "cat three"), tries.before("a_b"))
        assertEquals(listOf("cat two", "cat three"), tries.before("x_four"))
    }
}
