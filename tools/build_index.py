"""Pack emoji-kitchen-backend's ~100 MB metadata.json into app/src/main/assets/kitchen.bin.

Usage: python tools/build_index.py path/to/metadata.json
Source: https://raw.githubusercontent.com/xsalazar/emoji-kitchen-backend/main/app/metadata.json
The layout is read by EmojiIndex.kt (big-endian, strings are u16 length + ASCII).
"""
import json
import struct
import sys
from pathlib import Path

LOOKS = Path(__file__).with_name("looks.txt")
CAPTIONS = Path(__file__).with_name("captions.txt")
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

out = bytearray(b"CKB2")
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
captions = {}
for line in CAPTIONS.read_text(encoding="utf-8").splitlines():
    if line and not line.startswith("#"):
        pair, words = line.split(":", 1)
        # A bad name or a pair with no image raises KeyError here.
        captions[row_index[frozenset(by_name[n] for n in pair.split(" + "))]] = words.strip()
out += struct.pack(">I", len(captions))
for i, words in captions.items():
    out += struct.pack(">I", i) + text(words)
OUT.write_bytes(out)
print(f"{len(emojis)} emojis, {len(rows)} combinations, {len(captions)} captions, {len(out) / 1024:.0f} KB")
