"""List common English words in tools/common.txt, so the search can tell a word it has
nothing for ("less", "using", "skin") from a misspelling of one it has ("legs", "sing", "skis").

Usage: python tools/common_words.py glove-wiki-gigaword-300.gz path/to/WNdb-3.0/dict
The first file is only read for which words are common, since it lists them most common
first (public domain; the address is in vector_related.py). The second is WordNet 3.0, as
for wordnet_related.py: it says which of them are words, not names or abbreviations.
Run build_index.py afterwards to pack the list into the index.
"""
import gzip
import sys
from pathlib import Path

OUT = Path(__file__).with_name("common.txt")
WORDS = 20_000  # how many of the most common words to look at
ALWAYS = 3000  # the first few are words whatever WordNet says: it has no "would", "their", "took"

# Endings a dictionary form may have taken, and what stood in their place.
ENDINGS = {
    "noun": [("s", ""), ("ses", "s"), ("xes", "x"), ("zes", "z"), ("ches", "ch"), ("shes", "sh"), ("men", "man"), ("ies", "y")],
    "verb": [("s", ""), ("ies", "y"), ("es", "e"), ("es", ""), ("ed", "e"), ("ed", ""), ("ied", "y"), ("ing", "e"), ("ing", "")],
    "adj": [("er", ""), ("est", ""), ("er", "e"), ("est", "e"), ("ier", "y"), ("iest", "y")],
}
DOUBLED = {"verb": ("ed", "ing"), "adj": ("er", "est")}  # "dropped", "running", "bigger"


def main():
    wn = Path(sys.argv[2])
    lemmas = {}  # kind of word -> its dictionary forms, as WordNet writes them in lower case
    for kind in ("noun", "verb", "adj", "adv"):
        found = set()
        # A data line is "offset file type count word 0 word 0 ... pointers | gloss"; a word
        # written with a capital there ("Lyon", "Hugo") is a name.
        with open(wn / f"data.{kind}", encoding="utf-8") as f:
            for line in f:
                if line.startswith(" "):
                    continue
                parts = line.split(" ")
                for k in range(int(parts[3], 16)):
                    word = parts[4 + 2 * k].partition("(")[0]
                    if word.islower() and word.isalpha():
                        found.add(word)
        lemmas[kind] = found
    def word(w):
        if any(w in found for found in lemmas.values()):
            return True
        for kind, endings in ENDINGS.items():
            for ending, instead in endings:
                if w.endswith(ending) and w[: len(w) - len(ending)] + instead in lemmas[kind]:
                    return True
        for kind, endings in DOUBLED.items():
            for ending in endings:
                stem = w[: len(w) - len(ending)]
                if w.endswith(ending) and len(stem) > 2 and stem[-1] == stem[-2] and stem[:-1] in lemmas[kind]:
                    return True
        return False

    out = []
    seen = 0
    opener = gzip.open if sys.argv[1].endswith(".gz") else open
    with opener(sys.argv[1], "rt", encoding="utf-8") as f:
        for line in f:
            w = line.partition(" ")[0].strip()
            if not (w.isascii() and w.isalpha() and w.islower()):
                continue  # also the "400000 300" that the vectors begin with
            seen += 1
            if seen > WORDS:
                break
            if seen <= ALWAYS or word(w):
                out.append(w)
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("# Written by common_words.py: common English words, most common first, from the word\n")
        f.write("# order of the GloVe vectors (public domain) and the words of WordNet 3.0. Do not edit by hand.\n")
        f.write("# WordNet 3.0 Copyright 2006 by Princeton University. All rights reserved.\n")
        f.write("# Licence: app/src/main/assets/WORDNET-LICENSE.txt, which ships with the apps.\n")
        for k in range(0, len(out), 12):
            f.write(" ".join(out[k:k + 12]) + "\n")
    print(f"{len(out)} words of the {WORDS} most common")


if __name__ == "__main__":
    main()
