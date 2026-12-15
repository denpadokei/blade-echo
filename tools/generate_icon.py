"""Generate icon.ico for 刃響 — BLADE ECHO (deterministic, no randomness).

Visual identity follows icon.svg: ink/deep-indigo field, crimson moon,
pale-gold diagonal katana slash with an echo trail, and white slash marks.
Each icon size is drawn natively on a pixel grid (hard edges, "pixel-ish")
so small sizes stay crisp.

Usage:
    python tools/generate_icon.py
Output:
    icon.ico at the project root with sizes 16, 24, 32, 48, 64, 128, 256.
"""

from __future__ import annotations

import os
import sys

from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_PATH = os.path.join(ROOT, "icon.ico")

SIZES = [16, 24, 32, 48, 64, 128, 256]

# Palette (matches icon.svg)
INDIGO = (11, 14, 26, 255)        # #0b0e1a
BORDER = (27, 34, 56, 255)        # #1b2238
CRIMSON = (226, 59, 78, 255)      # #e23b4e
CRIMSON_HI = (255, 107, 120, 255) # #ff6b78
GOLD = (242, 210, 138, 255)       # #f2d28a
GOLD_HI = (255, 246, 220, 255)    # #fff6dc
GOLD_LO = (185, 138, 58, 255)     # #b98a3a
WHITE = (242, 234, 215, 255)      # #f2ead7

# Logical canvas is 128x128 (same coordinate space as icon.svg).
LOGICAL = 128.0


def _quad(p0, p1, p2, steps=24):
    pts = []
    for i in range(steps + 1):
        t = i / steps
        u = 1.0 - t
        x = u * u * p0[0] + 2 * u * t * p1[0] + t * t * p2[0]
        y = u * u * p0[1] + 2 * u * t * p1[1] + t * t * p2[1]
        pts.append((x, y))
    return pts


def _draw_icon(size: int) -> Image.Image:
    s = size / LOGICAL
    # Draw at 4x super-sampled? No: hard pixel edges requested, so draw natively
    # but at large sizes use a tiny amount of internal detail via scaled coords.
    img = Image.new("RGBA", (size, size), INDIGO)
    px = ImageDraw.Draw(img)

    def P(x, y):
        return (x * s, y * s)

    def rect(x0, y0, x1, y1, fill):
        px.rectangle([x0 * s, y0 * s, max(x0 * s, x1 * s - 1), max(y0 * s, y1 * s - 1)], fill=fill)

    # Frame border
    bw = max(1, round(3 * s))
    px.rectangle([0, 0, size - 1, size - 1], outline=BORDER, width=bw)

    # Echo trail behind the slash (faint gold)
    echo = [P(24, 120), P(34, 122), P(124, 30)]
    echo = _quad((24, 120), (94, 104), (124, 30)) + _quad((124, 30), (100, 96), (34, 122))
    echo_layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    ImageDraw.Draw(echo_layer).polygon([P(x, y) for (x, y) in echo], fill=(242, 210, 138, 72))
    img = Image.alpha_composite(img, echo_layer)
    px = ImageDraw.Draw(img)

    # Crimson moon: outer faint ring, disc, highlight crescent
    cx, cy, r = 84.0, 44.0, 27.0
    px.ellipse([(cx - r - 4) * s, (cy - r - 4) * s, (cx + r + 4) * s, (cy + r + 4) * s],
               outline=(226, 59, 78, 140), width=max(1, round(2 * s)))
    px.ellipse([(cx - r) * s, (cy - r) * s, (cx + r) * s, (cy + r) * s], fill=CRIMSON)
    hi = [(62, 28), (64, 24), (68, 21), (74, 19), (80, 18.5), (86, 19), (92, 21), (97, 24), (101, 27), (104, 26),
          (100, 32), (94, 38), (86, 44), (78, 48), (72, 50), (68, 46), (65, 40), (63, 34)]
    hi_layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    ImageDraw.Draw(hi_layer).polygon([P(x, y) for (x, y) in hi], fill=(255, 107, 120, 120))
    img = Image.alpha_composite(img, hi_layer)
    px = ImageDraw.Draw(img)

    # Pale-gold katana slash
    top_edge = _quad((8, 110), (80, 94), (118, 10))
    bottom_edge = _quad((118, 10), (60, 64), (8, 110))
    slash = top_edge + bottom_edge
    px.polygon([P(x, y) for (x, y) in slash], fill=GOLD)

    # Slash core highlight and lower rim
    core = _quad((22, 104), (72, 86), (106, 34))
    px.line([P(x, y) for (x, y) in core], fill=GOLD_HI, width=max(1, round(2.6 * s)))
    rim = _quad((12, 108), (78, 93), (116, 14))
    px.line([P(x, y) for (x, y) in rim], fill=(185, 138, 58, 178), width=max(1, round(1.5 * s)))

    # Spark flecks (diamonds) along the cut
    def diamond(cx_, cy_, half, fill):
        half = max(half, 0.6)
        px.polygon([P(cx_, cy_ - half), P(cx_ + half, cy_), P(cx_, cy_ + half), P(cx_ - half, cy_)], fill=fill)

    for (sx, sy, hh, col) in [(96, 24, 2.6, GOLD), (57.5, 67.5, 2.0, GOLD_HI), (35.5, 89.5, 2.0, GOLD)]:
        diamond(sx, sy, hh, col)

    # White slash marks (stylised 刃), top-left. Simplified at tiny sizes.
    lw = max(1, round(2.6 * s))
    if size >= 32:
        strokes = [
            ((14, 24), (34, 21)),
            ((25, 15), (24, 40)),
            ((24, 40), (23.5, 44)),
            ((23.5, 44), (21, 46.5)),
            ((21, 46.5), (16, 46)),
            ((37, 22), (42, 30)),
            ((42, 30), (42, 37)),
            ((42, 37), (38, 45)),
            ((31, 30), (40, 31)),
        ]
        for a, b in strokes:
            px.line([P(*a), P(*b)], fill=WHITE, width=lw)
        # small tick marks below
        extra = [((14, 54), (20, 50)), ((16, 62), (24, 58))]
        for a, b in extra:
            px.line([P(*a), P(*b)], fill=(242, 234, 215, 215), width=max(1, round(2 * s)))
    else:
        # 16/24 px: bolder, fewer marks so they read as slash strokes
        px.line([P(13, 23), P(35, 20)], fill=WHITE, width=lw)
        px.line([P(25, 14), P(24, 44)], fill=WHITE, width=lw)
        px.line([P(37, 21), P(41, 33)], fill=WHITE, width=lw)
        px.line([P(41, 33), P(37, 45)], fill=WHITE, width=lw)

    return img.convert("RGBA")


def main() -> int:
    images = {size: _draw_icon(size) for size in SIZES}
    base = images[256]
    # Pillow's ICO writer accepts append_images that carry their own sizes.
    append = [images[s] for s in SIZES if s != 256]
    base.save(OUT_PATH, format="ICO", sizes=[(s, s) for s in SIZES], append_images=append)
    print(f"wrote {OUT_PATH} ({os.path.getsize(OUT_PATH)} bytes)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
