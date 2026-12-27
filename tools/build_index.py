"""Pack emoji-kitchen-backend's ~100 MB metadata.json into app/src/main/assets/kitchen.bin.

Usage: python tools/build_index.py path/to/metadata.json
Source: https://raw.githubusercontent.com/xsalazar/emoji-kitchen-backend/main/app/metadata.json
The layout is read by EmojiIndex.kt and EmojiIndex.swift (big-endian, strings are u16 length
+ ASCII). Also packs looks.txt, captions.txt, colors.txt, associations.txt, synonyms.txt,
related.txt and nearby.txt from this folder.
"""
import json
import struct
import sys
from pathlib import Path

LOOKS = Path(__file__).with_name("looks.txt")
CAPTIONS = Path(__file__).with_name("captions.txt")
COLORS = Path(__file__).with_name("colors.txt")
ASSOCIATIONS = Path(__file__).with_name("associations.txt")
SYNONYMS = Path(__file__).with_name("synonyms.txt")
RELATED = Path(__file__).with_name("related.txt")
NEARBY = Path(__file__).with_name("nearby.txt")
OUT = Path(__file__).resolve().parent.parent / "app/src/main/assets/kitchen.bin"
BASE = "https://www.gstatic.com/android/keyboard/emojikitchen"


def url(date, left, right):
    l, r = ("u" + c.replace("-", "-u") for c in (left, right))
    return f"{BASE}/{date}/{l}/{l}_{r}.png"


def text(s):
    b = s.encode("ascii", "ignore")
    return struct.pack(">H", len(b)) + b


data = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))["data"]
emojis = sorted(data.values(), key=lambda e: e["gBoardOrder"])
index = {e["emojiCodepoint"]: i for i, e in enumerate(emojis)}

looks = {}
for line in LOOKS.read_text(encoding="utf-8").splitlines():
    if line and not line.startswith("#"):
        name, words = line.split(":", 1)
        looks[name] = words.split()
unknown = looks.keys() - {e["alt"] for e in emojis}
if unknown:
    sys.exit(f"looks.txt names emojis that don't exist: {sorted(unknown)}")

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

out = bytearray(b"CKB4")
out += struct.pack(">H", len(dates)) + b"".join(text(d) for d in dates)
out += struct.pack(">H", len(emojis))
for e in emojis:
    out += text(e["emojiCodepoint"]) + text(e["alt"].lower())
    out += text("|".join(dict.fromkeys([k.lower() for k in e["keywords"]] + looks.get(e["alt"], []))))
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
for row, colours in entries(COLORS).items():
    if row not in captions:
        continue
    seen, _, extra = captions[row].partition(";")
    main, _, some = colours.partition(";")
    # "blue cat" as its own phrase, so a search for it prefers images that are mostly blue.
    seen = ", ".join([seen.strip()] + [f"{c} cat" for c in main.split()])
    captions[row] = f"{seen}; {extra.strip()} {some.strip()}".strip()
# Each description becomes "what is seen; other words for it; what it brings to mind".
associations = entries(ASSOCIATIONS)
if associations.keys() - captions.keys():
    sys.exit("associations.txt names an image that captions.txt does not describe")
out += struct.pack(">I", len(captions))
for i, words in captions.items():
    out += struct.pack(">I", i) + text(f"{words}; {associations.get(i, '').replace(';', ' ')}".strip())

groups = [" ".join(line.split()) for line in SYNONYMS.read_text(encoding="utf-8").splitlines()
          if line.strip() and not line.startswith("#")]
out += struct.pack(">H", len(groups)) + b"".join(text(g) for g in groups)

# Words related to words the index does not know, as sorted lines the apps search in place:
# "word:same;kind of;looser;definition;goes with". The first four come from the dictionary
# (related.txt), the last from word vectors (nearby.txt).
related = {}
for path, first in ((RELATED, 0), (NEARBY, 4)):
    if not path.exists():
        continue
    for line in path.read_text(encoding="utf-8").splitlines():
        if line and not line.startswith("#"):
            word, _, rest = line.partition(": ")
            tiers = related.setdefault(word, [""] * 5)
            for n, tier in enumerate(rest.split(";")):
                tiers[first + n] = tier.strip()
blob = "".join(f"{word}:{';'.join(related[word]).rstrip(';')}\n" for word in sorted(related)).encode("ascii")
out += struct.pack(">I", len(blob)) + blob
OUT.write_bytes(out)
print(f"{len(emojis)} emojis, {len(rows)} combinations, {len(captions)} captions, "
      f"{len(associations)} with associations, {len(groups)} synonym groups, "
      f"{len(related)} related words, {len(out) / 1024:.0f} KB")
