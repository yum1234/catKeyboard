"""Distil GloVe word vectors into tools/nearby.txt: for words the search does not know,
the words it does know that turn up in the same sentences. A dictionary links words that
mean the same; this links words that go together: "barista: coffee espresso latte".

Usage: python tools/vector_related.py path/to/glove-wiki-gigaword-300.gz
Get the vectors (376 MB) from
https://github.com/RaRe-Technologies/gensim-data/releases/download/glove-wiki-gigaword-300/glove-wiki-gigaword-300.gz
Run build_index.py first (this reads the vocabulary from kitchen.bin), then run it again
afterwards to pack nearby.txt into the index. Needs numpy.
"""
import gzip
import sys
from pathlib import Path

import numpy as np

from wordnet_related import GENERIC, INDEX, STOP, forms, read_index

OUT = Path(__file__).with_name("nearby.txt")
WORDS = 150_000  # the vectors list words most common first: how many to give an entry
CLOSE = 0.36  # least likeness (cosine) for a known word to count as going with a word
MOST = 4  # known words kept per word
COMMON = 15  # a known word in this many descriptions says too little to be worth pointing at


def main():
    vocab, specific, used = read_index(INDEX)
    words, rows = [], []
    with gzip.open(sys.argv[1], "rt", encoding="utf-8") as f:
        next(f)  # "400000 300"
        for line in f:
            word, _, rest = line.partition(" ")
            if word.isascii() and word.isalpha() and len(word) > 2:
                words.append(word)
                rows.append(np.array(rest.split(), dtype=np.float32))
                if len(words) == WORDS:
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
    ]
    OUT.write_text("\n".join(header + sorted(lines)) + "\n", encoding="utf-8")
    print(f"{len(lines)} words -> {OUT} ({OUT.stat().st_size / 1024:.0f} KB)")


if __name__ == "__main__":
    main()
