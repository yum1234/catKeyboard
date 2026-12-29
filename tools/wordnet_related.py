"""Distil Princeton WordNet into tools/related.txt: for words the search does not know,
the words it does know that mean the same or name the kind of thing it is.

Usage: python tools/wordnet_related.py path/to/WNdb-3.0/dict
Get the database from https://wordnetcode.princeton.edu/3.0/WNdb-3.0.tar.gz (10 MB).
Run build_index.py first (this reads the vocabulary from kitchen.bin), then run it again
afterwards to pack related.txt into the index.

Each line is "word: same meaning; kind of / similar; looser; from its definition".
"stallion: ; horse; ..." lets a search for "cat stallion" find the cat riding a horse.
Phrases are kept with "_" between their words: "first_aid", "grim_reaper", "snake_eyes".
"""
import re
import struct
import sys
from collections import defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
INDEX = HERE.parent / "app/src/main/assets/kitchen.bin"
OUT = HERE / "related.txt"
SENSES = 2  # how many of a word's meanings to use, most common first
PROMINENT = 3  # a target must have the shared meaning among this many of its own
MOST = 6  # targets kept per group
PHRASE = 4  # longest phrase kept, in words
FOOD, PLANT = 13, 20  # WordNet's numbers for its files of nouns for food and for plants
COMMON_LOOSE = 40  # a word in this many descriptions says too little to be a looser match
COMMON_DEFINITION = 10  # ... or to be picked out of a definition
COMMON_DESCRIBING = 30  # ... unless it defines a describing word: "inconsolable: sad beyond comforting"
# Where a definition turns to what the word is not: "hatless: not wearing a hat" is no word for a hat.
DENIES = re.compile(r"\b(?:not|no|without|lacking|lacks?|never|neither|unable|incapable|absence|absent|devoid|"
                    r"free (?:from|of)|fail(?:s|ing|ure)? to|other than|rather than|instead of|except|opposed to|"
                    r"opposite|contrary to|deprived of|having lost|loss of)\b")

# Too general to help, or too often wrong, as something to search for instead.
GENERIC = set("""
entity object thing person people human animal plant food artifact unit whole part piece group act action
activity state quality attribute feeling emotion substance material matter being organism creature structure
device equipment instrument container covering way body form shape figure kind sort type change move make get
have take go be do cause use give put set come work act show see look turn place point line side end area
region time day one two man woman male female adult child nature color colour size number amount lot bit
small large big little long short old new young good bad high low up down out off over under back front top
bottom left right first last other same different many much more most some any all each every no not very
head face hand foot leg arm eye mouth nose ear hair skin air water land ground earth world life home house
measure goods
""".split())
TAXON = set("""genus family order class suborder subclass subfamily phylum division tribe superfamily kingdom
subkingdom superorder subphylum subdivision superclass""".split())
PERSON = ("n", "00007846")  # WordNet's meaning "a human being"
STOP = set("""
you your they them their he she his her we our what if but out up off down per via
a an the of or and in on at to for from with without by as is are was were be been being that which who whom
whose this these those it its into onto than then so such not no nor only also very more most less least can
may might must shall should will would could has have had having do does did done one ones two three used
use using made make makes especially usually often sometimes typically generally something someone anything
any some other another each every both either neither etc eg ie esp about above below between during before
after over under again further once here there when where why how all few own same too s t just now
""".split())


def read_index(path, cat_words=None):
    """Vocabulary of the search: emoji names and keywords, caption words, synonym words.
    A set given as cat_words is filled with the words that are said of some cat image."""
    b = path.read_bytes()
    if b[:4] != b"CKB7":
        sys.exit("kitchen.bin is not a CKB7 index: run build_index.py first")
    pos = 4

    def u16():
        nonlocal pos
        v = struct.unpack_from(">H", b, pos)[0]
        pos += 2
        return v

    def u32():
        nonlocal pos
        v = struct.unpack_from(">I", b, pos)[0]
        pos += 4
        return v

    def s():
        nonlocal pos
        n = u16()
        v = b[pos:pos + n].decode("ascii")
        pos += n
        return v

    def words(text):
        return [w for w in re.split(r"[^a-z0-9]+", text.lower()) if w]

    vocab, specific, used = set(), set(), defaultdict(int)
    for _ in range(u16()):
        s()
    said = []  # for each emoji, the words of its name and keywords
    cat = None
    for e in range(u16()):
        s()
        name, keywords = s(), s()
        vocab.update(words(name), words(keywords))
        specific.update(words(name))
        said.append(words(name) + words(keywords))
        if name == "cat":
            cat = e
    n = u32()
    if cat_words is not None:
        pairs = struct.unpack_from(f">{2 * n}H", b, pos)
        for left, right in zip(pairs[:n], pairs[n:]):
            if cat in (left, right):
                cat_words.update(said[left], said[right])
    pos += 5 * n
    for _ in range(u32()):
        u32()
        w = words(s())
        vocab.update(w)
        specific.update(w)
        if cat_words is not None:
            cat_words.update(w)  # only the cat images are described
        for x in set(w):
            used[x] += 1
    for _ in range(u16()):
        vocab.update(words(s()))
    return vocab, specific, used


def forms(w):
    """Spellings the search would treat as the same word."""
    out = {w, w + "s", w + "es", w + "ing", w + "ed", w + "d"}
    if w.endswith("e"):
        out.add(w[:-1] + "ing")
    if w.endswith("y"):
        out.add(w[:-1] + "ies")
    if len(w) > 2:
        out.update({w + w[-1] + "ing", w + w[-1] + "ed"})
    return out


def main():
    wn = Path(sys.argv[1])
    vocab, specific, used = read_index(INDEX)
    reachable = {}  # WordNet lemma -> True when the search knows a form of it

    def known(lemma):
        if lemma not in reachable:
            reachable[lemma] = not forms(lemma).isdisjoint(vocab)
        return reachable[lemma]

    senses = defaultdict(dict)  # pos -> lemma -> [synset offset], most common meaning first
    synsets = {}  # (pos, offset) -> (lemmas, [(symbol, pos, offset)], definition, WordNet's file number)
    named = set()  # meanings that are one particular person or place ("Jersey", "Garland")
    for pos_name, pos in (("noun", "n"), ("verb", "v"), ("adj", "a"), ("adv", "r")):
        for line in (wn / f"index.{pos_name}").read_text(encoding="latin-1").splitlines():
            if line.startswith("  "):
                continue
            f = line.split()
            count = int(f[2])
            senses[pos][f[0]] = f[-count:]
        for line in (wn / f"data.{pos_name}").read_text(encoding="latin-1").splitlines():
            if line.startswith("  "):
                continue
            head, _, gloss = line.partition(" | ")
            f = head.split()
            n_words = int(f[3], 16)
            lemmas = [f[4 + 2 * i].lower().split("(")[0] for i in range(n_words)]
            p = 4 + 2 * n_words
            n_ptr = int(f[p])
            ptrs = []
            for i in range(n_ptr):
                sym, off, ppos, _ = f[p + 1 + 4 * i: p + 5 + 4 * i]
                ptrs.append((sym, "a" if ppos == "s" else ppos, off))
            synsets[(pos, f[0])] = (lemmas, ptrs, gloss.split(";")[0], int(f[1]))
            if any(sym == "@i" for sym, _, _ in ptrs):
                named.add((pos, f[0]))

    # WordNet lists a word's meanings by how often each was found in a small set of texts. For the many found
    # in none it lists the plant before what is picked from it, every time (444 words of 444): "peach" is the
    # tree, then a beauty, and only then the fruit. Where both were found the food was the commoner of the two
    # for 38 words of 49, so of meanings found nowhere the food goes ahead of the plant.
    found = set()  # (lemma, synset offset) of the noun meanings found in the tagged texts
    for line in (wn / "index.sense").read_text(encoding="latin-1").splitlines():
        key, offset, _, count = line.split()
        lemma, _, rest = key.partition("%")
        if rest[0] == "1" and int(count):
            found.add((lemma, offset))
    for lemma, offsets in senses["n"].items():
        kinds = [None if (lemma, o) in found else synsets[("n", o)][3] for o in offsets]
        if PLANT in kinds and FOOD in kinds[kinds.index(PLANT):]:
            at = kinds.index(PLANT)
            foods = [o for o, k in zip(offsets[at:], kinds[at:]) if k == FOOD]
            senses["n"][lemma] = offsets[:at] + foods + [o for o in offsets[at:] if o not in foods]

    def prominent(lemma, pos, offset):
        return offset in senses[pos].get(lemma, ())[:PROMINENT]

    def usable(word):
        return word.isalpha() and len(word) > 2 and word not in GENERIC and known(word)

    def single(pos, offset):
        """Known one-word names for this meaning."""
        return [l for l in synsets[(pos, offset)][0] if prominent(l, pos, offset) and usable(l)]

    def linked(pos, offset, symbols):
        return [(p, o) for sym, p, o in synsets[(pos, offset)][1] if sym in symbols]

    def phrases(pos, offset):
        """Last word of each known phrase for this meaning: "killer_whale" counts as "whale"."""
        out = []
        for lemma in synsets[(pos, offset)][0]:
            parts = lemma.replace("-", "_").split("_")
            if len(parts) > 1 and all(usable(p) for p in parts):
                out.append(parts[-1])
        return out

    def heads(pos, offset):
        """Known words for a broader meaning: "hunting_dog" counts as "dog"."""
        out = []
        for lemma in synsets[(pos, offset)][0]:
            head = lemma.replace("-", "_").split("_")[-1]
            if prominent(lemma, pos, offset) and usable(head):
                out.append(head)
        return out

    def described(word, common):
        """The word of a definition as the descriptions spell it: "volcanos" -> "volcano"."""
        for w in (word, word[:-1], word[:-2], word[:-3], word[:-3] + "e"):
            if len(w) > 2 and word in forms(w) | {w} and w in specific and w not in STOP and w not in GENERIC:
                return w if used[w] < common else None
        return None

    people = {}

    def person(pos, offset):
        """Is this meaning a real person? Nobody looks for a cat by a senator's name."""
        if (pos, offset) not in people:
            people[(pos, offset)] = False  # also stops a loop
            people[(pos, offset)] = (pos, offset) == PERSON or any(person(p, o) for p, o in linked(pos, offset, ("@", "@i")))
        return people[(pos, offset)]

    entries = {}  # word, or phrase with "_" between its words -> {target: tier}
    plain = set()  # phrases that only say which kind of their last word it is: "canyon_oak"
    lemmas = sorted({l for by in senses.values() for l in by})
    for lemma in lemmas:
        # "first_aid", "red-faced" and "valentine's_day" are looked up as the words typed.
        parts = lemma.replace("-", "_").split("_")
        phrase = len(parts) > 1
        if phrase:
            parts = [p.replace("'", "") for p in parts]
            # No scientific names: "genus_felis", "felis_catus".
            if len(parts) > PHRASE or parts[0] in TAXON or f"genus_{parts[0]}" in senses["n"]:
                continue
        elif len(lemma) < 3 or lemma in GENERIC or lemma in STOP:
            continue
        if not all(p.isalpha() for p in parts):
            continue
        key = "_".join(parts)
        best = entries.setdefault(key, {})

        def add(tier, found):
            for w in found:
                if w != lemma and tier < best.get(w, 9):
                    best[w] = tier

        # A word that can be a thing is searched as that thing, not as the verb.
        kinds_of_word = [p for p in "nar" if lemma in senses[p]] or ["v"]
        for pos in kinds_of_word:
            # One word can be somebody's name by accident ("garland"); a phrase rarely is,
            # so "sherlock_holmes" and "big_ben" stay.
            meanings = [o for o in senses[pos][lemma]
                        if (pos, o) not in named or (phrase and not person(pos, o))][:SENSES]
            for rank, offset in enumerate(meanings):
                add(rank, single(pos, offset))
                add(2, phrases(pos, offset))
                ups = linked(pos, offset, ("@", "@i", "&", "\\"))
                for p, o in ups:
                    add(1 + rank, heads(p, o))
                    if phrase and rank == 0 and any(l.replace("-", "_").split("_")[-1] == parts[-1]
                                                    for l in synsets[(p, o)][0]):
                        plain.add(key)
                    # "petrified" is a way of being afraid, and so are "scared" and "fearful".
                    alike = linked(p, o, ("&",))
                    if len(alike) <= 40:
                        for p2, o2 in alike:
                            add(2, single(p2, o2))
                    for p2, o2 in linked(p, o, ("@", "@i")):
                        add(2, heads(p2, o2))
                        for p3, o3 in linked(p2, o2, ("@", "@i")):
                            add(2, heads(p3, o3))
                    kinds = linked(p, o, ("~", "~i"))
                    if len(kinds) <= 12:  # the few other kinds of the same thing
                        for p2, o2 in kinds:
                            add(2, single(p2, o2))
                for p, o in linked(pos, offset, ("~", "~i", "^", ";c")):
                    add(2, single(p, o))
                if rank == 0:
                    common = COMMON_DEFINITION if pos == "n" else COMMON_DESCRIBING
                    said = DENIES.split(synsets[(pos, offset)][2].lower())[0]
                    add(3, filter(None, (described(w, common) for w in re.split(r"[^a-z]+", said))))
    lines = []
    for lemma, best in sorted(entries.items()):
        # Forms of the word itself are found without help; common words say too little.
        best = {w: t for w, t in best.items() if w not in forms(lemma) and lemma not in forms(w)
                and not (t == 2 and used[w] >= COMMON_LOOSE)}
        tiers = [sorted((w for w, t in best.items() if t == k), key=lambda w: w not in specific)[:MOST]
                 for k in range(4)]
        if lemma in plain:  # "polar_bear" is found as a bear anyway; keep what else is said of it
            tiers[1] = tiers[2] = []
        if any(tiers):
            lines.append(f"{lemma}: " + ";".join(" ".join(t) for t in tiers).rstrip(";"))

    header = [
        "# Written by wordnet_related.py from WordNet 3.0. Do not edit by hand.",
        "# word: same meaning; kind of or similar; looser; words from its definition",
        "# WordNet 3.0 Copyright 2006 by Princeton University. All rights reserved.",
        "# Licence: app/src/main/assets/WORDNET-LICENSE.txt, which ships with the apps.",
    ]
    OUT.write_text("\n".join(header + lines) + "\n", encoding="utf-8")
    print(f"{len(lines)} words -> {OUT} ({OUT.stat().st_size / 1024:.0f} KB)")


if __name__ == "__main__":
    main()
