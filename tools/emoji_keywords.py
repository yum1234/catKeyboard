"""Collect the words Unicode lists for each emoji into tools/keywords.txt, so a search can use
them too: "bae", "yikes", "nectarine". Every image made from the emoji gets them.

Usage: python tools/emoji_keywords.py annotations.json
Get the file from
https://cdn.jsdelivr.net/npm/cldr-annotations-full/annotations/en/annotations.json
It is Unicode CLDR's English annotations, the lists that phone keyboards search, under the
Unicode License V3 (app/src/main/assets/UNICODE-LICENSE.txt). Run build_index.py first (this
reads which emojis there are from kitchen.bin), and again afterwards to pack keywords.txt
into the index.
"""
import json
import re
import struct
import sys
import unicodedata
from pathlib import Path

INDEX = Path(__file__).resolve().parent.parent / "app/src/main/assets/kitchen.bin"
OUT = Path(__file__).with_name("keywords.txt")


def emojis(path):
    """(code, name) of each emoji in the index."""
    b = path.read_bytes()
    pos = 4

    def u16():
        nonlocal pos
        v = struct.unpack_from(">H", b, pos)[0]
        pos += 2
        return v

    def s():
        nonlocal pos
        n = u16()
        v = b[pos:pos + n].decode("ascii")
        pos += n
        return v

    for _ in range(u16()):
        s()
    out = []
    for _ in range(u16()):
        code, name = s(), s()
        s()
        out.append((code, name))
    return out


def code(emoji):
    return "-".join(f"{ord(c):x}" for c in emoji if ord(c) != 0xFE0F)


def plain(phrase):
    """A keyword in the letters a search is typed in, or "" if it has others."""
    phrase = unicodedata.normalize("NFKD", phrase.lower().replace("\u2019", "").replace("'", ""))
    phrase = "".join(c for c in phrase if not unicodedata.combining(c))
    phrase = " ".join(re.sub(r"[_\-\u2013]", " ", phrase).split())
    if not re.fullmatch(r"[a-z0-9 ]+", phrase) or len(phrase) < 2:
        return ""
    return phrase


def main():
    found = {}  # emoji code -> keywords
    for path in sys.argv[1:]:
        data = json.loads(Path(path).read_text(encoding="utf-8"))
        if "annotations" in data:  # CLDR: {"default": keywords, "tts": [name]}
            data = {e: v.get("tts", []) + v.get("default", []) for e, v in data["annotations"]["annotations"].items()}
        for emoji, keywords in data.items():
            found.setdefault(code(emoji), []).extend(keywords)
    lines, total = [], 0
    for c, name in emojis(INDEX):
        keywords = list(dict.fromkeys(k for k in map(plain, found.get(c.replace("-fe0f", ""), [])) if k))
        if keywords:
            lines.append(f"{name}: {', '.join(keywords)}")
            total += len(keywords)
    OUT.write_text(
        "# Words that Unicode lists for each emoji: CLDR annotations, Copyright Unicode, Inc., under\n"
        "# the Unicode License V3 (app/src/main/assets/UNICODE-LICENSE.txt). Written by\n"
        "# emoji_keywords.py; do not edit by hand, put your own words in looks.txt.\n"
        "# One line per emoji: its name, then the keywords.\n"
        + "\n".join(lines) + "\n", encoding="utf-8", newline="\n")
    print(f"{len(lines)} emojis, {total} keywords")


if __name__ == "__main__":
    main()
