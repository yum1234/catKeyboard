"""Distil the CMU Pronouncing Dictionary into tools/homophones.txt: for a word that is said
exactly like a word the search knows, that word. "thrown: throne", "waist: waste",
"mussel: muscle". A real word is not taken for a misspelling, so without this list the
king sits "on a thrown" and nothing is found.

The word meant counts as it is usually said (the first way the dictionary gives), the word
typed in any way it is said: "desert" may be "dessert", but "cause" is not "cars", which
only some say that way. Neither is a word that goes without saying ("for", "which",
"would"). Other endings are left to the apps, which look "mussels" up as "mussel".

Usage: python tools/sounds_alike.py path/to/cmudict.dict
Get the file from https://raw.githubusercontent.com/cmusphinx/cmudict/master/cmudict.dict
(3.6 MB). Its licence is in app/src/main/assets/CMUDICT-LICENSE.txt, which ships with the apps.
Run build_index.py first (this reads the vocabulary from kitchen.bin), then run it again
afterwards to pack homophones.txt into the index.
"""
import re
import sys
from collections import defaultdict
from pathlib import Path

from wordnet_related import INDEX, STOP, read_index

OUT = Path(__file__).with_name("homophones.txt")
COMMON = Path(__file__).with_name("common.txt")
SHORT = 4  # an index word shorter than this is taken only if it is a common word: not "sci", "tai"


OUR = {"", "s", "ed", "ing", "ful", "ite", "ites", "y", "less"}  # as in EmojiIndex.kt and .swift


def spelling(w):
    """One spelling for a word the apps know by two: "colour" is "color", but "mourning" is not "morning"."""
    at = w.rfind("our")
    return w[:at] + "or" + w[at + 3:] if at >= 2 and w[at + 3:] in OUR else w


def main():
    vocab, _, _ = read_index(INDEX)
    common = {w for line in COMMON.read_text(encoding="utf-8").splitlines()
              if not line.startswith("#") for w in line.split()}
    said = defaultdict(list)  # word -> the ways it is said, the usual one first
    for line in Path(sys.argv[1]).read_text(encoding="latin-1").splitlines():
        word, _, sounds = line.partition("#")[0].strip().partition(" ")
        word = re.sub(r"\(\d+\)$", "", word)
        if word.isalpha() and word.isascii() and sounds:
            said[word].append(re.sub(r"\d", "", sounds))  # whichever part is stressed
    meant = defaultdict(set)  # a way of saying -> the index words usually said that way
    for v in vocab:
        if v in said and v not in STOP and len(v) >= (3 if v in common else SHORT):
            meant[said[v][0]].add(v)

    lines = []
    for word in sorted(said):
        if len(word) < 3 or word in STOP:
            continue
        same = sorted({v for way in said[word] for v in meant.get(way, ()) if spelling(v) != spelling(word)})
        if same:
            lines.append(f"{word}: {' '.join(same)}")
    header = [
        "# Written by sounds_alike.py from the CMU Pronouncing Dictionary. Do not edit by hand.",
        "# word: the words the search knows that are said the same",
        "# Copyright (C) 1993-2015 Carnegie Mellon University. All rights reserved.",
        "# Licence: app/src/main/assets/CMUDICT-LICENSE.txt, which ships with the apps.",
    ]
    OUT.write_text("\n".join(header + lines) + "\n", encoding="utf-8")
    print(f"{len(lines)} words -> {OUT} ({OUT.stat().st_size / 1024:.0f} KB)")


if __name__ == "__main__":
    main()
