"""Work out which colours cover each cat image and write them to tools/colors.txt.

Usage: python tools/image_colors.py path/to/metadata.json [folder to keep the images in]
Needs Pillow and numpy. Downloads each cat image once (about 5 MB in total).
build_index.py adds these colour words to each image's description, so "blue cat" finds
the images that are mostly blue ahead of ones with a small blue detail.
"""
import colorsys
import json
import sys
import tempfile
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np
from PIL import Image

OUT = Path(__file__).with_name("colors.txt")
CAT = "1f431"
MAIN = 0.40  # share of the picture a colour needs to be called its main colour
SOME = 0.09  # share needed to be mentioned at all
SOME_BLACK = 0.16  # eyes, mouths and outlines make every face about a tenth black


def name(r, g, b):
    h, s, v = colorsys.rgb_to_hsv(r / 255, g / 255, b / 255)
    h *= 360
    warm = h < 50 or h >= 345
    if s < 0.13:
        return "white" if v >= 0.86 else "grey" if v >= 0.36 else "black"
    if v < 0.22 or (warm and v < 0.42):
        return "black"  # the dark brown used for eyes, mouths and outlines
    if warm:
        if s < 0.4:
            if v < 0.85:
                return "brown"
            return "pink" if h < 15 or h >= 345 else "cream"
        if v < 0.62 or (10 <= h < 48 and s < 0.66 and v < 0.93):
            return "brown"
        if 10 <= h < 48 and s < 0.5:
            return "cream"
        if h < 20 or h >= 345:
            return "red"
        return "orange" if h < 40 else "yellow"
    if h < 66:
        return "yellow"
    if h < 165:
        return "green"
    if h < 255:
        return "blue"
    if h < 285:
        return "purple"
    if h < 320:
        return "pink" if v >= 0.95 else "purple"
    return "pink" if s < 0.75 or v > 0.9 else "red"


def colours(path):
    """[(share of the visible picture, colour name)], largest first."""
    a = np.asarray(Image.open(path).convert("RGBA"), dtype=np.float64).reshape(-1, 4)
    alpha = a[:, 3] / 255
    keep = alpha > 0.2
    a, alpha = a[keep], alpha[keep]
    # What you would see on a white background, in 32 steps per channel.
    rgb = a[:, :3] * alpha[:, None] + 255 * (1 - alpha[:, None])
    q = (rgb // 8).astype(np.int64)
    key = q[:, 0] * 1024 + q[:, 1] * 32 + q[:, 2]
    sums = np.bincount(key, minlength=32768)  # a faint pixel covers as much as a solid one
    total = sums.sum()
    share = {}
    for k in np.nonzero(sums)[0]:
        n = name((k // 1024) * 8 + 4, (k // 32 % 32) * 8 + 4, (k % 32) * 8 + 4)
        share[n] = share.get(n, 0) + sums[k] / total
    return sorted(((f, n) for n, f in share.items()), reverse=True)


def main():
    data = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))["data"]
    cache = Path(sys.argv[2]) if len(sys.argv) > 2 else Path(tempfile.gettempdir()) / "catkeyboard-images"
    cache.mkdir(parents=True, exist_ok=True)
    items = []
    for versions in data[CAT]["combinations"].values():
        for c in versions:
            if c["isLatest"]:
                other = c["rightEmojiCodepoint"] if c["leftEmojiCodepoint"] == CAT else c["leftEmojiCodepoint"]
                items.append((data[other]["gBoardOrder"], data[other]["alt"], c["gStaticUrl"]))
    items.sort()

    def fetch(item):
        path = cache / (item[1] + ".png")
        if not path.exists():
            path.write_bytes(urllib.request.urlopen(item[2], timeout=30).read())
        return path

    with ThreadPoolExecutor(8) as pool:
        paths = list(pool.map(fetch, items))

    lines = [
        "# Written by image_colors.py from the pixels of each image: main colours; smaller areas.",
        "# Do not edit by hand. build_index.py adds these words to the descriptions in captions.txt.",
    ]
    for (_, alt, _), path in zip(items, paths):
        found = colours(path)
        main_colours = [n for f, n in found if f >= MAIN]
        some = [n for f, n in found if (SOME_BLACK if n == "black" else SOME) <= f < MAIN]
        lines.append(f"cat + {alt}: {' '.join(main_colours)}; {' '.join(some)}")
    OUT.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"{len(items)} images -> {OUT}")


if __name__ == "__main__":
    main()
