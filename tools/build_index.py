"""Pack emoji-kitchen-backend's ~100 MB metadata.json into app/src/main/assets/kitchen.bin.

Usage: python tools/build_index.py path/to/metadata.json
Source: https://raw.githubusercontent.com/xsalazar/emoji-kitchen-backend/main/app/metadata.json
The layout is read by EmojiIndex.kt and EmojiIndex.swift (big-endian, strings are u16 length
+ ASCII). The last part, which images are like which, is worked out here from the other
files. Also packs looks.txt, keywords.txt, captions.txt, colors.txt, kinds.txt,
associations.txt, facts.txt, synonyms.txt, sayings.txt, related.txt, nearby.txt, common.txt,
opposites.txt, homophones.txt, forms.txt and derived.txt from this folder.
"""
import itertools
import json
import math
import re
import struct
import sys
import unicodedata
from pathlib import Path

LOOKS = Path(__file__).with_name("looks.txt")
KEYWORDS = Path(__file__).with_name("keywords.txt")
CAPTIONS = Path(__file__).with_name("captions.txt")
COLORS = Path(__file__).with_name("colors.txt")
KINDS = Path(__file__).with_name("kinds.txt")
ASSOCIATIONS = Path(__file__).with_name("associations.txt")
FACTS = Path(__file__).with_name("facts.txt")
SYNONYMS = Path(__file__).with_name("synonyms.txt")
SAYINGS = Path(__file__).with_name("sayings.txt")
MEANT = 6  # a saying that fits more images than this is about a kind of image, not one
PHRASE_WORDS = 8  # the longest saying the apps look for: PHRASE_WORDS in EmojiIndex.kt and .swift
COMMON = 40  # a word in more descriptions than this ("cat", "eyes") leads nowhere in particular
RELATED = Path(__file__).with_name("related.txt")
NEARBY = Path(__file__).with_name("nearby.txt")
ALIKE = 1  # the vectors' closest words go with the "kind of" words
COMMON_WORDS = Path(__file__).with_name("common.txt")
HOMOPHONES = Path(__file__).with_name("homophones.txt")
OPPOSITES = Path(__file__).with_name("opposites.txt")
FORMS = Path(__file__).with_name("forms.txt")
DERIVED = Path(__file__).with_name("derived.txt")
LIKE = 30  # how many images are listed as like each described image, for "show similar"
# What makes two described images alike, and how much each counts: being of a kind (a group of
# kinds.txt, or the group Unicode puts the emoji in), then the words they share.
ALIKE_BY = {"kind": 1.5, "seen": 1.0, "same": 0.6, "extra": 0.5, "name": 0.5,
            "mind": 0.3, "colour": 0.3, "category": 0.3}
DULL = set("a an the with and of on in its it is to as at by for from cat cats face head s t".split())
OUT = Path(__file__).resolve().parent.parent / "app/src/main/assets/kitchen.bin"
BASE = "https://www.gstatic.com/android/keyboard/emojikitchen"


def url(date, left, right):
    l, r = ("u" + c.replace("-", "-u") for c in (left, right))
    return f"{BASE}/{date}/{l}/{l}_{r}.png"


def split(s):
    """The words of a text, as the apps split a search."""
    return [w for w in re.split(r"[^a-z0-9]+", s.lower().replace("'", "").replace("\u2019", "")) if w]


def each(said):
    """The sayings of a line. "very, so * sad, blue" is each of the first with each of the second."""
    return [" ".join(words) for words in itertools.product(*(part.split(",") for part in said.split("*")))]


# A saying from the other side: whoever asks "when someone ate your food" means "ate my food",
# and "you are so tired" is "im so tired". Not for two words: "i do" is a wedding and "you do"
# is the start of anything, as "im in" is a yes and "you are in" is not.
OTHER = {"my": "your", "your": "my", "i": "you", "me": "you", "im": "youre", "ive": "youve",
         "myself": "yourself", "yourself": "myself"}


def other_side(saying):
    """The saying as the other person would say it, or nothing if it is the same either way."""
    words = " ".join(split(saying)).replace("i am ", "im ").split()
    turned = [OTHER.get(w, w) for w in words]
    if turned == words or len(words) < 3:
        return []
    said = " ".join(turned)
    return [said] + ([said.replace("youre", "you are")] if "youre" in turned else [])


def text(s):
    # An accented letter is kept as the letter: "crêpe" is "crepe", not "crpe".
    b = unicodedata.normalize("NFKD", s).encode("ascii", "ignore")
    return struct.pack(">H", len(b)) + b


data = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))["data"]
emojis = sorted(data.values(), key=lambda e: e["gBoardOrder"])
index = {e["emojiCodepoint"]: i for i, e in enumerate(emojis)}

looks = {}
for line in LOOKS.read_text(encoding="utf-8").splitlines():
    if line and not line.startswith("#"):
        name, words = line.split(":", 1)
        if name in looks:
            sys.exit(f"looks.txt has {name} twice")
        looks[name] = words.split()
unknown = looks.keys() - {e["alt"] for e in emojis}
if unknown:
    sys.exit(f"looks.txt names emojis that don't exist: {sorted(unknown)}")
# Every word for an emoji: the ones it came with, ours, and the ones other projects list.
keywords = {e["alt"]: [k.lower() for k in e["keywords"]] + looks.get(e["alt"], []) for e in emojis}
if KEYWORDS.exists():
    for line in KEYWORDS.read_text(encoding="utf-8").splitlines():
        if line and not line.startswith("#"):
            name, _, more = line.partition(":")
            if name not in keywords:
                sys.exit(f"keywords.txt names an emoji that doesn't exist: {name}")
            keywords[name] += [k.strip() for k in more.split(",")]

combos = {}
for e in emojis:
    for versions in e["combinations"].values():
        for c in versions:
            if not c["isLatest"]:
                continue
            l, r = c["leftEmojiCodepoint"], c["rightEmojiCodepoint"]
            if url(c["date"], l, r) != c["gStaticUrl"]:
                sys.exit(f"URL does not follow the expected pattern: {c['gStaticUrl']}")
            pair = tuple(sorted((index[l], index[r])))
            if pair not in combos or c["date"] > combos[pair][2]:
                combos[pair] = (index[l], index[r], c["date"])

rows = sorted(combos.values())
dates = sorted({r[2] for r in rows})
date_index = {d: i for i, d in enumerate(dates)}

out = bytearray(b"CKB7")
out += struct.pack(">H", len(dates)) + b"".join(text(d) for d in dates)
out += struct.pack(">H", len(emojis))
for e in emojis:
    out += text(e["emojiCodepoint"]) + text(e["alt"].lower())
    out += text("|".join(dict.fromkeys(keywords[e["alt"]])))
out += struct.pack(">I", len(rows))
out += struct.pack(f">{len(rows)}H", *(r[0] for r in rows))
out += struct.pack(f">{len(rows)}H", *(r[1] for r in rows))
out += bytes(date_index[r[2]] for r in rows)

by_name = {e["alt"]: i for i, e in enumerate(emojis)}
row_index = {frozenset(row[:2]): i for i, row in enumerate(rows)}


def entries(path):
    """{row: text} for a file of "name + name: text" lines."""
    found = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        if line and not line.startswith("#"):
            pair, words = line.split(":", 1)
            # A bad name or a pair with no image raises KeyError here.
            row = row_index[frozenset(by_name[n] for n in pair.split(" + "))]
            if row in found:
                sys.exit(f"{path.name} describes {pair} twice")
            found[row] = words.strip()
    return found


captions = entries(CAPTIONS)
for row, words in captions.items():
    if words.count(";") != 1:
        sys.exit(f"Description needs exactly one ';': {words}")
pictured = dict(captions)  # as written, before the colours are added
coloured = entries(COLORS)
for row, colours in coloured.items():
    if row not in captions:
        continue
    seen, _, extra = captions[row].partition(";")
    main, _, some = colours.partition(";")
    # "blue cat" as its own phrase, so a search for it prefers images that are mostly blue.
    seen = ", ".join([seen.strip()] + [f"{c} cat" for c in main.split()])
    captions[row] = f"{seen}; {extra.strip()} {some.strip()}".strip()
# Words shared by a whole group of cat images: "animal", "whole body", "line drawing".
kinds = {}
group_of = {}  # "on_its_head" -> the images of the group that lists "on its head"
every_group = []  # the images of each line of kinds.txt
for line in KINDS.read_text(encoding="utf-8").splitlines():
    if line and not line.startswith("#"):
        words, names = line.split(":")
        members = [row_index[frozenset((by_name["cat"], by_name[name]))] for name in names.split()]
        every_group.append(members)
        if words.startswith("@"):  # only a name for sayings.txt to point at: no words of its own
            group_of[words.strip()[1:]] = members
            continue
        for row in members:
            kinds[row] = f"{kinds[row]}, {words.strip()}" if row in kinds else words.strip()
        for phrase in words.split(","):
            group_of.setdefault("_".join(phrase.split()), members)
if kinds.keys() - captions.keys():
    sys.exit("kinds.txt names an image that captions.txt does not describe")
# The images that are mostly one colour are a group as well, for the shades of it in
# sayings.txt to point at: "navy blue" and "baby blue" are @mostly_blue.
for row, colours in coloured.items():
    if row in captions:
        for colour in colours.partition(";")[0].split():
            group_of.setdefault(f"mostly_{colour}", []).append(row)
# Each description becomes "what is seen; other words for it; what it brings to mind; its groups".
associations = entries(ASSOCIATIONS)
if associations.keys() - captions.keys():
    sys.exit("associations.txt names an image that captions.txt does not describe")
# What people say the thing in an image does and is used for (facts.txt, from ConceptNet) is
# searched like what the image brings to mind. Sayings and the images that are alike go by
# the words written for the image alone, since the facts of a thing say more than the picture.
facts = entries(FACTS) if FACTS.exists() else {}
if facts.keys() - captions.keys():
    sys.exit("facts.txt names an image that captions.txt does not describe")
# Of a fact, only the words the index has without it are used. A word new to the index is no
# longer looked up in the dictionary: "chemicals" finds the test tube by way of "chemistry",
# and would stop if the one fact that paint has chemicals in it made it a word of the paint cat.
written = set(split(" ".join(line for line in SYNONYMS.read_text(encoding="utf-8").splitlines()
                             if not line.startswith("#"))))
for e in emojis:
    written.update(split(e["alt"]), split(" ".join(keywords[e["alt"]])))
for i, words in captions.items():
    written.update(split(f"{words} {associations.get(i, '')} {kinds.get(i, '')}"))
mind = {i: " ".join([associations.get(i, "").replace(";", " ")]
                    + [w for w in facts.get(i, "").split() if w in written]).strip() for i in captions}
# Each described image also gets a word of its own that nobody types ("0catrocket0"), for the
# sayings that mean that one image to point at. The digits keep it from having other forms.
own_word = {i: "0" + "".join(split(emojis[rows[i][0]]["alt"]) + split(emojis[rows[i][1]]["alt"])) + "0"
            for i in captions}
# A group that a saying points at ("something on its head: @on_its_head") gets such a word
# too, shared by its images, since a saying may only name a few images one by one.
pointed = sorted({t[1:] for line in SAYINGS.read_text(encoding="utf-8").splitlines()
                  if line and not line.startswith("#") for t in line.rpartition(":")[2].split() if t[0] == "@"})
if set(pointed) - group_of.keys():
    sys.exit(f"sayings.txt points at groups kinds.txt does not have: {' '.join(set(pointed) - group_of.keys())}")
group_word = {g: f"0kind{g.replace('_', '')}0" for g in pointed}
shared = {}
for g in pointed:
    for row in group_of[g]:
        shared[row] = f"{shared.get(row, '')}, {group_word[g]}"
out += struct.pack(">I", len(captions))
for i, words in captions.items():
    seen, _, extra = words.partition(";")
    out += struct.pack(">I", i) + text(f"{seen.strip()}, {own_word[i]}{shared.get(i, '')}; {extra.strip()}; "
                                       f"{mind[i]}; {kinds.get(i, '')}".strip())

groups = [" ".join(line.split()) for line in SYNONYMS.read_text(encoding="utf-8").splitlines()
          if line.strip() and not line.startswith("#")]
out += struct.pack(">H", len(groups)) + b"".join(text(g) for g in groups)

# Words related to words and phrases the index does not know, as sorted lines the apps search
# in place: "word:same;kind of;looser;definition;goes with;images;said the same". A phrase has
# "_" between its words. The first four come from the dictionary (related.txt), the fifth from
# word vectors (nearby.txt), the sixth from sayings.txt: the own words of the images a saying means, best
# first, with "=" in front of one that is as good as the one before it, and "-" before them
# all if the saying is small talk; "!" alone there says that the phrase ("not awake") means
# whatever the words listed as the same ("asleep") mean, which the apps then look up as if
# they had been typed. A common word (common.txt) that the dictionary and the
# sayings have nothing for gets "+" as what it means the same as, which tells the apps that
# it is a word: "less" and "using" are then not taken for "legs" and "sing" misspelt.
# A common word that they do have something for gets "*" in front of what it means the same
# as, and is as little taken for another: "depth" is not "death", nor "hell" "hello".
# A seventh part, where there is one, has the words that are said just like the word.
related = {}
unsure = set()
# A word that says by its ending what is missing ("wingless", "cloudless") is no word for that
# thing. The vectors put it right next to wings, so for something a picture can show they are
# not asked, and no list may lead from such a word to the thing itself ("carless: car").
shown = set(split(" ".join(e["alt"] for e in emojis) + " " + " ".join(w.partition(";")[0] for w in pictured.values())))
shown |= {w[:-1] for w in shown if w.endswith("s")}


def missing(word):
    """The thing a word says is not there, if the word says so: "wing" for "wingless"."""
    return word[:-4] if word.endswith("less") and len(word) > 6 and "_" not in word else ""


def form_of(word, stem):
    return word.startswith(stem) and len(word) - len(stem) <= 3


for path, first in ((RELATED, 0), (NEARBY, 4)):
    if not path.exists():
        continue
    for line in path.read_text(encoding="utf-8").splitlines():
        if line and not line.startswith("#"):
            word, _, rest = line.partition(": ")
            stem = missing(word)
            if stem:
                if path == NEARBY and stem in shown:
                    continue
                rest = ";".join(" ".join(w for w in tier.split() if not form_of(w, stem)) for tier in rest.split(";"))
                # One explained only by another such word ("wingless: flightless") is left to the apps,
                # which read it as "without wings" when what is missing is something a picture shows.
                if stem in shown and all(missing(w) for w in rest.replace(";", " ").split()):
                    if "--loose" in sys.argv and rest.strip("; "):
                        print("left to the apps:", word, rest)
                    continue
                if not rest.strip("; "):
                    continue
            tiers = related.setdefault(word, [""] * 6)
            if path == NEARBY and ";" in rest:
                # the vectors' closest words are as good as the dictionary's: "brekkie; lunch"
                alike, _, rest = rest.partition(";")
                if not any(tiers[:4]):
                    unsure.add(word)  # still a word that only the vectors have
                tiers[ALIKE] = " ".join(dict.fromkeys(tiers[ALIKE].split() + alike.split()))
            if first + rest.count(";") > 4:
                sys.exit(f"{path.name} has too many parts for {word}")
            for n, tier in enumerate(rest.split(";")):
                tiers[first + n] = tier.strip()
# Sayings and names go in front of what the dictionary has for the same phrase.
vocabulary = set(split(" ".join(groups)))
for e in emojis:
    vocabulary.update(split(e["alt"]), split(" ".join(keywords[e["alt"]])))
for i, words in captions.items():
    vocabulary.update(split(f"{words} {mind[i]} {kinds.get(i, '')}"))
sayings = skipped = 0
lines = [line.partition(":") for line in SAYINGS.read_text(encoding="utf-8").splitlines()
         if line and not line.startswith("#")]
for said, _, targets in lines:
    if not targets.split():
        sys.exit(f"sayings.txt has a line that points at nothing: {said[:60]}")
    for saying in each(said):
        if len(split(saying)) > PHRASE_WORDS:  # the apps would never look for it
            sys.exit(f"sayings.txt has a saying of more than {PHRASE_WORDS} words: {saying.strip()}")
# Small talk: a line that points at "-" lists what is said about no image ("right now", "i
# think"). The apps leave those out of a search when something else in it describes the image.
small = {"_".join(split(saying)) for said, _, targets in lines if targets.split() == ["-"] for saying in each(said)}
# Doubt said last: a line that points at "--" lists what is said about no image only at the
# end of a search ("cat with a hat i forget"); anywhere else it is the description, if it
# means an image on another line ("cat i forgot my keys").
said_last = {"_".join(split(saying)) for said, _, targets in lines if targets.split() == ["--"] for saying in each(said)}
said_last -= small
lines = [line for line in lines if line[2].split() not in (["-"], ["--"])]
# Each saying is also there as the other person says it, unless that is a saying already.
written_sayings = small | said_last | {"_".join(split(saying)) for said, _, _ in lines for saying in each(said)}


def every(said):
    out = each(said)
    for saying in each(said):
        for turned in other_side(saying):
            key = "_".join(split(turned))
            if key not in written_sayings and key not in related and len(split(turned)) <= PHRASE_WORDS:
                written_sayings.add(key)
                out.append(turned)
    return out


unknown = sorted({t for _, _, targets in lines for t in targets.split() if t[0] not in "=@"} - vocabulary)
if unknown:
    sys.exit(f"sayings.txt points at words the index does not have: {' '.join(unknown)}")
# A saying means the images it names ("=cold_face"); or the images named by the words it points
# at ("bear"); or else the images whose descriptions have every one of those words. With a few
# such images, it points at them by their own words, then at the words for images like them.
# If there are none or many, the word fewest descriptions have counts most.
has = {}  # row -> every word that describes it
named = {}  # row -> the words of its name, leaving out "cat"
for i, words in captions.items():
    has[i] = set(split(f"{words} {associations.get(i, '')} {kinds.get(i, '')}"))
    pair = [emojis[n] for n in rows[i][:2]]
    for e in pair:
        has[i].update(split(e["alt"]), split(" ".join(keywords[e["alt"]])))
    named[i] = [w for e in pair if e["alt"] != "cat" for w in split(e["alt"])] or ["cat"]
image = {"_".join(words): i for i, words in named.items()}
described = {}  # word -> how many descriptions have it
for words in has.values():
    for w in words:
        described[w] = described.get(w, 0) + 1
loose = []
places = {}  # saying -> the images it means, each with its place among them
for said, _, targets in lines:
    if "@" in targets:  # a whole group of images, each as good as the next
        if any(t[0] != "@" for t in targets.split()):
            sys.exit(f"sayings.txt mixes groups with other things for: {said[:60]}")
        for saying in every(said):
            key = "_".join(split(saying))
            related.setdefault(key, [""] * 6)
            for t in targets.split():
                places.setdefault(key, {})[group_word[t[1:]]] = 0
            sayings += 1
        continue
    exact = [t[1:] for t in targets.split() if t[0] == "="]
    targets = [t for t in targets.split() if t[0] != "="]
    if set(exact) - image.keys():
        sys.exit(f"sayings.txt names images that are not described: {' '.join(set(exact) - image.keys())}")
    if len(exact) > MEANT:
        sys.exit(f"sayings.txt names more than {MEANT} images for: {said[:60]}")
    meant = ([image[name] for name in exact] or [i for i in has if named[i] == targets]
             or [i for i in has if set(named[i]).issuperset(targets)]
             or [i for i in has if has[i].issuperset(targets)])
    if len(meant) != 1 and not exact:  # listed by --loose, to check the words say what was meant
        names = " ".join("_".join(named[i]) for i in meant[:MEANT + 1])
        loose.append(f"{len(meant)} images ({names}): {said[:40]}: {' '.join(targets)}")
    if 1 <= len(meant) <= MEANT:
        first, rest, images = [], targets, [own_word[i] for i in meant]
    else:
        images = []
        targets = sorted(targets, key=lambda t: described.get(t, 0))
        first, rest = targets[:1], targets[1:]
    rest = [t for t in rest if described.get(t, 0) <= COMMON]
    for saying in every(said):
        key = "_".join(split(saying))
        plain = "_" not in key and key in described
        if not key or (plain and not exact):
            skipped += 1  # one word that descriptions already have needs no help
            if "--loose" in sys.argv and key:
                loose.append(f"left out, a description has the word: {key}: {' '.join(targets)}")
            continue
        if "--loose" in sys.argv and "_" not in key and key in vocabulary:
            loose.append(f"known word: {key}: {' '.join(targets)}")
        tiers = related.setdefault(key, [""] * 6)
        if not plain:  # for a word in descriptions, only the images the saying names are new
            tiers[0] = " ".join(dict.fromkeys(first + tiers[0].split()))
            tiers[1] = " ".join(dict.fromkeys(rest + tiers[1].split()))
        # Images named with "=" come in the order they are named. Images found by their words
        # are as good as each other, and as good as the first one another line names.
        for n, word in enumerate(images):
            place = n if exact else 0
            places.setdefault(key, {})[word] = min(place, places.get(key, {}).get(word, place))
        sayings += 1
for key, found in places.items():
    last, words = None, []
    for word, place in sorted(found.items(), key=lambda t: t[1]):
        words.append(("=" if place == last else "") + word)
        last = place
    related[key][5] = " ".join(words)
for mark, keys in (("-", small), ("--", said_last)):  # in front of the images, if the saying also means some
    for key in keys - {""}:
        tiers = related.setdefault(key, [""] * 6)
        tiers[5] = f"{mark} {tiers[5]}".strip()
common = {word for line in (COMMON_WORDS.read_text(encoding="utf-8").splitlines() if COMMON_WORDS.exists() else ())
          if not line.startswith("#") for word in line.split()}
# What "not" in front of a word means. A saying may say so ("not smiling"), and then "not smile"
# ("doesnt smile") means the same. Otherwise it is what the opposite of the word means
# (opposites.txt): "not awake" is "asleep", and "not well" whatever the index has for "ill".
for key in [k for k in related if k.startswith("not_") and k.endswith("ing") and k.count("_") == 1]:
    stem = key[:-3]
    for base in (stem, stem + "e", stem[:-1] if stem[-1:] == stem[-2:-1] else stem):
        if base[4:] in common | vocabulary:
            related.setdefault(base, list(related[key]))
            break
opposites = 0
for line in OPPOSITES.read_text(encoding="utf-8").splitlines() if OPPOSITES.exists() else ():
    word, _, others = line.partition(": ")
    key = f"not_{word}"
    if line.startswith("#") or not others or key in related:
        continue
    # "!" where a saying has its images: the apps then look up the words as if they were typed
    others = [other for other in others.split() if other in vocabulary or any(related.get(other, ""))]
    if others:
        related[key] = [" ".join(others), "", "", "", "", "!"]
        opposites += 1
# A real word that is said just like a word the index has (homophones.txt: "thrown" for
# "throne", "waist" for "waste") is no misspelling for the apps to mend, so the word it sounds
# like is the seventh part of its line. Only for a word some list has: any other is found by
# its sound in the apps already.
def stems(w):
    """What a word may be a regular form of: "rapping" -> rapp, rappe, rap."""
    out = []
    for end in ("s", "es", "ed", "d", "ing"):
        stem = w[:-len(end)]
        if w.endswith(end) and len(stem) > 2:
            out += [stem, stem + "e"] if end == "ing" else [stem]
            if end in ("ed", "ing") and stem[-1] == stem[-2]:
                out.append(stem[:-1])
    return out


sounds = dict(line.split(": ") for line in (HOMOPHONES.read_text(encoding="utf-8").splitlines() if HOMOPHONES.exists() else ())
              if not line.startswith("#"))
sounds = {word: same for word, same in sounds.items() if word in vocabulary or word in related or word in common}
# A saying with such a word in place of one of its own is still that saying: "peak a boo",
# "good mourning", "bare with me". Not small talk, which would take a real word out of a search.
heard = {}  # a word of the index -> the words that are said like it
for word, same in sounds.items():
    if word in common or word in vocabulary:  # a word that is typed: "bare", not "khat" for "cat"
        for other in same.split():
            heard.setdefault(other, []).append(word)
misheard = 0
for key in sorted(k for k in written_sayings - small if "_" in k and k in related):
    words = key.split("_")
    for n, w in enumerate(words):
        for other in heard.get(w, ()):
            turned = "_".join(words[:n] + [other] + words[n + 1:])
            if turned not in related:
                related[turned] = list(related[key])
                misheard += 1
# A word with a line of its own takes the sounds of the word it is a form of, which the apps
# would not come to: "rapping" is a knock to the dictionary, and "wrapping" to whoever says it.
for word in [w for w in related if len(w) > 4 and "_" not in w and w not in sounds]:
    same = next((sounds[stem] for stem in stems(word) if stem in sounds), "")
    if same:
        sounds[word] = same
for word, same in sounds.items():
    related.setdefault(word, [""] * 6).append(same)

plain = usual = 0
for word in sorted(common - vocabulary):
    if missing(word) in shown and word not in related:
        continue  # "hatless": the apps read it as "without a hat"
    tiers = related.setdefault(word, [""] * 6)
    if (word in unsure or not any(tiers[:4])) and not tiers[5]:
        tiers[0] = "+"
        plain += 1
    else:
        # One that a list explains is as little a misspelling: a "president" is no "present".
        tiers[0] = f"* {tiers[0]}".strip()
        usual += 1
if "--loose" in sys.argv:
    print("\n".join(loose))
blob = "".join(f"{word}:{';'.join(related[word]).rstrip(';')}\n" for word in sorted(related)).encode("ascii")
out += struct.pack(">I", len(blob)) + blob

# Images like each other, for "show similar": for each described image, in the order of the
# descriptions above, a byte that says how many follow and then the places of the described
# images most like it, closest first. Each image is a list of what it has (its groups, the
# words of its description, its colours), where a thing that few images have counts for more,
# and two images are as alike as those lists are.
traits = {i: {} for i in captions}


def note(i, thing, by):
    if i in traits:
        traits[i][thing] = max(traits[i].get(thing, 0), ALIKE_BY[by])


same = {}  # word -> the lines of synonyms.txt it is in
for n, group in enumerate(groups):
    for w in group.split():
        same.setdefault(w, []).append(n)
for i, words in pictured.items():
    for part, by in zip(words.split(";"), ("seen", "extra")):
        for w in split(part):
            if w not in DULL:
                note(i, f"word {w}", by)
                for n in same.get(w, ()):
                    note(i, f"same {n}", "same")
    for w in split(associations.get(i, "")):
        note(i, f"word {w}", "mind")
    for w in split(coloured.get(i, "").partition(";")[0]):
        note(i, f"colour {w}", "colour")
    for e in {emojis[n]["alt"]: emojis[n] for n in rows[i][:2]}.values():
        if e["alt"] != "cat" or rows[i][0] == rows[i][1]:
            for w in split(e["alt"]):
                if w not in DULL:
                    note(i, f"word {w}", "name")
            note(i, f"unicode {e['subcategory']}", "kind")
            note(i, f"unicode all {e['category']}", "category")
for n, members in enumerate(every_group):
    for i in members:
        note(i, f"kind {n}", "kind")
held = {}  # thing -> how many images have it
for things in traits.values():
    for thing in things:
        held[thing] = held.get(thing, 0) + 1
weight = {i: {thing: by * math.log(len(traits) / held[thing]) for thing, by in things.items() if held[thing] > 1}
          for i, things in traits.items()}
length = {i: math.sqrt(sum(v * v for v in things.values())) or 1 for i, things in weight.items()}
spot = {i: k for k, i in enumerate(captions)}
for i in captions:
    mine = weight[i]
    near = sorted((-round(sum(v * weight[j][t] for t, v in mine.items() if t in weight[j]) / (length[i] * length[j]), 6),
                   spot[j]) for j in captions if j != i)[:LIKE]
    near = [k for score, k in near if score < 0]
    out += bytes([len(near)]) + struct.pack(f">{len(near)}H", *near)

# Forms of a word that no ending gives away (forms.txt: "ate" is "eat", "mice" are "mouse",
# "saddest" is "sad"), one to a line: the form, then the words it is a form of. The apps take
# such a form as they take "eats" and "eating". A word made from another (derived.txt:
# "judgment" from "judge", "pride" and "proud") is on the same lines with "~" before the
# other word, and is taken more loosely, as "sleepy" is for "sleep".
def listed(path):
    lines = path.read_text(encoding="utf-8").splitlines() if path.exists() else ()
    return {word: rest.split() for word, _, rest in (line.partition(":") for line in lines
                                                     if line and not line.startswith("#"))}


forms = listed(FORMS)
derived = listed(DERIVED)
for word, bases in derived.items():
    forms.setdefault(word, []).extend("~" + base for base in bases)
blob = "".join(f"{word} {' '.join(bases)}\n" for word, bases in sorted(forms.items())).encode("ascii")
out += struct.pack(">I", len(blob)) + blob
OUT.write_bytes(out)
print(f"{len(emojis)} emojis, {len(rows)} combinations, {len(captions)} captions, "
      f"{len(associations)} with associations, {len(facts)} with facts, {len(groups)} synonym groups, "
      f"{sayings} sayings ({skipped} more left out: one word that a description already has), "
      f"{len(small)} of small talk, {opposites} opposites, {plain} plain words and {usual} more that are explained, {len(sounds)} said like another and {misheard} sayings with one, "
      f"{len(related)} related words and phrases, {len(forms) - len(derived.keys() - listed(FORMS).keys())} forms, "
      f"{len(derived)} derived words, {len(out) / 1024:.0f} KB")
