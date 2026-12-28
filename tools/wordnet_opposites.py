"""List the opposites Princeton WordNet gives for common words, as tools/opposites.txt.

Usage: python tools/wordnet_opposites.py path/to/WNdb-3.0/dict
Get the database from https://wordnetcode.princeton.edu/3.0/WNdb-3.0.tar.gz (10 MB).
Run common_words.py first: only words in common.txt are listed.

Each line is "word: opposite opposite", the opposite of the word's most common meaning first.
build_index.py turns "awake: asleep" into what "not awake" means, so that "cat not awake" finds
the sleeping cat instead of every cat that is not described as awake.

Only words that say how something is have such an opposite here: describing words, a verb that is
not also a thing ("agree", but not "fire", whose opposite is "hire"), and the names of feelings,
states, qualities, events and times ("joy", "day"). "Not a bear" is every other animal, not a bull.
"""
import sys
from collections import defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
COMMON = HERE / "common.txt"
OUT = HERE / "opposites.txt"
MOST = 3  # opposites kept for a word
SENSES = 2  # how many of a word's meanings to look at, for each part of speech
ABSTRACT = {"07", "11", "12", "26", "28"}  # WordNet's files of nouns for qualities, events, feelings, states, times

# Opposites that are true of some meaning nobody searching for a picture has in mind.
NOT_THESE = {
    ("right", "left"), ("left", "right"), ("fair", "dark"), ("fair", "foul"), ("well", "badly"),
    ("cool", "warm"), ("man", "civilian"), ("good", "evil"), ("free", "blocked"), ("hard", "easy"),
    ("light", "heavy"), ("old", "young"), ("back", "front"), ("back", "veer"), ("back", "advance"),
    ("black", "white"), ("white", "black"), ("left", "center"), ("cool", "heat"), ("first", "last"),
    ("safe", "out"), ("calm", "stormy"), ("loud", "soft"), ("out", "safe"), ("hungry", "thirsty"),
    ("gross", "net"), ("net", "gross"), ("piano", "forte"),
}


def main():
    wn = Path(sys.argv[1])
    common = {}  # word -> how common it is, 0 the most
    for line in COMMON.read_text(encoding="utf-8").splitlines():
        for w in "" if line.startswith("#") else line.split():
            common[w] = len(common)
    place = {}  # (part of speech, synset, word) -> how common that meaning of the word is
    synsets = {}  # (part of speech, synset) -> its words, in order
    found = defaultdict(dict)  # word -> opposite -> the best place of a meaning that has it
    order = ("adj", "a"), ("verb", "v"), ("noun", "n"), ("adv", "r")
    kinds = defaultdict(set)  # word -> the parts of speech it can be
    files = {}  # (part of speech, synset) -> the file WordNet keeps the meaning in
    for kind, (name, pos) in enumerate(order):
        for line in (wn / f"index.{name}").read_text(encoding="latin-1").splitlines():
            if not line.startswith("  "):
                f = line.split()
                kinds[f[0]].add(pos)
                for n, offset in enumerate(f[-int(f[2]):]):
                    place[(pos, offset, f[0])] = n * len(order) + kind
    pointers = []
    for name, pos in order:
        for line in (wn / f"data.{name}").read_text(encoding="latin-1").splitlines():
            if line.startswith("  "):
                continue
            f = line.partition(" | ")[0].split()
            count = int(f[3], 16)
            words = [f[4 + 2 * i].split("(")[0] for i in range(count)]
            synsets[(pos, f[0])] = words
            files[(pos, f[0])] = f[1]
            p = 4 + 2 * count
            for i in range(int(f[p])):
                symbol, offset, other, link = f[p + 1 + 4 * i: p + 5 + 4 * i]
                if symbol == "!" and link != "0000":
                    pointers.append((pos, f[0], int(link[:2], 16) - 1, "a" if other == "s" else other,
                                     offset, int(link[2:], 16) - 1))
    for pos, offset, n, other, target, m in pointers:
        word, opposite = synsets[(pos, offset)][n], synsets[(other, target)][m]
        at = place.get((pos, offset, word), 99)
        if pos == "v" and kinds[word] & {"n", "a"} or pos == "n" and (
                files[(pos, offset)] not in ABSTRACT or kinds[word] & {"v", "a"}):
            continue
        if (word in common and word.isalpha() and opposite.isalpha() and opposite.islower()
                and at < SENSES * len(order) and (word, opposite) not in NOT_THESE):
            found[word][opposite] = min(at, found[word].get(opposite, at))
    lines = []
    for word in sorted(found):
        # "noisy" says more than "unquiet": words in common use, if it has any such opposite
        usual = [o for o in found[word] if o in common] or list(found[word])
        usual.sort(key=lambda o: (found[word][o], common.get(o, len(common)), o))
        lines.append(f"{word}: {' '.join(usual[:MOST])}")
    OUT.write_text(
        "# Written by wordnet_opposites.py from WordNet 3.0: the opposites of common words. Do not edit by hand.\n"
        "# build_index.py reads \"awake: asleep\" as what \"not awake\" means.\n"
        "# WordNet 3.0 Copyright 2006 by Princeton University. All rights reserved.\n"
        "# Licence: app/src/main/assets/WORDNET-LICENSE.txt, which ships with the apps.\n"
        + "\n".join(lines) + "\n", encoding="utf-8", newline="\n")
    print(f"{len(lines)} words with opposites, {OUT.stat().st_size // 1024} KB")


if __name__ == "__main__":
    main()
