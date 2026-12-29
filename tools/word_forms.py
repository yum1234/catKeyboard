"""Distil the word forms of WordNet into tools/forms.txt: for a word that is another word in
a form the apps cannot work out from its ending ("ate", "mice", "saddest"), that word.
The apps know "smiles", "smiling" and "smiled" for "smile", and nothing of "ate" for "eat".

Usage: python tools/word_forms.py path/to/WordNet-3.0/dict
This needs WordNet's lists of exceptions (verb.exc, noun.exc, adj.exc), which are in
https://wordnetcode.princeton.edu/3.0/WordNet-3.0.tar.gz (12 MB) and not in the smaller
WNdb-3.0.tar.gz. Run build_index.py and wordnet_related.py first (this reads the vocabulary
from kitchen.bin and the words the dictionary explains from related.txt), then build_index.py
again to pack forms.txt into the index.

Each line is "form: word", and only where the form is hardly ever anything else. WordNet
counts how often each word was met in each sense in a body of text, and that decides it:
- "left" is also a side and "ground" is seldom "grind", so neither is here;
- a form that is often met describing something ("gone", "broken") says what state a thing
  is in, which is what a picture shows, and is left to mean that; so is one met describing
  something at all, if the index describes an image with it ("dying", "worn");
- a form that is a word of its own must be a form of what the other word mostly is: "lit" is
  not "light", which is seldom something done;
- "taxes" is "tax" by its ending before it is "taxis".
The "-er" and "-est" of a describing word are made by rule ("colder", "cutest") and left out
where that is a word of its own ("number" is not more numb, a "dryer" not more dry) or the
word seldom describes (a "gamer" is not more "game").

It also writes tools/derived.txt: for a word the index has nothing for, the words of the
index that WordNet says it is made from, or that are made from it, where no ending the apps
know says so: "judgment: judge", "pride: proud", "argue: argument". Each line is
"word: index word", and the apps take the word for a looser form of that one, as they take
"sleepy" for "sleep". Only a word's two commonest meanings of a kind count on either side,
and a word that is also a thing to see or touch is only taken as something done where the
doing is tied to the thing: a "skier" goes with "ski", but "treatment" is not a "treat",
nor "consolation" a "console". The index word has to be one that is said of
a cat image: a "pianist" is left to mean a musician, since no image has a cat at a piano.
"""
import sys
from pathlib import Path

from wordnet_related import INDEX, STOP, read_index

HERE = Path(__file__).resolve().parent
OUT = HERE / "forms.txt"
DERIVED = HERE / "derived.txt"
RELATED = HERE / "related.txt"
COMMON = HERE / "common.txt"
VOWELS = "aeiou"
# A describing word of two parts takes "-er" and "-est" only with one of these endings
# ("happier", "simpler", "narrower"); otherwise it is "more" and "most", as for longer ones.
SHORT_ENDINGS = ("y", "le", "ow")
KINDS = {"1": "noun", "2": "verb", "3": "adj", "4": "adv", "5": "adj"}
# A form that is a word of its own is still taken for the form when the other word is met
# this many times as often, and at least OFTEN times: "saw" is "see" far more than a tool.
FAR_MORE = 20
OFTEN = 5
SENSES = 2  # how many meanings of a word, commonest first, a derived word may be tied to
# WordNet's numbers for its files of nouns that can be seen and touched: animals, things
# made, parts of the body, food, things found, plants and what things are made of.
SOLID = {5, 6, 8, 13, 17, 20, 27}
LETTERS = {"noun": "n", "verb": "v", "adj": "a", "adv": "r"}


def doubles(s):
    """True for a word like "sad" or "big", whose last letter is doubled before an ending."""
    if len(s) < 3 or s[-1] in VOWELS + "wxy" or s[-2] not in VOWELS or s[-3] in VOWELS:
        return False
    return not any(c in VOWELS for c in s[:-2])


def parts(w):
    """Roughly how many syllables a word has: runs of vowels, without a silent last "e"."""
    runs = sum(1 for n, c in enumerate(w) if c in VOWELS + "y" and (n == 0 or w[n - 1] not in VOWELS + "y"))
    return max(1, runs - (w.endswith("e") and not w.endswith("le") and runs > 1))


def undouble(s):
    return s[:-1] if len(s) > 2 and s[-1] == s[-2] and s[-1] not in VOWELS + "ls" else s


def stems(w):
    """What the apps take a word for by its ending, as keys() in EmojiIndex.kt does:
    "smiling" and "smiled" are "smile", "hopped" is "hop", "tries" is "try"."""
    out = {w}
    n = len(w)
    if n > 4 and w.endswith(("ies", "ied")):
        out.add(w[:-3] + "y")
    if n > 5 and w.endswith("ing"):
        out |= ({w[:-3], undouble(w[:-3])} if not doubles(w[:-3]) else set()) | {w[:-3] + "e"}
    if n > 4 and w.endswith("ed"):
        out |= ({w[:-2], undouble(w[:-2])} if not doubles(w[:-2]) else set()) | {w[:-1]}
    if n > 4 and w.endswith("es") and (w[-3] in "sxzo" or w[-4:-2] in ("ch", "sh")):
        out.add(w[:-2])
    if n > 3 and w.endswith("s") and not w.endswith("ss"):
        out.add(w[:-1])
    return out


def looser(w):
    """What the apps take a word for more loosely, as keys() in EmojiIndex.kt does:
    "sleepy" is "sleep", "happily" is "happy"."""
    out = set()
    n = len(w)
    if n > 5 and w.endswith("ily"):
        out.add(w[:-3] + "y")
    elif n > 5 and w.endswith("ly"):
        out.add(w[:-2])
    if n > 4 and w.endswith("y") and w[-2] not in VOWELS:
        out |= {w[:-1], undouble(w[:-1]), w[:-1] + "e"}
    return out


def degrees(w):
    """The "-er" and "-est" of a describing word: cute -> cuter, cutest; happy -> happier."""
    if w.endswith("e"):
        return [w + "r", w + "st"]
    if w.endswith("y") and w[-2] not in VOWELS:
        return [w[:-1] + "ier", w[:-1] + "iest"]
    stem = w + w[-1] if doubles(w) else w
    return [stem + "er", stem + "est"]


def main():
    wn = Path(sys.argv[1])
    of_cats = set()  # the words said of some cat image
    vocab, _, _ = read_index(INDEX, of_cats)
    explained = {line.partition(":")[0] for line in RELATED.read_text(encoding="utf-8").splitlines()
                 if line and not line.startswith("#")}
    common = {w for line in COMMON.read_text(encoding="utf-8").splitlines() if not line.startswith("#") for w in line.split()}
    lemmas = {}  # word -> the kinds of word it is: noun, verb, adj, adv
    senses = {}  # (word, kind) -> its meanings (WordNet's numbers for them), commonest first
    for pos in ("noun", "verb", "adj", "adv"):
        for line in (wn / f"index.{pos}").read_text(encoding="latin-1").splitlines():
            if not line.startswith(" "):
                f = line.split()
                lemmas.setdefault(f[0], set()).add(pos)
                senses[f[0], pos] = f[-int(f[2]):]

    met = {}  # (word, kind) -> how often it was met as a word of its own
    for line in (wn / "index.sense").read_text(encoding="latin-1").splitlines():
        key, _, _, times = line.split()
        word, _, rest = key.partition("%")
        met[word, KINDS[rest[0]]] = met.get((word, KINDS[rest[0]]), 0) + int(times)

    def own(form, kinds=("noun", "verb", "adj", "adv")):
        """How often a form was met as a word of its own, of these kinds."""
        return sum(met.get((form, kind), 0) for kind in kinds)

    known = {stem for word in vocab for stem in stems(word)}

    def plain(w):
        return w.isalpha() and w.isascii() and w.islower() and w not in STOP

    def leads(w):
        """True for a word the search can do something with."""
        return w in known or w in explained

    def mostly(word, pos):
        """True for a word that is this kind of word at least half the times it was met."""
        kinds = ("adj", "adv") if pos == "adj" else (pos,)
        return 2 * own(word, kinds) >= own(word)

    def state(form):
        """True for a form that says what state a thing is in, which is what a picture
        shows: one often met describing something ("gone", "broken"), or met so at all
        when the index describes an image with it ("dying", "worn")."""
        times = own(form, ("adj", "adv"))
        return times >= OFTEN or (times > 0 and form in vocab)

    forms = {}  # form -> the words it is a form of, each with the kind of word that is
    for pos in ("verb", "noun", "adj"):
        for line in (wn / f"{pos}.exc").read_text(encoding="latin-1").splitlines():
            form, *words = line.split()
            for word in words:
                # Not a word that goes without saying ("was: be"), nor a form the apps work out.
                if plain(form) and plain(word) and len(form) > 2 and word not in stems(form):
                    forms.setdefault(form, {}).setdefault(word, pos)
    for word, kinds in lemmas.items():
        if not plain(word) or len(word) < 3:
            continue
        men = word[:-3] + "men"
        if "noun" in kinds and word.endswith("man") and men not in forms and men not in lemmas:
            forms[men] = {word: "noun"}  # "snowmen": the list has far from all of them
        if "adj" in kinds and (word in vocab or word in common) and (
                parts(word) == 1 or (parts(word) == 2 and word.endswith(SHORT_ENDINGS))):
            for form in degrees(word):
                forms.setdefault(form, {}).setdefault(word, "adj")

    lines = []
    for form in sorted(forms):
        words = []
        for word, pos in forms[form].items():
            times = met.get((word, pos), 0)
            if not leads(word):
                continue
            if any(own(stem) > times for stem in stems(form) - {form}):
                continue  # "taxes" is "tax" before it is "taxis"
            if pos == "adj":
                # "Smaller" is in the dictionary as a describing word, and is still only
                # the form. Not so a "dryer", nor "better", which is also to improve; and
                # a "gamer" is not more "game", which is seldom a describing word.
                if lemmas.get(form, set()) <= {"adj", "adv"} and (form.endswith("est") or mostly(word, pos)):
                    words.append(word)
            elif form not in lemmas or (not state(form) and mostly(word, pos)
                                        and times >= max(OFTEN, FAR_MORE * own(form))):
                # No word of its own ("flew"), or hardly ever ("saw" is "see" far more than
                # a tool), no state ("gone" is not "go"), and a form of what that word
                # mostly is ("lit" is not "light", which is seldom something done).
                words.append(word)
        if words:
            lines.append(f"{form}: {' '.join(words)}")
    header = [
        "# Written by word_forms.py from WordNet 3.0. Do not edit by hand.",
        "# form: the word it is a form of",
        "# WordNet 3.0 Copyright 2006 by Princeton University. All rights reserved.",
        "# Licence: app/src/main/assets/WORDNET-LICENSE.txt, which ships with the apps.",
    ]
    OUT.write_text("\n".join(header + lines) + "\n", encoding="utf-8")
    print(f"{len(lines)} forms -> {OUT} ({OUT.stat().st_size / 1024:.0f} KB)")

    # Words made from other words: "judgment" from "judge", "pride" and "proud".
    reached = {key for word in vocab for stem in stems(word) for key in {stem} | looser(stem)}

    def has(w):
        """True for a word the apps already take for a word of the index."""
        return any(key in reached for stem in stems(w) for key in {stem} | looser(stem))

    synsets = {}  # (kind, WordNet's number) -> its words, and what each is tied to
    for pos in ("noun", "verb", "adj", "adv"):
        for line in (wn / f"data.{pos}").read_text(encoding="latin-1").splitlines():
            if line.startswith("  "):
                continue
            f = line.partition(" | ")[0].split()
            count = int(f[3], 16)
            words = [f[4 + 2 * n].lower().split("(")[0] for n in range(count)]
            at = 4 + 2 * count
            synsets[pos, f[0]] = (words, [f[at + 1 + 4 * n: at + 5 + 4 * n] for n in range(int(f[at]))], int(f[1]))
    kinds = {"n": "noun", "v": "verb", "a": "adj", "s": "adj", "r": "adv"}

    def pairs(pos, offset):
        """What the words of a meaning are made from or into: (word, other word, its kind, its meaning)."""
        words, ties, _ = synsets[pos, offset]
        for symbol, to, to_kind, which in ties:
            if symbol == "+" and which != "0000":
                yield (words[int(which[:2], 16) - 1], synsets[kinds[to_kind], to][0][int(which[2:], 16) - 1],
                       kinds[to_kind], to)

    def meant(word, pos, offset):
        """True if the word is searched in this meaning. A word that is also a thing to see
        or touch is searched as something done only where the doing is tied to the thing:
        to "ski" is to use a ski, but to "treat" someone is no treat to eat, and to
        "console" them no games console."""
        if pos != "verb" or "noun" not in lemmas[word]:
            return True
        if any(a == word and b == word and b_pos != "verb" and to in senses[word, b_pos][:SENSES]
               for a, b, b_pos, to in pairs(pos, offset)):
            return True
        return synsets["noun", senses[word, "noun"][0]][2] not in SOLID

    derived = {}  # word -> the index words it is made from, or that are made from it
    for pos, offset in sorted(synsets):
        for base, word, to_pos, to in pairs(pos, offset):
            if not (plain(base) and plain(word)) or base == word or len(base) < 3 or len(word) < 4:
                continue
            if base not in of_cats or has(word):
                continue  # not "pianist: piano", for the piano that no image has a cat with
            if offset not in senses[base, pos][:SENSES] or to not in senses[word, to_pos][:SENSES]:
                continue
            if meant(base, pos, offset) and meant(word, to_pos, to) and base not in derived.setdefault(word, []):
                derived[word].append(base)
    lines = [f"{word}: {' '.join(bases)}" for word, bases in sorted(derived.items()) if bases]
    header[1] = "# word: the words of the index it is made from, or that are made from it"
    header[0] = "# Written by word_forms.py from WordNet 3.0. Do not edit by hand."
    DERIVED.write_text("\n".join(header + lines) + "\n", encoding="utf-8")
    print(f"{len(lines)} derived words -> {DERIVED} ({DERIVED.stat().st_size / 1024:.0f} KB)")


if __name__ == "__main__":
    main()
