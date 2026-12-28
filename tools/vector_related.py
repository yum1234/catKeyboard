"""Distil word vectors into tools/nearby.txt: for words the search does not know, the words
it does know that go with them. A dictionary links words that mean the same; this links
words that belong together: "barista: coffee espresso latte", "lasso: rope loop cowboy".

Usage: python tools/vector_related.py numberbatch-en-19.08.txt.gz glove-wiki-gigaword-300.gz
The vectors are ConceptNet Numberbatch (325 MB), which know what things are used for and
found with as well as which words share sentences:
https://conceptnet.s3.amazonaws.com/downloads/2019/numberbatch/numberbatch-en-19.08.txt.gz
They are under CC BY-SA 4.0, so nearby.txt is too (app/src/main/assets/NUMBERBATCH-LICENSE.txt).
The second file (376 MB) is only read for which words are common, since it lists them most
common first:
https://github.com/RaRe-Technologies/gensim-data/releases/download/glove-wiki-gigaword-300/glove-wiki-gigaword-300.gz
Given that file alone, the vectors in it are used instead, as before: they are in the public
domain, and find about one word in thirty fewer.
Run build_index.py first (this reads the vocabulary from kitchen.bin), then run it again
afterwards to pack nearby.txt into the index. Needs numpy.
"""
import gzip
import sys
from pathlib import Path

import numpy as np

from wordnet_related import GENERIC, INDEX, STOP, forms, read_index

OUT = Path(__file__).with_name("nearby.txt")
WORDS = 150_000  # how many of the most common words to give an entry
CLOSE = 0.36  # least likeness (cosine) for a known word to count as going with a word
MOST = 4  # known words kept per word
COMMON = 15  # a known word in this many descriptions says too little to be worth pointing at


def main():
    vocab, specific, used = read_index(INDEX)
    common = None  # None: the vectors themselves list words most common first
    if len(sys.argv) > 2:
        common = set()
        with gzip.open(sys.argv[2], "rt", encoding="utf-8") as f:
            next(f)
            for line in f:
                word = line.partition(" ")[0]
                if word.isascii() and word.isalpha() and len(word) > 2:
                    common.add(word)
                    if len(common) == WORDS:
                        break
        common |= vocab
    words, rows = [], []
    with gzip.open(sys.argv[1], "rt", encoding="utf-8") as f:
        next(f)  # "400000 300"
        for line in f:
            word, _, rest = line.partition(" ")
            if word.isascii() and word.isalpha() and len(word) > 2 and (common is None or word in common):
                words.append(word)
                rows.append(np.array(rest.split(), dtype=np.float32))
                if common is None and len(words) == WORDS:
                    break
    vectors = np.vstack(rows)
    vectors /= np.linalg.norm(vectors, axis=1, keepdims=True)
    at = {w: i for i, w in enumerate(words)}

    targets = sorted(w for w in specific if w in at and w not in GENERIC and w not in STOP and used[w] < COMMON)
    target_vectors = vectors[[at[w] for w in targets]]
    lines = []
    for start in range(0, len(words), 4096):
        chunk = words[start:start + 4096]
        likeness = vectors[start:start + 4096] @ target_vectors.T
        best = np.argsort(-likeness, axis=1)[:, :MOST + 4]
        for n, word in enumerate(chunk):
            if word in STOP or word in GENERIC or not forms(word).isdisjoint(vocab):
                continue  # the search already finds a word it knows
            found = []
            for t in best[n]:
                target = targets[t]
                if likeness[n, t] < CLOSE or len(found) == MOST:
                    break
                if target not in forms(word) and word not in forms(target):
                    found.append(target)
            if found:
                lines.append(f"{word}: {' '.join(found)}")
    header = [
        "# Written by vector_related.py from GloVe word vectors (Pennington, Socher and Manning,",
        "# 2014; Wikipedia 2014 + Gigaword 5), which are in the public domain (PDDL 1.0).",
        "# word: known words that turn up in the same sentences, closest first. Do not edit by hand.",
    ] if common is None else [
        "# Written by vector_related.py from ConceptNet Numberbatch 19.08 by Luminoso Technologies,",
        "# Inc. (Speer, Chin and Havasi, 2017), and so under CC BY-SA 4.0 as that is:",
        "# https://creativecommons.org/licenses/by-sa/4.0/",
        "# word: known words that go with it, closest first. Do not edit by hand.",
    ]
    OUT.write_text("\n".join(header + sorted(lines)) + "\n", encoding="utf-8")
    print(f"{len(lines)} words -> {OUT} ({OUT.stat().st_size / 1024:.0f} KB)")


if __name__ == "__main__":
    main()
