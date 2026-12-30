package com.catkeyboard

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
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
        for (q in listOf("", " ", "+", "zzzzqq")) assertTrue(index.search(q).isEmpty())
    }

    @Test fun findKeepsOrder() {
        val ids = index.search("cat", 3).map { it.id }.reversed()
        assertEquals(ids, index.find(ids).map { it.id })
    }

    @Test fun describingAnImageFindsItAndOthersLikeIt() {
        val angel = index.search("cat halo").first { it.uses("1f607") }
        assertEquals("angel cat", index.describe(angel))
        val found = index.search(index.describe(angel)).take(5)
        assertTrue(angel in found)
        assertTrue(found.any { it != angel && it.uses(cat) }) // the cat on a cloud is an angel too
        // An image with no description of its own is described by its two emojis.
        val plain = index.search("lion + fire").first()
        assertEquals(plain, index.search(index.describe(plain)).first())
    }

    @Test fun aLongPressShowsTheImagesMostLikeOne() {
        /** The cat images most like the one made with [code], each as its other emoji. */
        fun like(code: String): List<String> {
            val image = index.find(listOf("${cat}_$code", "${code}_$cat")).first()
            return index.similar(image).map { if (it.left == cat) it.right else it.left }
        }
        // The image itself, then others of its kind, the ones that look most like it first.
        val pizza = like("1f355")
        assertEquals("1f355", pizza.first())
        assertEquals(31, pizza.distinct().size)
        assertEquals(setOf("1f9c0", "1f35e", "1f32d", "1f357"), pizza.subList(1, 5).toSet()) // cheese, bread, hot dog, drumstick
        assertTrue(like("1f62d").subList(1, 4).containsAll(listOf("1f622", "1f602"))) // sobbing: crying, tears of joy
        assertTrue(like("1f60d").subList(1, 3).containsAll(listOf("1f929", "1f970"))) // heart eyes: star eyes, hearts around
        assertEquals(listOf("1f197", "1f195"), like("1f199").subList(1, 3)) // the word UP: OK, NEW
        assertTrue("1f6f8" in like("1f680").subList(1, 4)) // rocket: flying saucer
        // An image with no description of its own has none: the search for its words finds them.
        assertTrue(index.similar(index.search("lion + fire").first()).isEmpty())
    }

    @Test fun aWordThatSaysWhatIsMissing() {
        // A "-less" word that no list has is read as "without" the thing.
        assertEquals(index.search("cat without hat"), index.search("hatless cat"))
        assertEquals(index.search("cat without wing"), index.search("wingless"))
        assertTrue(index.search("cat starless").take(10).none { it.uses("2b50") || it.uses("1f31f") })
        // One that a list has means what it says there.
        assertEquals(0, place("cat heartless", "1f976"))
        assertEquals(0, place("mouthless cat", "1f636"))
        assertEquals(0, place("cat useless", "1f5d1-fe0f"))
    }

    @Test fun aShadeIsTheColour() {
        val blue = index.search("blue cat").take(5)
        for (q in listOf("navy cat", "bluish cat", "baby blue cat")) assertEquals(q, blue, index.search(q).take(5))
        assertEquals(index.search("red cat").take(5), index.search("maroon cat").take(5))
        // The word in front says which shade, not what else is in the picture: no hot face.
        assertEquals(0, place("hot pink cat", "1f47e"))
        assertTrue(index.search("hot pink cat").take(5).none { it.uses("1f975") })
    }

    @Test fun aFaceMadeOfLetters() {
        assertEquals(0, place("cat xp", "1f61d"))
        assertEquals(0, place("cat uwu", "1f60a"))
        // Typed apart, as the keys have no symbols to hold a face together.
        assertEquals(0, place("cat t t", "1f62d"))
        assertEquals(0, place("cat n n", "1f60a"))
        // The name of a chat emote.
        assertEquals(0, place("cat monkas", "1f630"))
    }

    @Test fun aThingSaidByWhatItDoes() {
        // Nothing in the picture is a fridge: it is what a magnet is found on.
        assertEquals(0, place("cat fridge", "1f9f2"))
        assertEquals(0, place("cat thing that sticks to the fridge", "1f9f2"))
        assertEquals(0, place("cat thing you hit a nail with", "1f6e0-fe0f"))
        assertEquals(0, place("cat wags its tail", "1f436"))
        assertEquals(0, place("cat blubber", "1f433"))
        // The sloth and the bat, in either order.
        assertTrue(place("cat animal that hangs upside down", "1f9a5") in 0..1)
        assertTrue(place("cat animal that hangs upside down", "1f987") in 0..1)
        // "draw" is also how an image is drawn, and a "ring" is also a halo.
        assertEquals(0, place("cat thing you draw with", "1f58d-fe0f"))
        assertEquals(0, place("cat thingy that rings", "1f514"))
    }

    @Test fun whatHappenedSaidForHowItFeels() {
        // The face is wanted, not the things in the words: no picture has a lego or a router.
        assertEquals(0, place("cat when you step on lego", "1f631"))
        assertEquals(0, place("cat when the wifi goes down", "1f621"))
        assertEquals(0, place("cat when the vacuum comes out", "1f631"))
        assertEquals(0, place("cat when you need coffee", "2615"))
        // A saying written plainly is the same with another ending.
        assertEquals(0, place("cat game crashes", "1f621"))
        assertEquals(0, place("cat when the game crashed", "1f621"))
        // "ate my leftovers" is also there as the other person says it ...
        assertEquals(0, place("cat ate my leftovers", "1f621"))
        assertEquals(0, place("cat when someone ate your leftovers", "1f621"))
        // ... but two words are not: "im in" is a yes, and "you are in love" has no yes in it.
        assertEquals(0, place("cat im in", "1f44d"))
        assertFalse(place("cat when you are in love", "1f44d") in 0..9)
    }

    @Test fun theWrongNameForTheRightKind() {
        // A name no image has finds the images of its kind: the big cats, the vegetables.
        assertEquals(0, place("cat jaguar", "1f42f"))
        assertEquals(0, place("cat gazelle", "1f98c"))
        assertEquals(0, place("cat boat", "1f30a"))
        assertTrue(place("cat lettuce", "1f955") in 0..5)
        // The dictionary lists the plant before what is picked from it: a peach is a fruit
        // before it is a tree, and a tuna a fish before it is a prickly pear.
        assertTrue(place("cat peach", "1f352") in 0..9)
        assertEquals(0, place("cat tuna", "1f41f"))
        // A word the dictionary explains is that before it is another word with a new ending:
        // a sparrow is a bird, not a sparkle.
        assertEquals(0, place("cat sparrow", "1f426"))
    }

    @Test fun aWordThatIsSaidLikeTheOneMeant() {
        // A real word is no misspelling to mend, but it may be the wrong one of two that sound
        // the same. A saying with such a word in it is still that saying.
        assertEquals(0, place("cat good mourning", "1f31e"))
        assertEquals(0, place("cat peak a boo", "1fae3"))
        assertEquals(0, place("cat bare with me", "1f43b"))
        assertEquals(0, place("cat heart brake", "1f494"))
        assertEquals(0, place("cat waist basket", "1f5d1-fe0f"))
        assertTrue(place("cat high heals", "1f460") in 0..2)
        // A word that means something itself means that first: mourning is grief before it
        // is the morning, and a pear a fruit before it is a pair.
        assertEquals(0, place("cat in mourning", "1f62d"))
        assertFalse(place("cat mourning", "1f31e") in 0..9)
        assertTrue(place("cat knew it", "1f60f") in 0..2)
    }

    @Test fun aFormThatNoEndingGivesAway() {
        // "Ate" is "eat" as surely as "eats" is, and "mice" are "mouse": forms.txt has the
        // forms that follow no rule, and the "-er" and "-est" of a describing word.
        assertEquals(0, place("cat won", "1f3c6"))
        assertEquals(0, place("cat slept all day", "1f634"))
        assertEquals(0, place("cat went to bed", "1f634"))
        assertEquals(0, place("cat found it", "1f50e"))
        assertEquals(0, place("cat froze", "1f976"))
        assertEquals(0, place("cat with mice", "1f42d"))
        assertEquals(0, place("cat and geese", "1fabf"))
        assertEquals(0, place("cat and cacti", "1f335"))
        assertEquals(0, place("cat slowest", "1f422"))
        assertEquals(0, place("cat coldest", "1f976"))
        // A form that says what state a thing is in is left to mean that: dying is not the
        // die of a game, nor "lit" a light, nor "gone" to go, nor "best" merely good.
        assertEquals(0, place("cat dying", "1f923"))
        assertFalse(place("cat dying", "1f3b2") in 0..9)
        assertTrue(place("cat lit", "1f525") in 0..2)
        assertTrue(place("cat gone", "1fae5") in 0..2)
        assertTrue(place("cat best", "1f947") in 0..2)
    }

    @Test fun aCommonWordIsNoMisspelling() {
        // A common word that a list explains is the word that was meant: "hell" is not
        // "hello", a sink is not sick, depth not death, nor a president a present.
        assertEquals(0, place("cat hell", "1f525"))
        assertEquals(0, place("cat famed", "1f929"))
        assertFalse(place("cat sink", "1f922") in 0..9)
        assertFalse(place("cat depth", "1f480") in 0..9)
        assertFalse(place("cat president", "1f381") in 0..9)
        assertTrue(place("cat president", "1f451") in 0..2)
        assertFalse(place("cat smog", "1f60f") in 0..9)
        // What is no word is still mended.
        assertEquals(0, place("cat sikc", "1f922"))
        assertTrue(place("cat presnt", "1f381") in 0..2)
    }

    @Test fun aWordMadeFromAnother() {
        // "Judgment" is made from "judge" and "confidence" goes with "confident", though no
        // ending the search knows says so: derived.txt has such words, and their own forms.
        assertEquals(0, place("cat judgment", "2696-fe0f"))
        assertEquals(0, place("cat judgments", "2696-fe0f"))
        assertEquals(0, place("cat argue", "1f5ef-fe0f"))
        assertEquals(0, place("cat argued", "1f5ef-fe0f"))
        assertEquals(0, place("cat confidence", "1f60e"))
        assertEquals(0, place("cat intelligence", "1f913"))
        assertEquals(0, place("cat curiosity", "1f9d0"))
        assertEquals(0, place("cat invade", "1f47e"))
        assertEquals(0, place("cat evolve", "1f9ec"))
        assertEquals(0, place("cat skier", "1f3bf"))
        assertTrue(place("cat traveler", "1f9f3") in 0..2)
        // Not where the other word is a different thing: treatment is no treat to eat, and a
        // pianist stays a musician, since no image has a cat at a piano.
        assertEquals(0, place("cat treatment", "1f637"))
        assertTrue(place("cat pianist", "1f3b6") in 0..9)
    }

    @Test fun aSlipOfTheSpaceBar() {
        // The keys c, v, b, n and m are right above the space bar. One of them typed for the
        // space leaves two words with a letter between them ...
        assertEquals(0, place("catnworried", "1f61f"))
        assertEquals(0, place("cat withbhearts for eyes", "1f60d"))
        assertEquals(0, place("cat insidebflames", "1f525"))
        assertEquals(0, place("cat goldmcrown", "1f451"))
        assertEquals(0, place("redbsos cat", "1f198"))
        // Two words of the index around such a key say more than a likeness to one word or a
        // way to cut three words out: not "cat crab bit", nor the saying one slip from "catdog".
        assertEquals(0, place("catcrabbit", "1f430"))
        assertEquals(0, place("catbrobot face", "1f916"))
        assertEquals(0, place("catmdog", "1f436"))
        assertEquals(0, place("catbfish", "1f41f"))
        assertEquals(0, place("catonfire", "1f525"))
        // ... and the space bar hit for one of them leaves a word in two pieces.
        assertEquals(0, place("cat s ile", "1f604"))
        assertEquals(0, place("cat ca dy", "1f36c"))
        assertEquals(0, place("cat rai bow", "1f308"))
        assertEquals(0, place("cat pu pkin", "1f383"))
        assertEquals(0, place("cat mo key", "1f435"))
        assertEquals(0, place("cat thu der", "1f329-fe0f"))
        assertEquals(0, place("cat foot all", "1f3c8"))
        // Pieces that fit two words mean either: a bag, or a bang.
        assertEquals(0, place("cat ba g", "1fae9"))
        assertEquals(1, place("cat ba g", "1f4a5"))
        // Two words stay two, and so does a word with the start of the next: "cat hed" is on
        // its way to the hedgehog and is not "catched", "or it" is not "orbit".
        assertEquals(0, place("cat hed", "1f994"))
        assertEquals(0, place("cat pic or it did not happen", "1f4f7"))
        assertEquals(0, place("cat e i e i o", "1f69c"))
    }

    @Test fun theBackspaceKeyForTheSpaceBar() {
        // The backspace key is above the right end of the space bar. Hit for the space, it
        // takes the last letter of the word before: "cat worried" comes out as "caworried".
        assertEquals(0, place("caworried", "1f61f"))
        assertEquals(0, place("cawith heart eyes", "1f60d"))
        assertEquals(0, place("cat wearinsunglasses", "1f60e"))
        assertEquals(0, place("cat smilinwith halo", "1f607"))
        // The word may have been one of several: a gold crown, or a golf one.
        assertEquals(1, place("cat golcrown", "1f451"))
        // One word misspelt stays one word: a "suprize" is no "sun prize".
        assertEquals(0, place("cat suprize", "1f62e"))
    }

    @Test fun theSpaceBarAKeystrokeOff() {
        // The space bar hit a keystroke too soon leaves the last letter of a word with the
        // next one, and most searches begin with "cat": "ca tworried".
        assertEquals(0, place("ca tworried", "1f61f"))
        assertEquals(0, place("ca tmask", "1f637"))
        assertEquals(0, place("ca tsos", "1f198"))
        assertEquals(0, place("ca thot spring", "2668-fe0f"))
        assertEquals(0, place("cat wit hhearts for eyes", "1f60d"))
        assertEquals(0, place("cat stuck ou ttongue closed eyes", "1f61d"))
        // ... and a keystroke too late leaves a word with the first letter of the next.
        assertEquals(0, place("catw orried", "1f61f"))
        assertEquals(0, place("smilingc at with halo", "1f607"))
        assertEquals(0, place("cat goldc rown", "1f451"))
        // Where what was typed is a word too, it may be either: "ca train" is a cat and
        // rain, or a cat and a train.
        assertEquals(0, place("ca train", "1f327-fe0f"))
        assertEquals(1, place("ca train", "1f682"))
        // A word still being typed is left alone: "cat sto" is on its way to the stop sign
        // and is not "cats to".
        assertEquals(1, place("cat sto", "1f6d1"))
    }

    @Test fun typedInHaste() {
        // A short word with a slip in it. So many short words are one slip from each other
        // that only what no list has is mended, and only by the likeliest slips: two letters
        // the wrong way round ...
        assertEquals(0, place("cat dgo", "1f436"))
        assertEquals(0, place("cat ocw", "1f42e"))
        assertEquals(0, place("cat olw", "1f989"))
        assertEquals(0, place("cat cyr", "1f622"))
        // ... a letter left out ...
        assertEquals(0, place("cat lck", "1f512"))
        assertEquals(0, place("cat blb", "1f4a1"))
        assertEquals(0, place("cat msk", "1f637"))
        assertEquals(0, place("cat pg", "1f437"))
        // ... or a letter twice.
        assertEquals(0, place("cat joyy", "1f602"))
        assertEquals(0, place("cat bbee", "1f41d"))
        assertEquals(0, place("cat crry", "1f622"))
        // ... or the key beside one of its letters, pressed along with it.
        assertEquals(0, place("cat dogf", "1f436"))
        assertEquals(0, place("cat joyu", "1f602"))
        assertEquals(0, place("cat owlk", "1f989"))
        // A name with a slip in more than one of its words is still the name.
        assertEquals(0, place("cat herat eyrs", "1f60d"))
        assertEquals(0, place("cat oepn muoth", "1f62e"))
        assertEquals(0, place("cat stuxk out tingue", "1f61b"))
        // A little word misspelt is the little word, and left out as it is: "wiht" is not a
        // white cat, "witth" before another word is no witch.
        assertEquals(0, place("cat wiht sunglasses", "1f60e"))
        assertEquals(0, place("cat witth a crown", "1f451"))
        assertEquals(0, place("cat holdng a balloon", "1f388"))
        assertEquals(0, place("cat face wiht monocle", "1f9d0"))
        assertEquals(0, place("cat frame wtih picture", "1f5bc-fe0f"))
        // "wth" between other words is "with" with a letter left out; on its own it is said
        // in astonishment.
        assertEquals(0, place("cat face wth monocle", "1f9d0"))
        assertEquals(0, place("cat wth", "1f632"))
        // The last word may still be being typed, and no little word ends a search.
        assertEquals(0, place("cat witth", "1fa84"))
    }

    @Test fun onlyTheConsonants() {
        // A word with only its consonants, as a text typed fast has them.
        assertEquals(0, place("cat drgn", "1f409"))
        assertEquals(0, place("cat pzz", "1f355"))
        assertEquals(0, place("cat fsh", "1f41f"))
        assertEquals(0, place("cat sml", "1f604"))
        assertEquals(0, place("cat bnn", "1f34c"))
        // A doubled letter may be there twice or once.
        assertEquals(0, place("cat blln", "1f388"))
        assertEquals(0, place("cat bln", "1f388"))
        // More than one word of a search may be so.
        assertEquals(0, place("cat hldng a blln", "1f388"))
        assertEquals(0, place("cat wth hrts fr eys", "1f60d"))
        // Some list has many such letters as the short name of something, a degree or a show:
        // here they are the llama and the pawn.
        assertEquals(0, place("cat llm", "1f999"))
        assertEquals(0, place("cat pwn", "265f-fe0f"))
        // What the letters are known to say comes first still.
        assertEquals(0, place("cat brb", "231a"))
        assertEquals(0, place("cat txt", "1f4f1"))
    }

    @Test fun madeToBeTheOtherThing() {
        // "Dressed as", "in a ... costume", "pretending to be": the cat mixed with the thing named,
        // whether or not it looks dressed up there.
        assertEquals(0, place("cat dressed as a ghost", "1f47b"))
        assertEquals(0, place("cat dressed up as a dragon", "1f409"))
        assertEquals(0, place("cat in a ghost costume", "1f47b"))
        assertEquals(0, place("cat disguised as a ghost", "1f47b"))
        assertEquals(0, place("cat acting like a dog", "1f436"))
        assertEquals(0, place("cat pretending to be a dog", "1f436"))
        // The thing need not be an emoji's own name.
        assertEquals(0, place("cat dressed as a pumpkin", "1f383"))
        assertEquals(0, place("cat dressed as a martian", "1f47d"))
        assertEquals(0, place("cat in a tuxedo suit", "1f427"))
        // Words that say the two are one thing.
        assertEquals(0, place("cat that looks like a rock", "1faa8"))
        assertEquals(0, place("the cat rock one", "1faa8"))
        assertEquals(0, place("rock shaped cat", "1faa8"))
        assertEquals(0, place("imp but its a cat", "1f47f"))
        // With nothing named, dressed up is every cat that is, and a word that only describes
        // the clothes names nothing.
        assertEquals(0, place("cat dressed up", "1f460"))
        assertEquals(0, place("cat in a costume", "2b50"))
        assertEquals(0, place("cat dressed nicely", "1fa70"))
        // "Up" after such a word is not the UP! sign.
        assertTrue(place("cat dressed up", "1f199") > 9)
        assertTrue(place("cat acting up", "1f199") > 9)
    }

    @Test fun aSearchForACatIsForAnImageWithACat() {
        // Images that fit the other words and have no cat used to fill the first screen: a
        // pizza asleep, the paw prints asleep (which "cat" and "dog" both find).
        assertEquals(0, place("cat sleeping on a pizza", "1f355"))
        assertEquals(1, place("cat sleeping on a pizza", "1f634"))
        assertEquals(0, place("cat sleeping with a dog", "1f436"))
        assertEquals(0, place("cat sleeping in a taxi", "1f695"))
        assertTrue(place("cat sleeping on a cloud", "2601-fe0f") in 0..9)
        assertTrue(place("cat sleeping on a rock", "1faa8") in 0..9)
        assertTrue(place("cat riding a tornado", "1f32a-fe0f") in 0..9)
        assertEquals(0, place("cat soccer field", "26bd"))
        assertEquals(0, place("cat striped in many colours", "1f42f"))
        val searches = listOf(
            "cat sleeping on a pizza", "cat sleeping on a cloud", "cat stuck in a tornado",
            "cat riding a tornado", "cat sleeping with a dog", "kitten sleeping on a pizza",
        )
        for (q in searches) assertTrue(q, index.search(q).take(10).all { it.uses(cat) })
        // The cat of a saying is still a cat, and the saying means what it did.
        assertEquals(0, place("cat nap", "1f634"))
        assertEquals(0, place("cool cat", "1f60e"))
        assertEquals(0, place("big cat", "1f42f"))
        // A search that does not say "cat" is as it was: the pizza made with a sleeper, and
        // no cat put before it.
        assertTrue(index.search("sleeping pizza").take(5).none { it.uses(cat) })
    }

    @Test fun doubtIsAboutTheSearchNotTheImage() {
        // Said by someone not sure of what they describe: the search is what it was without
        // it. ("right" was an arrow, "similar" a question mark, "i forget" a forgetful face.)
        val plain = index.search("cat with a hat").take(10)
        val unsure = listOf(
            "cat with a hat if i remember right", "cat with a hat or something similar",
            "pretty sure it was a cat with a hat", "i dont remember exactly but cat with a hat",
            "from what i remember cat with a hat", "i want to say cat with a hat",
            "cat with a hat cant think of the name", "cat with a hat whatever its called",
            "cat with a hat more or less", "cat with a hat roughly", "cat with a hat iirc",
        )
        for (q in unsure) assertEquals(q, plain, index.search(q).take(10))
        assertEquals(index.search("cat sad").take(10), index.search("cat sad i forget the rest").take(10))
        // Doubt that is an image on its own is left out only when it is said last ...
        for (q in listOf("cat with a hat i forget", "cat with a hat i dont know", "cat with a hat not sure")) {
            assertEquals(q, plain, index.search(q).take(10))
        }
        // ... and is the description alone, or before what it is about.
        assertEquals(0, place("cat i forget", "1f914"))
        assertEquals(0, place("cat cant remember", "1f914"))
        assertEquals(0, place("cat i dont know", "1f937"))
        assertEquals(0, place("cat not sure", "1f937"))
        assertEquals(0, place("cat for sure", "1f4af"))
        assertNotEquals(index.search("cat my keys").take(3), index.search("cat i forgot my keys").take(3))
        // What the image is about is not doubt: the bare "forgot" and "remember" stay.
        assertEquals(0, place("cat forgot my password", "1f512"))
        assertTrue(place("cat forgot my password", "1f914") in 0..2)
    }

    @Test fun theLittleWordsSayNoMoreThanWith() {
        // "Cat with a crown" was the crown first, and "cat holding a crown" a tulip and a
        // pineapple (its leaves are a "crown") before it: only "a", "the", "with" and "and"
        // could stand between the names of both halves of an image.
        val crown = index.search("cat crown").take(10)
        val said = listOf(
            "cat holding a crown", "cat has a crown", "cat wearing a crown",
            "cat crown or something", "i think it was a cat crown",
        )
        for (q in said) assertEquals(q, crown, index.search(q).take(10))
        assertEquals(0, place("cat on a cloud", "2601-fe0f"))
        // A saying keeps its little words: "on the house" is free, not a house.
        assertEquals(0, place("cat on the house", "1f193"))
        assertEquals(0, place("cat on fire", "1f525"))
    }

    @Test fun oneStandsForTheImage() {
        // "The cat with a hat one", "those ... ones": the word stands for the image and says
        // nothing about it. It was read as the number: a monocle, a wink, a medal.
        val hat = index.search("cat with a hat").take(10)
        val said = listOf(
            "the cat with a hat one", "that one cat with a hat", "those cat with a hat ones",
            "one of those cat with a hat ones", "the cat with a hat one please",
            "the cat with a hat one again", "no the cat with a hat", "thats the cat with a hat",
            "the cat with a hat i sent", "the cat with a hat from before",
        )
        for (q in said) assertEquals(q, hat, index.search(q).take(10))
        // Before what it counts it is the number.
        assertEquals(0, place("cat one eye closed", "1f609"))
        assertEquals(0, place("cat number one", "1f947"))
    }

    @Test fun somethingOfEverythingSaid() {
        // Two things half remembered may be of two images. "Cat sitting in a rose" was ten
        // sitting cats, and the cat made with the rose came after them all. It is third now,
        // and the two before it are the ones that were there.
        assertEquals(2, place("cat sitting in a rose", "1f339"))
        assertEquals(index.search("cat sitting").take(2), index.search("cat sitting in a rose").take(2))
        assertEquals(2, place("cat sitting on a hole", "1f573-fe0f"))
        // When the first screen has something of each already, nothing moves.
        assertEquals(0, place("cat smiling with a tornado", "1f32a-fe0f"))
        assertEquals(0, place("cat crying with a pizza", "1f355"))
    }

    @Test fun aWordJustBegunSaysNothingYet() {
        // "Happy cat wit" is on the way to "happy cat with a bow", and the screen stays what
        // "happy cat" found. It was winks at "wi", something else at "wit", and the first
        // letter of any word took the best fit off the top.
        val happy = index.search("happy cat").take(10)
        val typed = listOf(
            "happy cat w", "happy cat wi", "happy cat wit", "happy cat with", "happy cat with a b",
            "happy cat th", "happy cat wea", "happy cat weari", "happy cat hol", "happy cat holdi",
            "happy cat loo", "happy cat lookin", "happy cat lik", "happy cat b",
        )
        for (q in typed) assertEquals(q, happy, index.search(q).take(10))
        // A letter that is in no image is no more than "cat", with nothing else said too.
        val cat = index.search("cat").take(10)
        assertEquals(cat, index.search("cat b").take(10))
        assertEquals(cat, index.search("cat wearing b").take(10))
        // A saying on the way is the saying, and with nothing else said the letters are what
        // they begin or are: "i wish", "there there", a wink, "k".
        assertEquals(0, place("cat i wi", "1f31f"))
        assertEquals(0, place("cat there th", "1f917"))
        assertTrue(place("cat wi", "1f609") in 0 until 10)
        assertEquals(0, place("cat k", "1f197"))
        // What is a word of some image as it stands is that word: "nothing to wear".
        assertNotEquals(index.search("cat nothing").take(10), index.search("cat nothing to wear").take(10))
    }

    @Test fun everyWordAsSurelyAsTheWorstOfThem() {
        // An image that fits every word of a search comes before one that does not, but a
        // loose association with each word is not having them all. With one thing remembered
        // wrongly ("brown hair" for the mane) the lion was twelfth, after images that fit
        // each word a little, and the imp fifteenth.
        assertTrue(place("happy cat with brown hair around its face", "1f981") in 0 until 5)
        assertTrue(place("cat laughing at a imp", "1f47f") in 0 until 10)
        // What fits every word well is where it was.
        assertEquals(0, place("happy cat with a rose", "1f339"))
        assertEquals(0, place("sleepy cat with a pizza", "1f355"))
        assertTrue(place("cat animal that hangs upside down", "1f9a5") in 0..1)
    }

    @Test fun theWordMostSearchesHaveWithASlipInIt() {
        // Most searches begin with "cat", so it is the word most often mistyped, and in a
        // short search no other word says that a cat is meant. A slip that some list has as a
        // word was read as that word: "cst" as cost or cast, "cwt" as a weight.
        val sad = index.search("cat sad").take(10)
        for (q in listOf(
            "cst sad", "cta sad", "caf sad", "cwt sad", "vat sad", "act sad", "cay sad", "dat sad",
            "ca sad", "xat sad", "catr sad", "csat sad", "sad cst",
        )) assertEquals(q, sad, index.search(q).take(10))
        assertEquals(index.search("cat with a hat").take(10), index.search("cta with a hat").take(10))
        assertEquals(index.search("happy cat with a rose").take(10), index.search("happy cst with a rose").take(10))
        assertEquals(index.search("cat"), index.search("cst"))
        assertEquals(index.search("cat + fire").take(10), index.search("cst + fire").take(10))
        // A word that some image has means what it says, and so does a saying.
        assertTrue(index.search("car sad").first().uses("1f697"))
        assertNotEquals(sad, index.search("fat sad").take(10))
        // ... but first in a search it may be "cat" all the same: after three images for the
        // word as it is come the first three for "cat" in its place, and then the rest.
        for (slip in listOf("car", "fat", "cart", "cast")) {
            val asTyped = index.search("$slip sad")
            assertEquals(slip, sad.take(3), asTyped.subList(3, 6))
            assertFalse(slip, asTyped.take(3).any { it in sad })
            assertEquals(slip, asTyped.size, asTyped.distinct().size)
        }
        assertEquals(index.search("sad car").take(10), index.search("sad car ").take(10)) // not first: as it is
        assertFalse(index.search("car").take(10).any { it in index.search("cat").take(3) })
        assertFalse(index.search("car + fire").take(10).any { it.uses(cat) })
        assertTrue(index.search("act up").first().uses("1f3ad"))
        assertNotEquals(index.search("cat surprised").take(10), index.search("act surprised").take(10))
        // Another real word is "cat" only where "cat" mostly is, first.
        assertNotEquals(index.search("sad cat").take(10), index.search("sad vat").take(10))
        // A last word may be the start of another: "caf" of "cafe", "ca" of "cat" itself.
        assertTrue(index.search("caf").first().uses("2615"))
        assertNotEquals(index.search("sad cat").take(10), index.search("sad ca").take(10))
        // A search that says cat has the word already.
        assertTrue(index.search("cat act").first().uses("1f3ac"))
    }

    @Test fun aMisspeltWordMeansWhatTheWordMeans() {
        // A misspelling was mended to the word of the index it was meant to be, and to no
        // more: not to what that word leads to. "rhythm" is a beat, and "rythm" was nothing.
        assertEquals(0, place("cat saftey", "1f512")) // the lock, as for "safety"
        assertEquals(0, place("cat rythm", "1f493")) // the beating heart
        assertEquals(0, place("cat with a rythm", "1f493"))
        for ((wrong, right, same) in listOf(
            Triple("cat rythm", "cat rhythm", 3),
            Triple("cat brittish", "cat british", 4),
            Triple("cat champange", "cat champagne", 5),
            Triple("cat calulate", "cat calculate", 10),
        )) assertEquals(wrong, index.search(right).take(same), index.search(wrong).take(same))
        assertEquals(index.search("cat license").take(3).toSet(), index.search("cat lisence").take(3).toSet())
        // The word as it should be is still surer than the word with a slip in it.
        assertNotEquals(index.search("cat rhythm").take(10), index.search("cat rythm").take(10))
    }

    @Test fun whatIsMissingIsTheWordForIt() {
        // "No hope" was about hope, and "without hope" every cat but the hopeful ones.
        val hopeless = index.search("cat hopeless").take(10)
        for (said in listOf(
            "cat no hope", "cat without hope", "cat with no hope", "cat has no hope", "cat not any hope",
            "cat without any hope", "cat lacking hope", "cat zero hope",
        )) assertEquals(said, hopeless, index.search(said).take(10))
        assertEquals(0, place("cat with no expression", "1f611")) // the expressionless face
        assertEquals(0, place("cat without expression", "1f611"))
        assertEquals(0, place("cat without end", "267e-fe0f")) // endless: the infinity sign
        assertEquals(0, place("cat without a voice", "1f636")) // voiceless: the face with no mouth
        // A name keeps its words, and so does a word that means something else.
        assertEquals(0, place("cat no mouth", "1f636"))
        assertNotEquals(index.search("cat timeless").take(10), index.search("cat no time").take(10))
        // After something else is described it is what the image must not have.
        assertFalse(place("cat laughing no tears", "1f602") in 0..9)
    }

    @Test fun howMuchOfAThingSaysLittleBesideTheThing() {
        // "Full" weighed more than "rage" did, and the bouquet is full of flowers.
        assertEquals(0, place("cat full of rage", "1f621"))
        assertEquals(0, place("cat filled with rage", "1f621"))
        assertEquals(0, place("cat covered in hearts", "1f970")) // the face with three hearts
        assertEquals(0, place("cat bursting with joy", "1f602"))
        // Alone it is a word like any other.
        assertEquals(index.search("cat full").take(10), index.search("cat full of").take(10))
    }

    @Test fun aSizeOrTheLikeIsNotNeeded() {
        // The ghost's description has no "huge", and the balloon's no "two": every image with
        // one of those words came before them.
        assertEquals(0, place("cat with a huge ghost", "1f47b"))
        assertEquals(0, place("cat with a tiny ghost", "1f47b"))
        assertEquals(0, place("cat with two balloons", "1f388"))
        assertEquals(0, place("cat with three balloons", "1f388"))
        // Where a description has the word it still counts: the big frown, not the slight one.
        assertEquals(0, place("cat with a big frown", "2639-fe0f"))
    }

    @Test fun whereItWasOrHowItWasThereIsNotNeeded() {
        // No description says "background", "corner" or "far away" of these, and the frame and
        // the joker, which have such a word, came before them.
        assertEquals(0, place("cat with a balloon in the background", "1f388"))
        assertEquals(0, place("cat with a ghost in the corner", "1f47b"))
        assertEquals(0, place("cat with a rocket far away", "1f680"))
        assertEquals(0, place("cat with hearts all over", "1f970"))
        // What the cat has, said as what it shows.
        assertEquals(0, place("cat showing a trophy", "1f3c6"))
        assertEquals(0, place("cat sporting a crown", "1f451"))
        // How it is there.
        assertEquals(0, place("cat with balloons floating around", "1f388"))
        // Alone, such a word still finds what has it: the eyes looking left, the joker's corner.
        assertEquals(0, place("cat left", "1f440"))
        assertEquals(0, place("cat in the corner", "1f0cf"))
    }

    @Test fun wordsGivenUpForOthersShowTheImageTheNextTime() {
        // What the keyboard does with a wording that did not find the image: it is looked at,
        // cleared, and the image is then chosen with other words.
        val picks = Picks()
        val tries = Tries()
        val before = index.search("cat zzzzqq")
        val wanted = index.search("cat volcano").first()
        assertTrue(wanted.uses(cat) && wanted.uses("1f30b"))
        assertFalse(wanted in before.take(10))
        tries.typed("cat zzzzqq", 0)
        tries.shown("cat zzzzqq", before.take(10).map { it.id })
        tries.typed("", 4000)
        tries.typed("cat volcano", 9000)
        picks.add(wanted.id, "cat volcano")
        for (earlier in tries.before(wanted.id).reversed()) picks.tried(wanted.id, earlier)
        // The same wording again: the image is on the first screen, after the first three.
        val again = Picks.withGuesses(index.search("cat zzzzqq"), index.find(picks.guessed("cat zzzzqq")))
        assertEquals(wanted, again[3])
        assertEquals(before.take(3), again.take(3))
        assertEquals(before.size, again.size)
        // Chosen with it, it comes first from then on, as anything chosen does.
        picks.add(wanted.id, "cat zzzzqq")
        assertEquals(listOf(wanted.id), picks.first("cat zzzzqq"))
        assertTrue(picks.guessed("cat zzzzqq").isEmpty())
    }

    @Test fun theKeyBesideTheRightOne() {
        // A finger on the key beside the right one: of the words one slip away, the one such
        // a slip gives is the likeliest. "nask" is "mask" before it is "nasa".
        assertEquals(0, place("cat nask", "1f637"))
        assertEquals(0, place("cat lpck", "1f512"))
        assertEquals(0, place("cat whape", "1f433"))
        // In a word of three letters only such a slip is mended, where any other would leave
        // too many words it might have been.
        assertEquals(0, place("cat dpg", "1f436"))
        assertEquals(0, place("cat pjg", "1f437"))
        assertEquals(0, place("cat ckw", "1f42e"))
        assertEquals(0, place("cat iwl", "1f989"))
        assertEquals(0, place("cat fpx", "1f98a"))
        assertEquals(0, place("cat yuj", "1f60b"))
    }

    @Test fun aNameMisspelt() {
        // "cat eyes" is the image made of the cat and the eyes, before every image that has
        // eyes; and so is "cat eyws".
        assertEquals(0, place("cat eyws", "1f440"))
        assertEquals(0, place("cat smild", "1f604"))
        assertEquals(0, place("cat blueh", "1f60a"))
        assertEquals(0, place("cat crowh", "1f451"))
        assertEquals(0, place("cat cloue", "2601-fe0f"))
        assertEquals(0, place("cat crystl ball", "1f52e"))
        // Not while the word may still be being typed: "half smil" is on its way to the
        // half smile, which is a smirk.
        assertEquals(0, place("cat half smil", "1f60f"))
    }

    @Test fun aPlusInADescription() {
        // "cat + fire" is the image made of those two. But the "+" key is beside the space
        // bar, and what follows it may say what the image looks like and name no emoji.
        assertEquals(0, place("cat + laughing on its side", "1f923"))
        assertEquals(0, place("cat + dark shades", "1f60e"))
        assertEquals(0, place("cat peaceful + eyes closed", "1f60c"))
        assertEquals(index.search("cat zzzzqq"), index.search("cat + zzzzqq"))
        // Where each side names an emoji, that pair still comes before all the words describe.
        val top = index.search("lion + fire").first()
        assertTrue(top.uses("1f981") && top.uses(fire))
        assertEquals(0, place("cat + heart eyes", "1f60d"))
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
        // The cats that are riding something, then other riders, then other cats.
        assertTrue(found.take(10).all { it.uses(cat) })
        assertEquals(found.take(10), index.search("cat riding").take(10))
    }

    @Test fun wordEndingsDoNotMatter() {
        for (group in listOf("smile smiles smiling smiled", "cry cries crying cried", "eye eyes",
            "hug hugs hugging hugged", "kiss kisses kissing kissed", "dance dancing dances",
            "fluff fluffy", "sleep sleepy sleeping", "happy happily")) {
            val forms = group.split(' ').map { EmojiIndex.keys(it).keys }
            assertTrue(group, forms.all { one -> forms.all { other -> one.any { it in other } } })
        }
    }

    @Test fun differentWordsThatLookAlikeStayApart() {
        for ((a, b) in listOf("staring" to "star", "mad" to "made", "on" to "one", "kitty" to "kite",
            "pin" to "pine", "hoping" to "hop")) {
            assertTrue("$a $b", EmojiIndex.keys(a).keys.none { it in EmojiIndex.keys(b).keys })
        }
    }

    @Test fun spellingSlipsCountOnce() {
        assertEquals(1, EmojiIndex.distance("ballon", "balloon", 2))
        assertEquals(1, EmojiIndex.distance("cyring", "crying", 2)) // swapped neighbours
        assertEquals(2, EmojiIndex.distance("sungalses", "sunglasses", 2))
        assertEquals(3, EmojiIndex.distance("cat", "balloon", 2)) // more than the limit
    }

    @Test fun aWordTypedWithoutItsSpaceIsTheWordsItWas() {
        assertEquals(index.search("cat blue halo"), index.search("cat bluehalo"))
        assertEquals(index.search("cat fire"), index.search("catfire"))
        assertEquals(index.search("cat on fire"), index.search("catonfire"))
        assertEquals(index.search("cat crystal ball"), index.search("cat crystalball"))
        // One word misspelt ("careful"), not two words run together.
        assertTrue(index.search("cat carfull") != index.search("cat car full"))
    }

    @Test fun wordsSaidWhileDescribingAreLeftOut() {
        assertEquals(index.search("sad cat in the rain"), index.search("the one with the sad cat in the rain"))
        assertEquals(index.search("cat sad"), index.search("cat kinda looked sad"))
        assertEquals(index.search("cat blue hat"), index.search("that one where the cat actually wore a blue hat"))
        // "one" is still a number where it is one.
        assertTrue(index.search("cat number") != index.search("cat number one"))
        assertTrue(index.search("the eyed cat") != index.search("the one eyed cat"))
    }

    @Test fun anAmountOfSomethingElseIsNotAnAmountOfCats() {
        assertEquals(index.search("cat tears"), index.search("cat lots of tears"))
        assertEquals(index.search("cat stars"), index.search("cat with so many stars"))
        // Lots of cats are still lots of cats.
        assertTrue(index.search("cat cats") != index.search("cat lots of cats"))
        assertTrue(index.search("cat") != index.search("cat lots"))
    }

    @Test fun smallTalkIsLeftOutWhenSomethingElseIsSaid() {
        assertEquals(index.search("cat sleepy"), index.search("cat sleepy right now"))
        assertEquals(index.search("cat angry"), index.search("cat still angry i think"))
        assertEquals(index.search("cat angry"), index.search("cat the angry one"))
        // Naming both halves is still naming both halves.
        assertEquals(index.search("cat crown"), index.search("cat crown i think"))
        // Alone it means what it always did: the alarm clock, the thinking face.
        assertEquals(0, place("cat right now", "23f0"))
        assertEquals(0, place("cat i think", "1f914"))
    }

    @Test fun twoSpellingsAreOneWord() {
        assertEquals(index.search("cat color").take(5), index.search("cat colour").take(5))
        assertEquals(index.search("cat favorite").take(5), index.search("cat favourite").take(5))
        assertEquals(index.search("cat realize").take(5), index.search("cat realise").take(5))
        assertEquals("colorful", EmojiIndex.american("colourful"))
        assertEquals("apologized", EmojiIndex.american("apologised"))
        for (w in listOf("four", "hour", "your", "noise", "raise", "wise", "kisses", "color")) {
            assertEquals(w, EmojiIndex.american(w))
        }
    }

    @Test fun aPluralUsesTheSayingOfItsSingular() {
        // "legends" has a dictionary line of its own; the saying is for "legend".
        assertEquals(index.search("cat legend").first(), index.search("cat legends").first())
        assertEquals(index.search("cat hero").first(), index.search("cat heroes").first())
    }

    @Test fun aCommonWordIsNotAnotherWordMisspelt() {
        // "less" is not "legs" and "using" is not "sing": a common word that no list has
        // anything for is left out, as small talk is.
        assertEquals(index.search("cat angry"), index.search("cat less angry"))
        assertEquals(index.search("cat phone"), index.search("cat using phone"))
        assertEquals(index.search("cat green"), index.search("cat mainly green"))
    }

    @Test fun whatTheImageIsNotGoesLast() {
        val (cowboy, party, joy, sob) = listOf("1f920", "1f973", "1f602", "1f62d")
        val (winking, redFace, smilingDevil, devil) = listOf("1f61c", "1f621", "1f608", "1f47f")
        // A hat, but not the cowboy's: the others stay, and that one is no longer among them.
        assertTrue(place("cat hat", cowboy) in 0..9)
        assertEquals(0, place("cat hat not cowboy", party))
        assertTrue(place("cat hat not cowboy", cowboy) !in 0..99)
        assertTrue(place("cat hat but not party", party) !in 0..99)
        assertTrue(place("cat hat isnt cowboy or party", cowboy) !in 0..99)
        assertTrue(place("cat hat isnt cowboy or party", party) !in 0..99)
        assertTrue(place("cat crying not laughing", sob) in 0..9)
        assertTrue(place("cat crying not laughing", joy) !in 0..99)
        assertTrue(place("cat tongue out not winking", winking) !in 0..99)
        assertTrue(place("cat angry not red", redFace) !in 0..99)
        assertEquals(0, place("cat devil without the smile", devil))
        assertTrue(place("cat devil without the smile", smilingDevil) !in 0..99)
        // A saying stays a saying: with nothing described before it, said another way, or
        // when the words belong to a name.
        assertEquals(0, place("cat not happy", "1f612"))
        assertEquals(0, place("cat isnt happy", "1f612"))
        assertEquals(0, place("cat never smiling", "1f610"))
        assertEquals(0, place("cat shocked no way", "1f632"))
        assertEquals(0, place("cat see no evil", "1f648"))
        assertEquals(0, place("cat snowman without snow", "26c4"))
        assertEquals(0, place("cat face without mouth", "1f636"))
        assertEquals(0, place("cat eyes but without mouth", "1f636"))
        // Other ways of saying what is not wanted.
        assertTrue(place("cat hat other than cowboy", cowboy) !in 0..99)
        assertTrue(place("cat fruit excluding banana", "1f34c") !in 0..99)
        // "Instead of" does not: it says what the picture has in place of something.
        assertEquals(0, place("cat zipper instead of mouth", "1f910"))
        assertTrue(place("cat trying not to laugh", joy) in 0..2)
        assertTrue(place("cat hearts apart from eyes", "1f60d") !in 0..99)
    }

    @Test fun notAndAWordIsItsOpposite() {
        val (sleeping, snail, rocket, coldFace) = listOf("1f634", "1f40c", "1f680", "1f976")
        // With nothing else described, "not awake" is asleep and "not fast" is slow: the
        // word's own images are what is not meant.
        assertEquals(0, place("cat not awake", sleeping))
        assertTrue(place("cat fast", rocket) in 0..2)
        assertTrue(place("cat not fast", snail) in 0..2)
        assertTrue(place("cat not fast", rocket) !in 0..9)
        assertEquals(0, place("cat not hot", coldFace))
        assertEquals(0, place("cat isnt hot", coldFace))
    }

    @Test fun whatIsStillBeingTypedIsCompleted() {
        val (starStruck, wood, whale, shrug) = listOf("1f929", "1fab5", "1f433", "1f937")
        // A saying shows its image before its last word is finished.
        for (typed in listOf("cant wa", "cant wai", "cant wait", "couldnt wai")) {
            assertEquals(typed, 0, place("cat $typed", starStruck))
        }
        for (typed in listOf("knock on wo", "knock on woo", "knock on wood")) {
            assertEquals(typed, 0, place("cat $typed", wood))
        }
        assertEquals(0, place("cat moby di", whale))
        // "not su" is on the way to "not sure": it is not every cat that is not something.
        assertEquals(0, place("cat not su", shrug))
        assertTrue(place("cat not impresse", "1f612") in 0..2)
        // A last word that is a word is left as it is: "cat pal" is not "cat palace" unfinished.
        assertTrue(place("cat pal", "1f3e0") !in 0..9)
        // All but a letter of a name is that name, not another word misspelt.
        assertEquals(0, place("cat rocke", "1f680"))
        assertEquals(0, place("cat tracto", "1f69c"))
        // A word only the dictionary has: a stallion is a horse.
        assertTrue(place("cat stallio", "1f40e") in 0..2)
    }

    @Test fun theWordsOfChatAreKnown() {
        val (luggage, rocket, sleeping, kissingHeart) = listOf("1f9f3", "1f680", "1f634", "1f618")
        // Clipped words that only the word vectors know: their closest word is nearly the word itself.
        assertEquals(0, place("cat vacay", luggage))
        assertEquals(0, place("cat brekkie", "1f373"))
        assertEquals(0, place("cat doggo", "1f436"))
        // ... and ones that are written down: "hols" is not a hole misspelt.
        assertEquals(0, place("cat hols", luggage))
        assertEquals(0, place("cat honk shoo", sleeping))
        assertEquals(0, place("cat hubby", kissingHeart))
        assertEquals(0, place("cat nosy", "1f440"))
        // Another word for the cat is the cat: "puss" used to find a flying saucer.
        for (cat in listOf("kittycat", "puss", "pussycat", "tomcat")) {
            assertEquals(cat, 0, place("$cat rocket", rocket))
        }
        // A happy cat is first a smiling face, then a cat that is happy with its flowers.
        assertEquals(0, place("cat happy", "1f600"))
        assertEquals(1, place("cat happy", "1f603"))
        // A drawn-out word is still the word it was, whatever the word vectors list.
        assertTrue(place("cat aaargh", "1f631") in 0..9)
    }

    @Test fun aForgottenThingIsFoundByWhereItWas() {
        val (triumph, sleepy, innocent, sleeping) = listOf("1f624", "1f62a", "1f607", "1f634")
        // "holding" and "something" are words a search drops: together they are the images
        // in which the cat holds a thing.
        assertTrue(place("cat holding something", "1f490") in 0..2)
        // Two cats have something coming out of the nose: steam, and a snot bubble.
        assertEquals(0, place("cat with something coming out of its nose", triumph))
        assertEquals(1, place("cat with something coming out of its nose", sleepy))
        // Position words alone: the cat on the llama is on top of something.
        assertTrue(place("cat on top of something", "1f999") in 0..9)
        // Where it was, with the thing named, still finds the thing.
        assertEquals(0, place("cat with a halo above its head", innocent))
        assertEquals(0, place("cat with zzz above its head", sleeping))
        assertTrue(place("cat with a crown on its head", "1f451") in 0..2)
        // "horned" is horns on the head, before the party horn.
        assertTrue(place("horned cat", "1f608") < place("horned cat", "1f973"))
        // What it said is forgotten: the first image is one with words on it.
        val worded = listOf("1f199", "1f197", "1f195", "1f193", "1f198", "1f4af", "1f4f4")
        assertTrue(worded.any { place("cat with writing on it", it) == 0 })
    }

    @Test fun whatTheKeysCannotTypeIsSaidInLetters() {
        // Letters typed one at a time are the word they spell.
        assertEquals(0, place("cat s o s", "1f198"))
        assertEquals(0, place("cat u f o", "1f6f8"))
        assertEquals(0, place("cat z z z", "1f634"))
        assertEquals(0, place("cat o k", "1f197"))
        // ... but "a" and "i" before one letter are an article and "I".
        assertEquals(index.search("cat b"), index.search("cat a b"))
        assertEquals(index.search("cat c"), index.search("cat i c"))
        // Digits and hyphens, said in words.
        assertEquals(0, place("cat number three", "1f949"))
        assertEquals(0, place("cat six pack", "1f4aa"))
        assertEquals(0, place("cat x mas", "1f332"))
    }

    @Test fun theMixSaidInWords() {
        assertEquals(0, place("cat plus dog", "1f436"))
        assertEquals(0, place("half cat half fish", "1f41f"))
        assertEquals(0, place("cat x ghost", "1f47b"))
        assertEquals(0, place("cat frog hybrid", "1f438"))
        // A saying keeps its words: "x eyes" is the knocked-out face, not cat + eyes.
        assertEquals(0, place("cat x eyes", "1f635"))
        // ... and such a word still describes the picture when no second name is said.
        assertEquals(0, place("cat paws together", "1f64f"))
        assertEquals(0, place("cat hybrid", "1f435"))
    }

    @Test fun wordsBorrowedFromOtherLanguages() {
        // What chat borrows: the word means what its English word does.
        assertEquals(0, place("cat perro", "1f436"))
        assertEquals(0, place("cat mariposa", "1f98b"))
        assertEquals(0, place("cat te amo", "1f48c"))
        assertEquals(0, place("cat bisous", "1f48b"))
        assertEquals(0, place("cat gracias", "1f64f"))
        assertEquals(0, place("cat merci", "1f64f"))
        assertEquals(0, place("cat kaput", "1f635"))
        assertEquals(0, place("cat oy vey", "1f629"))
        assertEquals(0, place("cat mamma mia", "1f632"))
        // One slip from an English word is still that word: a halo, and poison.
        assertEquals(0, place("cat hallo", "1f607"))
        assertEquals(0, place("cat poisson", "1f480"))
    }

    @Test fun aPersonsWordsAndTheWordsOfTheDay() {
        // The cat's parts in the words for a person's.
        assertEquals(0, place("cat hands on its face", "1f631"))
        assertEquals(0, place("cat on its toes", "1fa70"))
        assertEquals(0, place("cat arms around each other", "1fac2"))
        assertEquals(0, place("cat eyebrows down", "1f620"))
        // Memes: the picture is known by what it is called.
        assertEquals(0, place("cat woman yelling at cat", "1f37d-fe0f"))
        assertEquals(0, place("cat but thats none of my business", "2615"))
        assertEquals(0, place("cat ceiling cat", "1f573-fe0f"))
        assertEquals(0, place("cat caught in four k", "1f4f7"))
        // "lowkey" and "heckin" say how much, not what.
        assertEquals(index.search("cat sad"), index.search("cat lowkey sad"))
        assertEquals(index.search("cat cute"), index.search("cat heckin cute"))
    }

    @Test fun aSayingSaidAnotherWay() {
        val (shrug, bags, neutral, zipper) = listOf("1f937", "1fae9", "1f610", "1f910")
        // "dont care", "cant sleep" and "not smiling" are the sayings listed.
        for (said in listOf("dont care", "doesnt care", "didnt care", "does not care", "did not care")) {
            assertEquals(said, 0, place("cat $said", shrug))
        }
        for (said in listOf("cant sleep", "cannot sleep", "couldnt sleep", "can not sleep", "could not sleep")) {
            assertEquals(said, 0, place("cat $said", bags))
        }
        for (said in listOf("not smiling", "never smiles", "doesnt smile", "didnt smile", "isnt smiling")) {
            assertEquals(said, 0, place("cat $said", neutral))
        }
        assertEquals(0, place("cat wouldnt say", zipper))
    }

    @Test fun howMuchIsHeard() {
        val (angry, rage, sob, tear) = listOf("1f620", "1f621", "1f62d", "1f622")
        // The red, raging face for "very angry"; the plain frown before it for "a bit angry".
        assertEquals(0, place("cat very angry", rage))
        assertTrue(place("cat a bit angry", angry) < place("cat a bit angry", rage))
        // Streaming tears, then the single tear: the images a saying names come in its order.
        assertEquals(0, place("cat so sad", sob))
        assertEquals(1, place("cat so sad", tear))
        assertEquals(0, place("cat crying a little", tear))
        assertEquals(0, place("cat little smile", "1f642"))
        assertEquals(0, place("cat huge smile", "1f601"))
    }

    @Test fun wordsSpeltAsTheySoundComeOutTheSame() {
        val said = mapOf(
            "circus" to "srks", "sercus" to "srks", "accident" to "akstnt", "axedent" to "akstnt",
            "laughing" to "lfnj", "lafing" to "lfnj", "champagne" to "Xmpn", "shampane" to "Xmpn",
            "whistle" to "wsl", "knight" to "nt", "xylophone" to "slfn", "conscious" to "knXs",
            "eyes" to "as", "squirrel" to "skrl", "skwirl" to "skrl", "ghost" to "jst",
            "anchor" to "anXr", "psychic" to "sXk", "thumb" to "0m", "autumn" to "atm",
            "doubt" to "tt", "ocean" to "aXn", "soccer" to "skr", "through" to "0r",
            "tough" to "tf", "special" to "spXl", "nation" to "nXn", "scissors" to "ssrs",
            "wrong" to "rnj", "queen" to "kn", "happy" to "hp", "yellow" to "yl",
        )
        for ((word, sound) in said) assertEquals(word, sound, EmojiIndex.sound(word))
    }

    @Test fun wordsNobodyWroteDownStillFindThePicture() {
        val expected = mapOf(
            "cat ballon" to "1f388", // a slip
            "cat sun glasses" to "1f60e", // two words for one
            "cat furious" to "1f621", // synonyms.txt
            "cat stallion" to "1f40e", // the dictionary: a stallion is a horse
            "cat tarantla" to "1f577-fe0f", // a slip in a word only the dictionary knows
            "cat hive" to "1f41d", // associations.txt
            "blue cat" to "1fae7", // colours measured from the image
        )
        for ((q, other) in expected) {
            assertTrue("$q put it at ${place(q, other)}", place(q, other) in 0..9)
        }
    }

    /**
     * tools/search_checks.txt: a line with one name passes when that cat image is in the
     * first ten results, a line with several when one of them is in the first three, and a
     * line with "none:" when none of its images is in the first ten. Each
     * section says how many of its lines pass; the iOS test checks the same numbers.
     */
    @Test fun searchChecksPass() {
        val expected = LinkedHashMap<String, Int>()
        val passed = HashMap<String, Int>()
        val failed = ArrayList<String>()
        var section = ""
        for (line in File("../tools/search_checks.txt").readLines().map { it.trim() }) {
            if (line.startsWith("## ")) {
                section = line.drop(3).substringBefore('=').trim()
                expected[section] = line.substringAfter('=').trim().toInt()
            }
            if (line.isEmpty() || line.startsWith("#")) continue
            val query = line.substringBefore("=>").trim()
            val wanted = line.substringAfter("=>").trim()
            val names = wanted.removePrefix("all:").removePrefix("first:").removePrefix("none:").split(',').map { it.trim() }
            val labels = names.flatMap { listOf("cat + $it", "$it + cat") }.toSet()
            val results = index.search(query)
            val place: Int
            val ok: Boolean
            if (wanted.startsWith("all:")) { // the whole group has to be near the top
                place = names.maxOf { name -> results.indexOfFirst { it.label == "cat + $name" || it.label == "$name + cat" } }
                val first = results.take(names.size + 10).map { it.label }.toSet()
                ok = names.all { "cat + $it" in first || "$it + cat" in first }
            } else if (wanted.startsWith("none:")) { // what was said not to be wanted
                place = results.indexOfFirst { it.label in labels }
                ok = place !in 0..9
            } else {
                place = results.indexOfFirst { it.label in labels }
                ok = place in 0 until when {
                    wanted.startsWith("first:") -> 1 // nothing may come before it
                    names.size == 1 -> 10
                    else -> 3
                }
            }
            if (ok) {
                passed[section] = (passed[section] ?: 0) + 1
            } else {
                failed += "[$section] $query => ${names.joinToString()} (at $place)"
            }
        }
        assertTrue(expected.size >= 91)
        assertEquals("Lines that do not pass:\n" + failed.joinToString("\n") + "\n", expected, passed)
    }
}
