#!/usr/bin/env python3
"""Blade Echo — background art generator.

Standalone, deterministic pixel-art background generator for
"刃響 — BLADE ECHO" (Godot 4.7.2).

Outputs (under assets/bg/):
  <theme>_sky|far|mid|near.png  640x360 RGBA (sky opaque, others transparent)
  <theme>_floor.png             64x64 RGBA opaque, horizontally seamless
  title_bg.png / dojo_bg.png / result_bg.png  640x360 RGBA opaque
and review sheets docs/bg_preview.png + docs/bg_preview_seams.png.

Run from the repository root:  python tools/generate_backgrounds.py
Only numpy + Pillow are required. No per-pixel Python loops on full frames:
gradients/dithering are vectorised, shapes are stamped through local masks.
"""
from __future__ import annotations

import math
import os
import sys
import time

import numpy as np
from PIL import Image, ImageDraw, ImageFont

W, H = 640, 360
GROUND_Y = 252.0          # world surface (y=0) appears here on screen (camera y=-72)
MID_BASE_Y = 244          # mid layer ground band top
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
BG_DIR = os.path.join(ROOT, "assets", "bg")
DOCS_DIR = os.path.join(ROOT, "docs")
THEMES = ("bamboo", "castle", "ice", "storm", "citadel")

# ---------------------------------------------------------------------------
# Small colour utilities
# ---------------------------------------------------------------------------


def to_rgb(c):
    """Accept '#rrggbb' or an (r,g,b) tuple (floats 0..255)."""
    if isinstance(c, str):
        s = c.lstrip("#")
        return np.array([int(s[0:2], 16), int(s[2:4], 16), int(s[4:6], 16)], dtype=np.float32)
    if isinstance(c, np.ndarray):
        return c.astype(np.float32)
    return np.array(c[:3], dtype=np.float32)


def mix(a, b, t):
    return to_rgb(a) * (1.0 - t) + to_rgb(b) * t


def lighten(c, t):
    return to_rgb(c) * (1.0 - t) + 255.0 * t


def darken(c, t):
    return to_rgb(c) * (1.0 - t)


# ---------------------------------------------------------------------------
# Ordered dithering matrices
# ---------------------------------------------------------------------------


def _bayer(n):
    if n == 1:
        return np.zeros((1, 1), dtype=np.int32)
    b = _bayer(n // 2)
    return np.block([[4 * b, 4 * b + 2], [4 * b + 3, 4 * b + 1]])


class _Bayer:
    def __init__(self, n):
        self.n = n
        self.m = ((_bayer(n).astype(np.float32) + 0.5) / float(n * n)).astype(np.float32)

    def sub(self, x0, y0, w, h):
        n = self.n
        xs = np.arange(x0, x0 + w, dtype=np.int32) % n
        ys = np.arange(y0, y0 + h, dtype=np.int32) % n
        return self.m[np.ix_(ys, xs)]


BAYER4 = _Bayer(4)
BAYER8 = _Bayer(8)


def dither_region(cv, x0, y0, cov, color, alpha=1.0, M=BAYER4, wrap=None):
    """Stamp a flat colour where an ordered-dither threshold passes `cov` (0..1)."""
    cov = np.asarray(cov, dtype=np.float32)
    h, w = cov.shape
    b = M.sub(x0, y0, w, h)
    mask = (cov > b).astype(np.float32)
    cv.over_mask(x0, y0, mask, color, alpha, wrap)


def radial_cov(cx, cy, r_in, r_out, power=1.6, max_cov=1.0, bbox=None):
    """Coverage field for a radial falloff: 1 inside r_in, 0 outside r_out."""
    if bbox is None:
        x0 = int(math.floor(cx - r_out))
        x1 = int(math.ceil(cx + r_out))
        y0 = int(math.floor(cy - r_out))
        y1 = int(math.ceil(cy + r_out))
    else:
        x0, y0, x1, y1 = bbox
    X = np.arange(x0, x1, dtype=np.float32) + 0.5
    Y = np.arange(y0, y1, dtype=np.float32) + 0.5
    DX = X[None, :] - cx
    DY = Y[:, None] - cy
    d = np.sqrt(DX * DX + DY * DY)
    if r_out <= r_in + 1e-3:
        cov = (d <= r_in).astype(np.float32) * max_cov
    else:
        t = np.clip((r_out - d) / float(r_out - r_in), 0.0, 1.0)
        cov = (t ** power) * max_cov
    return x0, y0, cov


def dither_glow(cv, cx, cy, r_in, r_out, color, alpha=1.0, power=1.8, M=BAYER4, wrap=None):
    x0, y0, cov = radial_cov(cx, cy, r_in, r_out, power)
    dither_region(cv, x0, y0, cov, color, alpha, M, wrap)


# ---------------------------------------------------------------------------
# Canvas (premultiplied float RGBA, 0..255 units)
# ---------------------------------------------------------------------------


def _poly_mask(pts):
    xs = [p[0] for p in pts]
    ys = [p[1] for p in pts]
    x0 = int(math.floor(min(xs)))
    y0 = int(math.floor(min(ys)))
    x1 = int(math.ceil(max(xs))) + 1
    y1 = int(math.ceil(max(ys))) + 1
    w = max(1, x1 - x0)
    h = max(1, y1 - y0)
    img = Image.new("L", (w, h), 0)
    ImageDraw.Draw(img).polygon([(float(px) - x0, float(py) - y0) for px, py in pts], fill=255)
    return np.asarray(img, dtype=np.float32) / 255.0, x0, y0


def _line_mask(pts, width):
    xs = [p[0] for p in pts]
    ys = [p[1] for p in pts]
    pad = width // 2 + 2
    x0 = int(math.floor(min(xs))) - pad
    y0 = int(math.floor(min(ys))) - pad
    x1 = int(math.ceil(max(xs))) + pad + 1
    y1 = int(math.ceil(max(ys))) + pad + 1
    w = max(1, x1 - x0)
    h = max(1, y1 - y0)
    img = Image.new("L", (w, h), 0)
    ImageDraw.Draw(img).line([(float(px) - x0, float(py) - y0) for px, py in pts], fill=255, width=int(width), joint="curve")
    return np.asarray(img, dtype=np.float32) / 255.0, x0, y0


class Canvas:
    def __init__(self, w=W, h=H, fill=None, wrap=False):
        self.w = int(w)
        self.h = int(h)
        self.wrap = wrap
        self.a = np.zeros((self.h, self.w, 4), dtype=np.float32)
        if fill is not None:
            c = to_rgb(fill)
            self.a[..., :3] = c
            self.a[..., 3] = 255.0

    # -- core compositing ---------------------------------------------------
    def over_mask(self, x, y, mask, color, alpha=1.0, wrap=None):
        mask = np.asarray(mask, dtype=np.float32)
        if mask.ndim == 3:
            mask = mask[..., 0]
        if alpha <= 0.0:
            return
        mh, mw = mask.shape
        wrap = self.wrap if wrap is None else wrap
        c = to_rgb(color)
        shifts = (-self.w, 0, self.w) if wrap else (0,)
        for dx in shifts:
            xs = int(x) + dx
            sx0 = max(0, -xs)
            dx0 = max(0, xs)
            ex = min(mw - sx0, self.w - dx0)
            if ex <= 0:
                continue
            sy0 = max(0, -int(y))
            dy0 = max(0, int(y))
            ey = min(mh - sy0, self.h - dy0)
            if ey <= 0:
                continue
            a = (mask[sy0:sy0 + ey, sx0:sx0 + ex] * alpha)[..., None]
            dst = self.a[dy0:dy0 + ey, dx0:dx0 + ex]
            dst[..., :3] = dst[..., :3] * (1.0 - a) + c * a
            dst[..., 3:4] = dst[..., 3:4] * (1.0 - a) + 255.0 * a

    def rect(self, x0, y0, x1, y1, color, alpha=1.0, wrap=None):
        x0, x1 = int(round(x0)), int(round(x1))
        y0, y1 = int(round(y0)), int(round(y1))
        if x1 < x0:
            x0, x1 = x1, x0
        if y1 < y0:
            y0, y1 = y1, y0
        if x1 == x0 or y1 == y0 or alpha <= 0.0:
            return
        ys, ye = max(0, y0), min(self.h, y1)
        if ye <= ys:
            return
        wrap = self.wrap if wrap is None else wrap
        c = to_rgb(color)
        spans = []
        if wrap:
            w = self.w
            a = x0 % w
            b = x1 - x0
            if b >= w:
                spans = [(0, w)]
            elif a + b <= w:
                spans = [(a, a + b)]
            else:
                spans = [(a, w), (0, a + b - w)]
        else:
            xs, xe = max(0, x0), min(self.w, x1)
            if xe > xs:
                spans = [(xs, xe)]
        for xs, xe in spans:
            dst = self.a[ys:ye, xs:xe]
            if alpha >= 0.999:
                dst[..., :3] = c
                dst[..., 3] = 255.0
            else:
                dst[..., :3] = dst[..., :3] * (1.0 - alpha) + c * alpha
                dst[..., 3] = dst[..., 3] * (1.0 - alpha) + 255.0 * alpha

    # -- shape primitives ---------------------------------------------------
    def poly(self, pts, color, alpha=1.0, wrap=None):
        mask, x0, y0 = _poly_mask(pts)
        self.over_mask(x0, y0, mask, color, alpha, wrap)

    def line(self, pts, color, width=1, alpha=1.0, wrap=None):
        mask, x0, y0 = _line_mask(pts, width)
        self.over_mask(x0, y0, mask, color, alpha, wrap)

    def disc(self, cx, cy, rx, ry=None, color="#ffffff", alpha=1.0, wrap=None):
        ry = rx if ry is None else ry
        x0 = int(math.floor(cx - rx))
        y0 = int(math.floor(cy - ry))
        x1 = int(math.ceil(cx + rx))
        y1 = int(math.ceil(cy + ry))
        X = np.arange(x0, x1, dtype=np.float32) + 0.5 - cx
        Y = np.arange(y0, y1, dtype=np.float32) + 0.5 - cy
        mask = ((X[None, :] / rx) ** 2 + (Y[:, None] / ry) ** 2 <= 1.0).astype(np.float32)
        self.over_mask(x0, y0, mask, color, alpha, wrap)

    def px(self, points, color, alpha=1.0, size=1, wrap=None):
        c = to_rgb(color)
        wrap = self.wrap if wrap is None else wrap
        for p in points:
            x, y = int(round(p[0])), int(round(p[1]))
            sz = p[2] if len(p) > 2 else size
            for dy in range(sz):
                yy = y + dy
                if yy < 0 or yy >= self.h:
                    continue
                for dx in range(sz):
                    xx = x + dx
                    if wrap:
                        xx %= self.w
                    elif xx < 0 or xx >= self.w:
                        continue
                    if alpha >= 0.999:
                        self.a[yy, xx, :3] = c
                        self.a[yy, xx, 3] = 255.0
                    else:
                        self.a[yy, xx, :3] = self.a[yy, xx, :3] * (1 - alpha) + c * alpha
                        self.a[yy, xx, 3] = self.a[yy, xx, 3] * (1 - alpha) + 255.0 * alpha

    def stamp(self, x, y, rows, cmap, alpha=1.0, wrap=None):
        x = int(x)
        y = int(y)
        wmax = max(len(r) for r in rows)
        hh = len(rows)
        grid = np.full((hh, wmax), " ", dtype="<U1")
        for j, r in enumerate(rows):
            if r:
                grid[j, :len(r)] = list(r)
        for ch in sorted(set(grid.ravel().tolist())):
            if ch in (".", " ") or ch not in cmap:
                continue
            v = cmap[ch]
            ca = alpha
            if isinstance(v, tuple):
                col, ca = v[0], ca * v[1]
            else:
                col = v
            mask = (grid == ch).astype(np.float32)
            self.over_mask(x, y, mask, col, ca, wrap)

    # -- output -------------------------------------------------------------
    def finalize(self):
        a = self.a
        al = np.clip(a[..., 3], 0.0, 255.0)
        out = np.zeros((self.h, self.w, 4), dtype=np.uint8)
        safe = np.maximum(al, 1e-4)
        rgb = a[..., :3] * 255.0 / safe[..., None]
        out[..., :3] = np.clip(np.rint(rgb), 0, 255).astype(np.uint8)
        out[..., 3] = np.clip(np.rint(al), 0, 255).astype(np.uint8)
        out[out[..., 3] == 0] = 0
        return out

    def save(self, path):
        arr = self.finalize()
        Image.fromarray(arr, "RGBA").save(path, optimize=True)


# ---------------------------------------------------------------------------
# Sky helpers
# ---------------------------------------------------------------------------


def sample_ramp(stops, n):
    ts = np.array([s[0] for s in stops], dtype=np.float32)
    cs = np.stack([to_rgb(s[1]) for s in stops], axis=0)
    tq = np.linspace(0.0, 1.0, n, dtype=np.float32)
    return np.stack([np.interp(tq, ts, cs[:, k]) for k in range(3)], axis=1).astype(np.float32)


def sky_ramp(cv, stops, n=18, M=BAYER8, curve=1.0):
    """Vertical banded gradient with ordered dithering (full-canvas opaque)."""
    ramp = sample_ramp(stops, n)
    ys = (np.arange(cv.h, dtype=np.float32) + 0.5) / cv.h
    u = np.clip(ys, 0, 1) ** curve
    b = M.sub(0, 0, cv.w, cv.h)
    v = u[:, None] * (n - 1)
    idx = np.clip(np.floor(v + b), 0, n - 1).astype(np.int32)
    cv.a[..., :3] = ramp[idx]
    cv.a[..., 3] = 255.0


def add_stars(cv, seed, count, y_max=190, y_min=4, colors=("#e8eef4", "#a9d6e8", "#f2d28a"),
              amin=0.35, amax=0.95, excl=(), twinkles=6, x_max=None):
    rng = np.random.default_rng(seed)
    x_max = cv.w if x_max is None else x_max
    placed = 0
    tries = 0
    while placed < count and tries < count * 8:
        tries += 1
        x = int(rng.integers(0, x_max))
        y = int(rng.integers(y_min, y_max))
        if any((x - ex) ** 2 + (y - ey) ** 2 < er * er for ex, ey, er in excl):
            continue
        t = rng.random()
        col = colors[int(rng.integers(0, len(colors)))]
        a = amin + (amax - amin) * (t ** 1.6)
        sz = 1
        cv.px([(x, y)], col, a, size=sz)
        if t > 0.93:
            cv.px([(x - 1, y)], col, a * 0.55)
            cv.px([(x + 1, y)], col, a * 0.55)
            cv.px([(x, y - 1)], col, a * 0.55)
            cv.px([(x, y + 1)], col, a * 0.55)
        placed += 1
    # a few bright cross twinkles
    k = 0
    tries = 0
    while k < twinkles and tries < twinkles * 40:
        tries += 1
        x = int(rng.integers(4, x_max - 4))
        y = int(rng.integers(y_min + 6, max(y_min + 7, y_max - 20)))
        if any((x - ex) ** 2 + (y - ey) ** 2 < er * er for ex, ey, er in excl):
            continue
        col = colors[0]
        cv.px([(x, y)], "#f8fbff", 0.95)
        for d, a in ((1, 0.75), (2, 0.45), (3, 0.22)):
            cv.px([(x - d, y)], col, a)
            cv.px([(x + d, y)], col, a)
            cv.px([(x, y - d)], col, a)
            cv.px([(x, y + d)], col, a)
        k += 1


def draw_moon(cv, cx, cy, r, body, light, shade, halo, halo_alpha=0.34, seed=1,
              mare=None, halo_outer=2.5, halo_inner=1.55, sh=0.24, flat=True):
    """Crisp disc + stippled crescent shade + ordered-dither halo rings."""
    rng = np.random.default_rng(seed)
    dither_glow(cv, cx, cy, r + 1, r * halo_outer, halo, halo_alpha * 0.5, 1.7, BAYER8)
    dither_glow(cv, cx, cy, r - 1, r * halo_inner, halo, halo_alpha, 1.9, BAYER8)
    x0 = int(math.floor(cx - r - 4))
    x1 = int(math.ceil(cx + r + 4))
    y0 = int(math.floor(cy - r - 4))
    y1 = int(math.ceil(cy + r + 4))
    X = np.arange(x0, x1, dtype=np.float32) + 0.5
    Y = np.arange(y0, y1, dtype=np.float32) + 0.5
    DX = X[None, :] - cx
    DY = Y[:, None] - cy
    d2 = DX * DX + DY * DY
    inside = (d2 <= r * r).astype(np.float32)
    cv.over_mask(x0, y0, inside, body, 1.0)
    # crisp crescent shade, lower-left
    s = r * sh
    d2s = (DX + s * 1.15) ** 2 + (DY - s * 0.85) ** 2
    crescent = ((d2s > (r * 1.0) ** 2) & (d2 <= r * r)).astype(np.float32)
    band = np.clip((d2s / (r * r) - 1.0) * (r / (s * 2.2)), 0, 1)
    sub = BAYER4.sub(x0, y0, x1 - x0, y1 - y0)
    crescent_d = ((band > sub) & (d2 <= r * r) & (d2s <= (r * 1.06) ** 2)).astype(np.float32)
    cv.over_mask(x0, y0, crescent, shade, 0.95)
    cv.over_mask(x0, y0, crescent_d, shade, 0.55)
    # light rim, upper-right
    d2l = (DX - r * 0.10) ** 2 + (DY + r * 0.10) ** 2
    rim = ((d2l > (r * 0.90) ** 2) & (d2 <= r * r) & (DX * 0.7 - DY * 0.7 > 0)).astype(np.float32)
    sub2 = BAYER4.sub(x0 + 2, y0 + 1, x1 - x0, y1 - y0)
    cv.over_mask(x0, y0, rim * (sub2 > 0.35), light, 0.9)
    # maria / craters
    if mare is not None:
        n = 5 if r > 30 else 4
        for _ in range(n):
            ang = rng.uniform(0, 2 * math.pi)
            dist = rng.uniform(0.1, 0.58) * r
            mx = cx + math.cos(ang) * dist
            my = cy + math.sin(ang) * dist
            rr = rng.uniform(0.10, 0.24) * r
            Xc = np.arange(int(mx - rr), int(mx + rr) + 1, dtype=np.float32) + 0.5
            Yc = np.arange(int(my - rr * 0.8), int(my + rr * 0.8) + 1, dtype=np.float32) + 0.5
            m = (((Xc[None, :] - mx) / rr) ** 2 + ((Yc[:, None] - my) / (rr * 0.8)) ** 2 <= 1.0).astype(np.float32)
            cv.over_mask(int(mx - rr), int(my - rr * 0.8), m, mare, 0.55)


def draw_kasumi(cv, x, y, length, thick, color, hi=None, lo=None, alpha=0.8, wrap=None,
                hi_alpha=0.85, lo_alpha=0.85, chamfer=2):
    """Japanese woodblock mist/cloud bar: capsule with flat fill, top highlight, underside tone."""
    t = max(2, int(thick))
    L = max(t + 4, int(length))
    r = t // 2
    x = int(x)
    y = int(y)
    # body: ellipse left cap, rect middle, ellipse right cap
    cv.disc(x + r, y + r, r, t / 2.0, color, alpha, wrap)
    cv.rect(x + r, y, x + L - r, y + t, color, alpha, wrap)
    cv.disc(x + L - r, y + r, r, t / 2.0, color, alpha, wrap)
    if hi is not None:
        cv.rect(x + r + 1, y + 1, x + L - r - 1, y + 2, hi, alpha * hi_alpha, wrap)
    if lo is not None:
        cv.rect(x + r + 2, y + t - 2, x + L - r - 2, y + t - 1, lo, alpha * lo_alpha, wrap)


def draw_bolt(cv, rng, x0, y0, x1, y1, color="#fff7cc", halo="#ffe066", width=3, branches=3, branch_len=30):
    """Jagged lightning bolt with dithered halo + forked branches."""
    pts = [(float(x0), float(y0))]
    n = max(6, int(abs(y1 - y0) / 14))
    for i in range(1, n + 1):
        t = i / n
        px = x0 + (x1 - x0) * t + (rng.random() - 0.5) * 22 * (1.0 - 0.5 * t)
        py = y0 + (y1 - y0) * t
        pts.append((px, py))
    pts[-1] = (float(x1), float(y1))
    # halo stroke (dithered, soft)
    for dxx, dyy in ((-2, 0), (2, 0), (0, -1), (0, 2), (-1, 1), (1, -1)):
        cv.line([(px + dxx, py + dyy) for px, py in pts], halo, width + 2, 0.18)
    cv.line(pts, halo, width + 2, 0.55)
    cv.line(pts, color, width, 1.0)
    # branches
    for _ in range(branches):
        i = int(rng.integers(2, max(3, len(pts) - 3)))
        bx, by = pts[i]
        side = -1 if rng.random() < 0.5 else 1
        L = branch_len * rng.uniform(0.5, 1.0)
        ex = bx + side * L * rng.uniform(0.45, 0.8)
        ey = by + L * rng.uniform(0.55, 0.9)
        bp = [(bx, by), ((bx + ex) / 2 + side * rng.uniform(-5, 5), (by + ey) / 2), (ex, ey)]
        cv.line(bp, halo, width, 0.5)
        cv.line(bp, color, max(1, width - 1), 0.95)
    return pts


# ---------------------------------------------------------------------------
# Ridge helpers (periodic across the 640px tile)
# ---------------------------------------------------------------------------


def ridge_curve(base, amp, seed, harm=(1, 2, 3, 5, 8), peaks=(), floor_y=None):
    rng = np.random.default_rng(seed)
    x = np.arange(W, dtype=np.float32)
    y = np.full(W, base, dtype=np.float32)
    for k in harm:
        y -= rng.uniform(0.45, 1.0) * amp * 0.42 / (k ** 0.85) * np.cos(2 * math.pi * k * x / W + rng.uniform(0, 2 * math.pi))
    for (px, hgt, wid, pw, lean) in peaks:
        d = np.abs(x - px)
        d = np.minimum(d, W - d)
        t = np.clip(1.0 - d / wid, 0.0, 1.0)
        y -= hgt * (t ** pw)
    if floor_y is not None:
        y = np.minimum(y, floor_y)
    return y


def fill_ridge(cv, curve, color, alpha=1.0, rim=None, rim_px=2, rim_alpha=1.0, rim_color_hi=None,
               rim2=None, wrap=None):
    ys = np.arange(cv.h, dtype=np.float32)[:, None]
    yt = np.clip(np.rint(curve).astype(np.int32), -4, cv.h + 4)
    mask = (ys >= yt[None, :]).astype(np.float32)
    cv.over_mask(0, 0, mask, color, alpha, wrap)
    if rim is not None:
        m = ((ys >= yt[None, :]) & (ys < (yt + rim_px)[None, :])).astype(np.float32)
        cv.over_mask(0, 0, m, rim, rim_alpha, wrap)
    if rim2 is not None:
        m = ((ys >= (yt + rim_px)[None, :]) & (ys < (yt + rim_px + 2)[None, :])).astype(np.float32)
        cv.over_mask(0, 0, m, rim2, rim_alpha, wrap)


def wrap_dx(x, px):
    d = abs(x - px)
    return min(d, W - d)


# ---------------------------------------------------------------------------
# Pixel-art landmark motifs
# ---------------------------------------------------------------------------


def draw_torii(cv, cx, base_y, w, h, c_main, c_dark=None, c_light=None, alpha=1.0, wrap=None,
               lean=None, stone=None, tablet=None, tablet_mark=None, end_lift=None):
    cx = int(cx)
    base_y = int(base_y)
    w = int(w)
    h = int(h)
    half = w // 2
    top = base_y - h
    t1 = max(2, int(round(h * 0.065)))
    t2 = max(1, t1 // 2)
    tip = end_lift if end_lift is not None else max(1, int(round(h * 0.045)))
    x0 = cx - half - max(1, w // 26)
    x1 = cx + half + max(1, w // 26)
    pw = max(2, int(round(w * 0.08)))
    ln = lean if lean is not None else max(1, int(round(w * 0.04)))
    inset = max(2, int(round(w * 0.11)))
    y_s = top + tip + t1 + t2
    y_n = top + int(round(h * 0.36))
    tn = max(2, int(round(h * 0.055)))
    xL = cx - half + inset
    xR = cx + half - inset - pw
    # pillars
    cv.poly([(xL, base_y), (xL + pw, base_y), (xL + pw + ln, y_s), (xL + ln, y_s)], c_main, alpha, wrap)
    cv.poly([(xR, base_y), (xR + pw, base_y), (xR + pw - ln, y_s), (xR - ln, y_s)], c_main, alpha, wrap)
    if c_dark is not None:
        cv.poly([(xL, base_y), (xL + max(1, pw // 4), base_y), (xL + ln + max(1, pw // 4), y_s), (xL + ln, y_s)], c_dark, alpha, wrap)
        cv.poly([(xR, base_y), (xR + max(1, pw // 4), base_y), (xR - ln + max(1, pw // 4), y_s), (xR - ln, y_s)], c_dark, alpha, wrap)
    if c_light is not None:
        cv.poly([(xL + pw - 1, base_y), (xL + pw, base_y), (xL + pw + ln, y_s), (xL + pw + ln - 1, y_s)], c_light, alpha, wrap)
        cv.poly([(xR + pw - 1, base_y), (xR + pw, base_y), (xR + pw - ln, y_s), (xR + pw - ln - 1, y_s)], c_light, alpha, wrap)
    # nuki (lower tie beam) with protruding ends
    nx0 = x0 + max(1, w // 20)
    nx1 = x1 - max(1, w // 20) + 1
    cv.rect(nx0, y_n, nx1, y_n + tn, c_main, alpha, wrap)
    if c_light is not None:
        cv.rect(nx0, y_n, nx1, y_n + 1, c_light, alpha * 0.8, wrap)
    if c_dark is not None:
        cv.rect(nx0, y_n + tn - 1, nx1, y_n + tn, c_dark, alpha, wrap)
    # gakuzuka (centre tablet)
    tw = max(5, int(round(w * 0.15)))
    tw += (tw + 1) % 2
    tx0 = cx - tw // 2
    tx1 = tx0 + tw - 1 + 1
    cv.rect(tx0, y_s, tx1, y_n, c_main if tablet is None else tablet, alpha, wrap)
    if tablet is not None:
        cv.rect(tx0 + 1, y_s + 2, tx1 - 1, y_n - 1, c_dark or c_main, alpha, wrap)
        if tablet_mark is not None:
            gy = y_s + 3
            while gy + 1 < y_n - 1:
                cv.rect(cx - 1, gy, cx + 1, gy + 1, tablet_mark, alpha, wrap)
                gy += 2
    # kasagi (top lintel), ends lifted
    cv.rect(x0, top + tip, x1, top + tip + t1, c_main, alpha, wrap)
    ew = max(3, int(round(w * 0.16)))
    cv.rect(x0, top, x0 + ew, top + tip + t1, c_main, alpha, wrap)
    cv.rect(x1 - ew, top, x1, top + tip + t1, c_main, alpha, wrap)
    if tip > 1:
        cv.rect(x0, top + tip - 1, x0 + 2, top + tip, c_main, alpha, wrap)
        cv.rect(x1 - 2, top + tip - 1, x1, top + tip, c_main, alpha, wrap)
    if c_light is not None:
        cv.rect(x0, top, x0 + ew, top + 1, c_light, alpha * 0.85, wrap)
        cv.rect(x1 - ew, top, x1, top + 1, c_light, alpha * 0.85, wrap)
        cv.rect(x0 + ew, top + tip, x1 - ew, top + tip + 1, c_light, alpha * 0.7, wrap)
    if c_dark is not None:
        cv.rect(x0, top + tip + t1 - 1, x1, top + tip + t1, c_dark, alpha * 0.8, wrap)
    # shimaki (second lintel band)
    cv.rect(x0 + 2, top + tip + t1, x1 - 2, y_s, c_dark or c_main, alpha, wrap)
    # base stones
    if stone is not None:
        cv.rect(xL - 3, base_y - 4, xL + pw + 3, base_y, stone, alpha, wrap)
        cv.rect(xR - 3, base_y - 4, xR + pw + 3, base_y, stone, alpha, wrap)
        cv.rect(xL - 3, base_y - 4, xL + pw + 3, base_y - 3, lighten(stone, 0.18), alpha * 0.7, wrap)
        cv.rect(xR - 3, base_y - 4, xR + pw + 3, base_y - 3, lighten(stone, 0.18), alpha * 0.7, wrap)


def draw_roof(cv, cx, y_bottom, half_w, h, c_body, c_dark=None, c_rim=None, rim_alpha=0.6, wrap=None,
              lift=None, alpha=1.0, curve=0.42, tiles=None, rim_side="right", rim2=None, rim2_alpha=0.5):
    cx = int(cx)
    hw = int(half_w)
    th = max(1, int(hw * curve))
    lift = lift if lift is not None else max(2, hw // 6)
    yb = y_bottom
    yt = yb - int(h)
    pts = [(cx - th, yt), (cx + th, yt), (cx + hw, yb - lift), (cx + hw - 3, yb), (cx - hw + 3, yb), (cx - hw, yb - lift)]
    cv.poly(pts, c_body, alpha, wrap)
    # eave underside shadow
    if c_dark is not None:
        cv.rect(cx - hw + 3, yb - 2, cx + hw - 2, yb, c_dark, alpha, wrap)
    # tile ridges
    if tiles is not None:
        step = max(4, hw // 5)
        for k in range(-4, 5):
            xt = cx + k * step * 0.55
            xb = cx + k * step
            if abs(xb) > hw - 3:
                continue
            cv.line([(xt, yt + 1), (xb, yb - 2)], tiles, 1, alpha * 0.8, wrap)
    if c_rim is not None:
        if rim_side == "right":
            cv.line([(cx - 1, yt), (cx + th, yt), (cx + hw, yb - lift)], c_rim, 1, alpha * rim_alpha, wrap)
        else:
            cv.line([(cx - th, yt), (cx + th, yt)], c_rim, 1, alpha * rim_alpha, wrap)
            cv.line([(cx - th, yt), (cx - hw, yb - lift)], c_rim, 1, alpha * rim_alpha, wrap)
    if rim2 is not None:
        cv.line([(cx - th, yt), (cx - hw, yb - lift)], rim2, 1, alpha * rim2_alpha, wrap)


def draw_banner(cv, x, top_y, w, h, pole_bottom, c_pole, c_cloth, c_cloth_dark, c_border=None,
                crest=None, crest_col="#f2d28a", alpha=1.0, wrap=None, tail=True, pole_w=2):
    """Japanese nobori banner on a pole."""
    x = int(x)
    # pole
    cv.rect(x, top_y, x + pole_w, pole_bottom, c_pole, alpha, wrap)
    cv.rect(x, top_y, x + pole_w + 10, top_y + 1, c_pole, alpha, wrap)  # top crossbar
    # cloth
    bx0 = x + pole_w
    bx1 = bx0 + w
    by0 = top_y + 3
    by1 = by0 + h
    cv.rect(bx0, by0, bx1, by1, c_cloth, alpha, wrap)
    if c_cloth_dark is not None:
        cv.rect(bx0, by0, bx0 + 2, by1, c_cloth_dark, alpha, wrap)
        cv.rect(bx1 - 2, by0, bx1, by1, c_cloth_dark, alpha, wrap)
    if c_border is not None:
        cv.rect(bx0, by0, bx1, by0 + 1, c_border, alpha, wrap)
    if tail:
        # small swallow-tail fringe below the cloth
        cv.poly([(bx0, by1), (bx0 + 3, by1 + 4), (bx0 + w // 2, by1 + 1), (bx1 - 3, by1 + 4), (bx1, by1)], c_cloth_dark or c_cloth, alpha, wrap)
    if crest is not None:
        ccx = (bx0 + bx1) // 2
        ccy = by0 + h // 2 - 2
        cv.disc(ccx, ccy, crest, crest, crest_col, alpha, wrap)
        cv.disc(ccx, ccy, max(1, crest - 2), max(1, crest - 2), c_cloth, alpha, wrap)


def draw_pagoda(cv, cx, base_y, tiers=5, wall_w=56, wall_h=17, roof_h=13, shrink=0.83, overhang=15,
                c_wall="#1b2038", c_wall_dark="#10142a", c_roof="#0e1326", c_roof_dark="#070a14",
                c_rim=None, rim_alpha=0.5, c_window=None, c_window_hi=None, c_spire=None, c_spire_rim=None,
                spire_h=34, alpha=1.0, wrap=None, tiles=None, seed=3, lit_ratio=0.3, base_plinth=None, lift=None):
    rng = np.random.default_rng(seed)
    y = int(base_y)
    ww = float(wall_w)
    cx = int(cx)
    if base_plinth is not None:
        cv.poly([(cx - ww / 2 - 8, y), (cx + ww / 2 + 8, y), (cx + ww / 2 + 4, y - 7), (cx - ww / 2 - 4, y - 7)], base_plinth, alpha, wrap)
        y -= 6
    for i in range(tiers):
        w = max(10, int(round(ww)))
        xl = cx - w // 2
        xr = xl + w
        yt = y - wall_h
        cv.rect(xl, yt, xr, y, c_wall, alpha, wrap)
        cv.rect(xl, yt, xl + max(2, w // 5), y, c_wall_dark, alpha, wrap)
        cv.rect(xl, y - 2, xr, y, c_wall_dark, alpha * 0.8, wrap)
        # windows / lattice
        if c_window is not None:
            nwin = max(1, w // 16)
            span = w - 10
            for k in range(nwin):
                wx = int(xl + 6 + (k + 0.5) * span / nwin) - 2
                lit = rng.random() < lit_ratio
                col = c_window_hi if (lit and c_window_hi is not None) else c_window
                cv.rect(wx, yt + 4, wx + 4, yt + wall_h - 4, col, alpha * (0.95 if lit else 0.8), wrap)
                if lit:
                    cv.rect(wx + 1, yt + 6, wx + 2, yt + wall_h - 6, c_window if c_window else col, alpha * 0.8, wrap)
        # roof
        hw = w // 2 + overhang + i * 0
        draw_roof(cv, cx, yt + 2, hw, roof_h, c_roof, c_roof_dark, c_rim, rim_alpha, wrap, lift=lift,
                  alpha=alpha, tiles=tiles)
        y = yt + 2 - roof_h + 1
        ww = ww * shrink
    # sorin spire
    if c_spire is not None:
        top = y - int(spire_h)
        cv.rect(cx - 1, top, cx + 2, y + 1, c_spire, alpha, wrap)
        if c_spire_rim is not None:
            cv.rect(cx + 1, top, cx + 2, y + 1, c_spire_rim, alpha * 0.9, wrap)
        for k, (ry, rw) in enumerate(((0.18, 5), (0.34, 4), (0.50, 3), (0.66, 3))):
            yy = top + int(spire_h * ry)
            cv.rect(cx - rw, yy, cx + rw + 1, yy + 2, c_spire, alpha, wrap)
            if c_spire_rim is not None:
                cv.rect(cx + rw - 1, yy, cx + rw + 1, yy + 1, c_spire_rim, alpha * 0.9, wrap)
        # finial
        cv.rect(cx - 1, top - 4, cx + 2, top + 1, c_spire, alpha, wrap)
        if c_spire_rim is not None:
            cv.px([(cx + 1, top - 4)], c_spire_rim, alpha * 0.9, 1, wrap)
    return y


def draw_bamboo(cv, x, base_y, top_y, width, c_main, c_light=None, c_node=None, c_leaf=(), leaf_alpha=0.95,
                alpha=1.0, wrap=None, rng=None, node_gap=None, leaf_amount=1.0, taper=True, dark=None):
    """A bamboo stalk with nodes and leaf clusters."""
    x = int(x)
    top_y = int(top_y)
    base_y = int(base_y)
    w = int(width)
    rng = rng or np.random.default_rng(1)
    # stalk body
    cv.rect(x, top_y, x + w, base_y, c_main, alpha, wrap)
    if dark is not None and w >= 3:
        cv.rect(x, top_y, x + 1, base_y, dark, alpha, wrap)
    if c_light is not None:
        cv.rect(x + w - 1, top_y, x + w, base_y, c_light, alpha * 0.9, wrap)
    # nodes
    gap = node_gap or int(rng.integers(17, 25))
    y = base_y - int(rng.integers(6, 14))
    nodes = []
    while y > top_y + 8:
        nodes.append(y)
        if c_node is not None:
            cv.rect(x, y, x + w, y + 1, c_node, alpha * 0.95, wrap)
            if dark is not None:
                cv.rect(x, y + 1, x + w, y + 2, dark, alpha * 0.7, wrap)
        y -= int(gap * rng.uniform(0.85, 1.2))
    # leaves at upper nodes
    if c_leaf:
        for ny in nodes:
            if ny > base_y - (base_y - top_y) * 0.38:
                continue
            if rng.random() > 0.85 * leaf_amount:
                continue
            for _ in range(int(rng.integers(1, 4))):
                side = -1 if rng.random() < 0.5 else 1
                col = c_leaf[int(rng.integers(0, len(c_leaf)))]
                draw_leaf_cluster(cv, x + w // 2 + side * (w // 2), ny + int(rng.integers(-3, 9)), side, 12 + int(rng.integers(0, 9)), col,
                                  alpha=leaf_alpha, wrap=wrap, rng=rng, count=int(rng.integers(2, 4)))


def draw_leaf_cluster(cv, x, y, side, length, color, alpha=0.95, wrap=None, rng=None, count=3, thick=None):
    """A fan of 2-4 drooping pointed leaves (bamboo leaves are lance-shaped)."""
    rng = rng or np.random.default_rng(2)
    x = int(x)
    y = int(y)
    for k in range(count):
        ang = (-0.25 + 0.65 * k / max(1, count - 1)) * rng.uniform(0.8, 1.15)  # mostly drooping
        L = length * rng.uniform(0.75, 1.05)
        dx = math.cos(ang) * L * side
        dy = math.sin(ang) * L
        mx = x + dx * 0.45
        my = y + dy * 0.45 - 2.0
        tx = x + dx
        ty = y + dy
        wv = 2.0 if L > 11 else 1.5
        pts = [(x, y - 1), (mx, my - wv), (tx, ty), (mx, my + wv * 0.6)]
        cv.poly(pts, color, alpha, wrap)


def draw_grass(cv, x, base_y, h, color, alpha=0.9, wrap=None, rng=None, blades=5, spread=14, lean=0.0, thick=1):
    rng = rng or np.random.default_rng(3)
    for _ in range(blades):
        bx = x + rng.uniform(-spread, spread)
        bh = h * rng.uniform(0.45, 1.0)
        tipx = bx + rng.uniform(-0.45, 0.45) * bh + lean * bh
        midx = bx + (tipx - bx) * 0.35
        midy = base_y - bh * 0.6
        cv.line([(bx, base_y), (midx, midy), (tipx, base_y - bh)], color, thick, alpha, wrap)


def draw_crystal(cv, x, base_y, w, h, lean, c_body, c_light, c_dark, c_hi, c_cap=None, alpha=1.0, wrap=None, snow=None):
    """Ice spire / crystal shard with facets."""
    x = int(x)
    base_y = int(base_y)
    hw = w / 2.0
    tipx = x + lean
    tipy = base_y - h
    body = [(x - hw, base_y), (x - hw * 0.72, base_y - h * 0.40), (x - hw * 0.30, base_y - h * 0.66),
            (tipx, tipy), (x + hw * 0.42, base_y - h * 0.52), (x + hw * 0.80, base_y - h * 0.24), (x + hw, base_y)]
    cv.poly(body, c_body, alpha, wrap)
    # left light facet
    light = [(x - hw, base_y), (x - hw * 0.72, base_y - h * 0.40), (x - hw * 0.30, base_y - h * 0.66),
             (tipx, tipy), (x + lean * 0.35 - 1, base_y - h * 0.42), (x - hw * 0.08, base_y)]
    cv.poly(light, c_light, alpha, wrap)
    # right dark facet
    darkf = [(tipx, tipy), (x + hw * 0.42, base_y - h * 0.52), (x + hw * 0.80, base_y - h * 0.24), (x + hw, base_y),
             (x + hw * 0.16, base_y), (x + lean * 0.5 + 1, base_y - h * 0.46)]
    cv.poly(darkf, c_dark, alpha, wrap)
    # silhouette highlight (left contour)
    cv.line([(x - hw + 1, base_y), (x - hw * 0.72 + 1, base_y - h * 0.40), (x - hw * 0.30 + 1, base_y - h * 0.66), (tipx, tipy)],
            c_hi, 1, alpha * 0.95, wrap)
    cv.line([(x - hw * 0.30 + 1, base_y - h * 0.66), (x + lean * 0.35 - 1, base_y - h * 0.42), (x - hw * 0.08, base_y - 2)],
            c_hi, 1, alpha * 0.35, wrap)
    if c_cap is not None:
        cap = [(tipx, tipy), (x - hw * 0.34, base_y - h * 0.64), (x - hw * 0.10, base_y - h * 0.70),
               (x + hw * 0.12, base_y - h * 0.66), (x + hw * 0.30, base_y - h * 0.58), (x + lean * 0.3, base_y - h * 0.50)]
        cv.poly(cap, c_cap, alpha, wrap)
    if snow is not None:
        cv.disc(x, base_y, hw + 5, 4.5, snow, alpha, wrap)


def draw_pine(cv, x, base_y, h, c_trunk, c_rim=None, c_snow=None, alpha=1.0, wrap=None, seed=1, lean=0.0, trunk_w=5, snow=True):
    """Bare, snow-laden dead pine silhouette."""
    rng = np.random.default_rng(seed)
    x = int(x)
    base_y = int(base_y)
    topx = x + lean * h
    topy = base_y - h
    tw = trunk_w
    trunk = [(x - tw / 2, base_y), (x + tw / 2, base_y), (x + tw * 0.28 + lean * h * 0.5, base_y - h * 0.5),
             (topx + 1, topy), (topx - 1, topy), (x - tw * 0.28 + lean * h * 0.5, base_y - h * 0.5)]
    cv.poly(trunk, c_trunk, alpha, wrap)
    branches = []
    n = 5
    for k in range(n):
        t = 0.24 + 0.62 * (k + rng.uniform(0.0, 0.5)) / n
        by = base_y - h * t
        bx = x + lean * h * t
        side = -1 if k % 2 == 0 else 1
        L = h * (0.42 - 0.32 * t) * rng.uniform(0.8, 1.15) * 1.25
        rise = L * rng.uniform(0.30, 0.5)
        ex = bx + side * L
        ey = by - rise
        width = 4 if t < 0.45 else 3
        cv.line([(bx, by), (bx + side * L * 0.45, by - rise * 0.72), (ex, ey)], c_trunk, width, alpha, wrap)
        # twigs
        for _ in range(2):
            tx = bx + side * L * rng.uniform(0.4, 0.95)
            ty = by - rise * rng.uniform(0.55, 1.05)
            tdx = side * L * rng.uniform(0.18, 0.42)
            tdy = -rise * rng.uniform(-0.1, 0.7) - 3
            cv.line([(tx, ty), (tx + tdx, ty + tdy)], c_trunk, 2, alpha, wrap)
            branches.append((tx, ty, tx + tdx, ty + tdy, side))
        branches.append((bx, by, ex, ey, side))
    if c_rim is not None:
        cv.line([(x + tw * 0.5, base_y), (x + tw * 0.28 + lean * h * 0.5, base_y - h * 0.5), (topx + 1, topy)], c_rim, 1, alpha * 0.6, wrap)
    if snow and c_snow is not None:
        # snow clumps resting on the upper side of branches (smaller on small trees)
        small = h < 44
        if small:
            # tiny trees get only a few thin snow dashes so they do not clump into blobs
            for (ax, ay, ex, ey, side) in branches[::3]:
                px = ax + (ex - ax) * 0.7
                py = ay + (ey - ay) * 0.7
                cv.rect(px - 1, py - 2, px + 2, py - 1, c_snow, alpha * 0.85, wrap)
            cv.rect(topx - 1, topy - 2, topx + 2, topy - 1, c_snow, alpha * 0.85, wrap)
        else:
            for (ax, ay, ex, ey, side) in branches:
                for f in (0.35, 0.65, 0.95):
                    px = ax + (ex - ax) * f
                    py = ay + (ey - ay) * f
                    ln = int(rng.integers(5, 10))
                    cv.rect(px - ln // 2, py - 2, px + ln // 2 + 1, py, c_snow, alpha * 0.92, wrap)
                    cv.rect(px - ln // 2 + 1, py - 3, px + ln // 2, py - 2, c_snow, alpha * 0.75, wrap)
            cv.rect(topx - 3, topy - 2, topx + 4, topy, c_snow, alpha * 0.9, wrap)


def draw_fortress_block(cv, x0, x1, top_y, base_y, c_body, c_light=None, c_dark=None, c_rim=None, rim_alpha=0.5,
                        alpha=1.0, wrap=None, brick=True, brick_col=None, seed=0, slope=0.0):
    """Stone rampart block with brick courses and a lit top edge."""
    x0 = int(x0)
    x1 = int(x1)
    if slope and slope > 0:
        cv.poly([(x0, base_y), (x1, base_y), (x1 - slope, top_y), (x0 + slope, top_y)], c_body, alpha, wrap)
    else:
        cv.rect(x0, top_y, x1, base_y, c_body, alpha, wrap)
    if brick and brick_col is not None:
        rng = np.random.default_rng(seed + x0 * 7 + top_y)
        step = 4
        for yy in range(top_y + step, base_y, step):
            cv.rect(x0 + 1, yy, x1 - 1, yy + 1, brick_col, alpha * 0.55, wrap)
            off = 0 if ((yy - top_y) // step) % 2 == 0 else 7
            for xx in range(x0 + 4 + off, x1 - 2, 14):
                if rng.random() < 0.7:
                    cv.rect(xx, yy - step, xx + 1, yy, brick_col, alpha * 0.5, wrap)
    if c_rim is not None:
        cv.rect(x0 + int(slope) + 1, top_y, x1 - int(slope) - 1, top_y + 1, c_rim, alpha * rim_alpha, wrap)


def draw_flame(cv, cx, base_y, w, h, c_outer, c_mid, c_core, alpha=1.0, wrap=None, seed=0):
    rng = np.random.default_rng(seed)
    cx = int(cx)
    base_y = int(base_y)

    def tongue(ox, hh, ww, col, a):
        cv.poly([(cx + ox - ww / 2, base_y), (cx + ox - ww * 0.35, base_y - hh * 0.45), (cx + ox - ww * 0.1, base_y - hh * 0.7),
                 (cx + ox + rng.uniform(-1.5, 1.5), base_y - hh), (cx + ox + ww * 0.25, base_y - hh * 0.55),
                 (cx + ox + ww / 2, base_y)], col, a, wrap)

    tongue(0, h, w, c_outer, alpha)
    tongue(-w * 0.18, h * 0.55, w * 0.5, c_outer, alpha)
    tongue(w * 0.2, h * 0.48, w * 0.45, c_outer, alpha)
    tongue(rng.uniform(-0.6, 0.6), h * 0.66, w * 0.6, c_mid, alpha)
    tongue(0, h * 0.36, w * 0.34, c_core, alpha)
    # detached sparks
    for _ in range(3):
        cv.px([(cx + rng.uniform(-w * 0.5, w * 0.5), base_y - h * rng.uniform(0.75, 1.25))], c_mid, alpha * 0.9, 1, wrap)


# ---------------------------------------------------------------------------
# Floors (64x64, horizontally seamless; row 0-3 = walkable surface edge)
# ---------------------------------------------------------------------------


def make_floor(top_rows, body_stops, detail_fn, seed, n=7):
    cv = Canvas(64, 64, wrap=True)
    rng = np.random.default_rng(seed)
    b = BAYER4.sub(0, 0, 64, 64)
    ys = np.arange(64, dtype=np.float32)
    ramp = sample_ramp(body_stops, n)
    t = np.clip((ys - 4.0) / 59.0, 0.0, 1.0)
    v = (t * (n - 1))[:, None]
    idx = np.clip(np.floor(v + b), 0, n - 1).astype(np.int32)
    cv.a[..., :3] = ramp[idx]
    cv.a[..., 3] = 255.0
    for row, col, al in top_rows:
        cv.rect(0, row, 64, row + 1, col, al, wrap=True)
    detail_fn(cv, rng)
    return cv.finalize()


def _seam_h(cv, y, c_dark, c_light=None, a_dark=0.55, a_light=0.3):
    cv.rect(0, y, 64, y + 1, c_dark, a_dark, wrap=True)
    if c_light is not None:
        cv.rect(0, y + 1, 64, y + 2, c_light, a_light, wrap=True)


def _seam_v(cv, x, y0, y1, c_dark, c_light=None, a_dark=0.55, a_light=0.3):
    cv.rect(x, y0, x + 1, y1, c_dark, a_dark, wrap=True)
    if c_light is not None:
        cv.rect(x + 1, y0, x + 2, y1, c_light, a_light, wrap=True)


def floor_bamboo():
    def detail(cv, rng):
        _seam_h(cv, 23, "#0c1714", "#2f4d40", 0.55, 0.30)
        _seam_h(cv, 43, "#0c1714", "#2f4d40", 0.55, 0.30)
        _seam_h(cv, 58, "#0b1412", "#2a4539", 0.55, 0.25)
        for x, y0, y1 in ((15, 4, 23), (47, 4, 23), (36, 23, 43), (4, 23, 43), (23, 43, 58), (55, 43, 58), (63, 43, 58)):
            _seam_v(cv, x, y0, y1, "#0c1714", "#2f4d40", 0.55, 0.28)
        # moss patches (dithered blobs)
        for cx, cy, rx, ry, col, a in ((10, 14, 9, 4, "#35624a", 0.55), (50, 32, 10, 5, "#2f5843", 0.55),
                                      (22, 52, 9, 4, "#35624a", 0.50), (44, 6, 6, 3, "#3a6b50", 0.45)):
            X = np.arange(int(cx - rx), int(cx + rx) + 1) + 0.5 - cx
            Y = np.arange(int(cy - ry), int(cy + ry) + 1) + 0.5 - cy
            cov = np.clip(1.0 - ((X[None, :] / rx) ** 2 + (Y[:, None] / ry) ** 2), 0, 1) * 2.2
            dither_region(cv, int(cx - rx), int(cy - ry), cov, col, a, BAYER4, wrap=True)
        # pebbles / specks
        for _ in range(26):
            x = int(rng.integers(0, 64)); y = int(rng.integers(5, 62))
            col = "#2c4a3c" if rng.random() < 0.5 else "#1a2c25"
            cv.rect(x, y, x + int(rng.integers(1, 3)), y + 1, col, 0.7, wrap=True)
        # fallen bamboo leaves
        for _ in range(6):
            x = int(rng.integers(0, 64)); y = int(rng.integers(8, 58))
            col = "#8fe7c8" if rng.random() < 0.5 else "#4f9a80"
            d = 1 if rng.random() < 0.5 else -1
            cv.px([(x, y), (x + d, y + 1), (x + 2 * d, y + 1), (x + 3 * d, y + 2)], col, 0.55, 1, wrap=True)

    return make_floor([(0, "#040a08", 1.0), (1, "#86dcc2", 1.0), (2, "#3f7d65", 0.95), (3, "#2b4d3e", 0.95)],
                      [(0.0, "#22352c"), (0.45, "#1c2e27"), (1.0, "#111d19")], detail, seed=101)


def floor_castle():
    def detail(cv, rng):
        _seam_h(cv, 21, "#120909", "#55302a", 0.6, 0.30)
        _seam_h(cv, 41, "#120909", "#55302a", 0.6, 0.30)
        _seam_h(cv, 57, "#100808", "#4a2a26", 0.6, 0.25)
        for x, y0, y1 in ((12, 4, 21), (44, 4, 21), (60, 4, 21), (30, 21, 41), (52, 21, 41), (18, 41, 57), (46, 41, 57)):
            _seam_v(cv, x, y0, y1, "#120909", "#55302a", 0.6, 0.28)
        # ember cracks
        for (pts, col, a) in (([(8, 30), (12, 31), (14, 34), (19, 35), (21, 38)], "#ff8a5c", 0.60),
                              ([(38, 8), (42, 10), (43, 14), (48, 16)], "#ff8a5c", 0.55),
                              ([(26, 47), (30, 49), (31, 53), (36, 54)], "#ff8a5c", 0.55),
                              ([(50, 44), (52, 47), (58, 48)], "#c2563a", 0.55)):
            cv.line(pts, col, 1, a, wrap=True)
            cv.px([(pts[1][0], pts[1][1])], "#ffd9a8", a, 1, wrap=True)
            cv.px([(pts[0][0] + 1, pts[0][1] + 1)], "#c2563a", a * 0.8, 1, wrap=True)
        # ash / charcoal deposits
        for cx, cy, rx, ry, col, a in ((22, 12, 8, 4, "#4a2a26", 0.45), (54, 32, 8, 4, "#3d2220", 0.5),
                                       (8, 50, 7, 3, "#47282a", 0.45)):
            X = np.arange(int(cx - rx), int(cx + rx) + 1) + 0.5 - cx
            Y = np.arange(int(cy - ry), int(cy + ry) + 1) + 0.5 - cy
            cov = np.clip(1.0 - ((X[None, :] / rx) ** 2 + (Y[:, None] / ry) ** 2), 0, 1) * 2.1
            dither_region(cv, int(cx - rx), int(cy - ry), cov, col, a, BAYER4, wrap=True)
        for _ in range(18):
            x = int(rng.integers(0, 64)); y = int(rng.integers(6, 62))
            cv.rect(x, y, x + int(rng.integers(1, 3)), y + 1, "#ff8a5c" if rng.random() < 0.25 else "#4a2a26", 0.6, wrap=True)

    return make_floor([(0, "#140a08", 1.0), (1, "#e08a5a", 1.0), (2, "#8e4a36", 0.95), (3, "#57302a", 0.95)],
                      [(0.0, "#3a2320"), (0.5, "#2b1918"), (1.0, "#190f10")], detail, seed=202)


def floor_ice():
    def detail(cv, rng):
        _seam_h(cv, 24, "#0a1626", "#4d7aa6", 0.50, 0.30)
        _seam_h(cv, 45, "#0a1626", "#4d7aa6", 0.50, 0.28)
        for x, y0, y1 in ((18, 4, 24), (50, 4, 24), (38, 24, 45), (8, 24, 45), (58, 45, 64), (28, 45, 64), (0, 45, 64)):
            _seam_v(cv, x, y0, y1, "#0a1626", "#4d7aa6", 0.50, 0.28)
        # ice cracks (bright hairline + dark companion)
        for pts, a in (([(12, 10), (18, 13), (22, 12), (28, 17), (33, 19)], 0.55),
                       ([(44, 28), (48, 33), (46, 38), (53, 42)], 0.50),
                       ([(14, 50), (20, 52), (24, 57), (31, 59)], 0.45),
                       ([(58, 8), (54, 13), (57, 18)], 0.45)):
            cv.line([(x + 1, y + 1) for x, y in pts], "#0c1a2c", 1, a * 0.8, wrap=True)
            cv.line(pts, "#a9d8ff", 1, a, wrap=True)
            cv.px([(pts[1][0], pts[1][1])], "#eef8ff", a, 1, wrap=True)
        # snow / frost patches
        for cx, cy, rx, ry, col, a in ((30, 8, 12, 3, "#cfe4f6", 0.40), (10, 34, 8, 4, "#b9d6ee", 0.30),
                                       (46, 54, 10, 4, "#cfe4f6", 0.30), (60, 36, 6, 3, "#b9d6ee", 0.28)):
            X = np.arange(int(cx - rx), int(cx + rx) + 1) + 0.5 - cx
            Y = np.arange(int(cy - ry), int(cy + ry) + 1) + 0.5 - cy
            cov = np.clip(1.0 - ((X[None, :] / rx) ** 2 + (Y[:, None] / ry) ** 2), 0, 1) * 2.0
            dither_region(cv, int(cx - rx), int(cy - ry), cov, col, a, BAYER4, wrap=True)
        for _ in range(22):
            x = int(rng.integers(0, 64)); y = int(rng.integers(6, 62))
            cv.rect(x, y, x + 1, y + 1, "#bfe0f6" if rng.random() < 0.5 else "#0f1e33", 0.55, wrap=True)

    return make_floor([(0, "#071120", 1.0), (1, "#e6f4ff", 1.0), (2, "#8fbde6", 0.95), (3, "#47719a", 0.95)],
                      [(0.0, "#263a52"), (0.5, "#1c2e46"), (1.0, "#101d31")], detail, seed=303)


def floor_storm():
    def detail(cv, rng):
        for y in (18, 34, 50):
            _seam_h(cv, y, "#0c0d18", "#4a4e6a", 0.55, 0.30)
        # brick vertical joints, staggered
        for row, (ys, ye) in enumerate(((4, 18), (18, 34), (34, 50), (50, 64))):
            off = 0 if row % 2 == 0 else 8
            for x in range(off + 4, 64, 16):
                _seam_v(cv, x, ys, ye, "#0c0d18", "#4a4e6a", 0.55, 0.25)
        # wet sheen + puddles
        for cx, cy, rx, ry, col, a in ((16, 27, 11, 3, "#3d4a6e", 0.55), (46, 11, 9, 2.6, "#36436a", 0.50),
                                       (44, 44, 12, 3, "#3d4a6e", 0.55), (14, 59, 9, 2.5, "#33406a", 0.50)):
            X = np.arange(int(cx - rx), int(cx + rx) + 1) + 0.5 - cx
            Y = np.arange(int(cy - ry), int(cy + ry) + 1) + 0.5 - cy
            cov = np.clip(1.0 - ((X[None, :] / rx) ** 2 + (Y[:, None] / ry) ** 2), 0, 1) * 2.4
            dither_region(cv, int(cx - rx), int(cy - ry), cov, col, a, BAYER4, wrap=True)
            cv.rect(cx - rx // 2, cy - 1, cx + rx // 2, cy, "#8f9fd0", 0.40, wrap=True)
        # pale-gold lightning glints (short, sparse)
        for _ in range(5):
            x = int(rng.integers(0, 64)); y = int(rng.integers(8, 60))
            cv.rect(x, y, x + int(rng.integers(2, 4)), y + 1, "#ffe066", 0.5, wrap=True)
        for _ in range(16):
            x = int(rng.integers(0, 64)); y = int(rng.integers(6, 62))
            cv.rect(x, y, x + 1, y + 1, "#141524", 0.6, wrap=True)

    return make_floor([(0, "#05060c", 1.0), (1, "#ffe066", 1.0), (2, "#b3953f", 0.95), (3, "#57536a", 0.95)],
                      [(0.0, "#2f2f48"), (0.5, "#232338"), (1.0, "#141424")], detail, seed=404)


def floor_citadel():
    def detail(cv, rng):
        _seam_h(cv, 22, "#0c050b", "#4a1c2e", 0.6, 0.30)
        _seam_h(cv, 42, "#0c050b", "#4a1c2e", 0.6, 0.30)
        _seam_h(cv, 58, "#0a0409", "#3e1626", 0.6, 0.25)
        for x, y0, y1 in ((10, 4, 22), (42, 4, 22), (58, 4, 22), (28, 22, 42), (50, 22, 42), (16, 42, 58), (44, 42, 58)):
            _seam_v(cv, x, y0, y1, "#0c050b", "#4a1c2e", 0.6, 0.28)
        # glowing crimson veins
        for pts, a in (([(6, 34), (11, 36), (13, 40)], 0.6), ([(34, 10), (38, 13), (40, 18), (46, 20)], 0.55),
                       ([(22, 50), (27, 52), (29, 56)], 0.5), ([(54, 28), (58, 31), (62, 32)], 0.5)):
            cv.line([(x + 1, y) for x, y in pts], "#7a1e34", 1, a * 0.7, wrap=True)
            cv.line(pts, "#ff4d6d", 1, a, wrap=True)
            cv.px([(pts[1][0], pts[1][1])], "#ffb0bc", a, 1, wrap=True)
        # obsidian chips
        for _ in range(14):
            x = int(rng.integers(0, 64)); y = int(rng.integers(6, 61))
            cv.rect(x, y, x + int(rng.integers(1, 4)), y + 1, "#3e1e32", 0.6, wrap=True)
            if rng.random() < 0.5:
                cv.px([(x, y)], "#6a3550", 0.6, 1, wrap=True)
        for _ in range(12):
            x = int(rng.integers(0, 64)); y = int(rng.integers(6, 61))
            cv.rect(x, y, x + 1, y + 1, "#0e060d", 0.6, wrap=True)

    return make_floor([(0, "#060308", 1.0), (1, "#e8506a", 1.0), (2, "#8c2c42", 0.95), (3, "#4c1c2c", 0.95)],
                      [(0.0, "#2c1622"), (0.5, "#21101b"), (1.0, "#120812")], detail, seed=505)


FLOOR_FUNCS = {"bamboo": floor_bamboo, "castle": floor_castle, "ice": floor_ice, "storm": floor_storm, "citadel": floor_citadel}


# ---------------------------------------------------------------------------
# Extra reusable motifs
# ---------------------------------------------------------------------------


def draw_stone_lantern(cv, cx, base_y, h, c_stone="#16303a", c_dark="#0a1c25", c_light="#2a5a66",
                       c_glow="#8fe7ff", alpha=1.0, wrap=None, glow=True, glow_alpha=0.34):
    """Japanese stone lantern (toro) with a cyan spirit flame inside."""
    cx = int(cx)
    base_y = int(base_y)
    s = h / 34.0

    def Z(v):
        return int(round(v * s))

    top = base_y - Z(34)
    if glow:
        dither_glow(cv, cx, top + Z(18), 2, max(12, Z(26)), c_glow, glow_alpha, 1.9, BAYER4, wrap)
    # base
    cv.poly([(cx - Z(10), base_y), (cx + Z(10), base_y), (cx + Z(8), base_y - Z(4)), (cx - Z(8), base_y - Z(4))], c_stone, alpha, wrap)
    cv.rect(cx - Z(8), base_y - Z(4), cx + Z(8), base_y - Z(3), c_light, alpha * 0.6, wrap)
    # post
    cv.rect(cx - Z(4), base_y - Z(19), cx + Z(4), base_y - Z(4), c_stone, alpha, wrap)
    cv.rect(cx + Z(2), base_y - Z(19), cx + Z(4), base_y - Z(4), c_light, alpha * 0.55, wrap)
    cv.rect(cx - Z(4), base_y - Z(19), cx - Z(2), base_y - Z(4), c_dark, alpha * 0.8, wrap)
    # platform
    cv.poly([(cx - Z(7), base_y - Z(19)), (cx + Z(7), base_y - Z(19)), (cx + Z(9), base_y - Z(22)), (cx - Z(9), base_y - Z(22))], c_stone, alpha, wrap)
    # light box
    cv.rect(cx - Z(6), base_y - Z(28), cx + Z(6), base_y - Z(22), c_stone, alpha, wrap)
    cv.rect(cx - Z(3), base_y - Z(27), cx + Z(3), base_y - Z(23), c_dark, alpha, wrap)
    cv.rect(cx - Z(2), base_y - Z(26), cx + Z(2), base_y - Z(24), c_glow, alpha, wrap)
    # roof
    cv.poly([(cx - Z(11), base_y - Z(27)), (cx - Z(5), base_y - Z(31)), (cx + Z(6), base_y - Z(31)), (cx + Z(11), base_y - Z(27))], c_stone, alpha, wrap)
    cv.rect(cx - Z(9), base_y - Z(28), cx + Z(9), base_y - Z(27), c_dark, alpha, wrap)
    cv.rect(cx - Z(5), base_y - Z(31), cx + Z(6), base_y - Z(30), c_light, alpha * 0.7, wrap)
    cv.rect(cx - Z(2), base_y - Z(34), cx + Z(2), base_y - Z(31), c_stone, alpha, wrap)


def draw_bamboo_far_cluster(cv, x, base_y, n, hmin, hmax, colors, rng, wrap=None, alpha=0.9, leaf_tick=None):
    """Simple distant bamboo clump (thin stalks + tiny leaf ticks)."""
    for _ in range(n):
        sx = int(x + rng.integers(-16, 17))
        hh = int(rng.integers(hmin, hmax + 1))
        col = colors[int(rng.integers(0, len(colors)))]
        wdt = 2 if rng.random() < 0.3 else 1
        ty = int(base_y - hh)
        cv.rect(sx, ty, sx + wdt, base_y, col, alpha, wrap)
        if leaf_tick is not None:
            for _k in range(2):
                ly = ty + int(rng.integers(0, max(2, hh // 2)))
                side = -1 if rng.random() < 0.5 else 1
                cv.line([(sx + side, ly), (sx + side * int(rng.integers(3, 7)), ly + int(rng.integers(1, 4)))], leaf_tick, 1, alpha * 0.9, wrap)


# ---------------------------------------------------------------------------
# THEME: BAMBOO (竹林の月) — teal night, pale cyan moon, bamboo grove + torii
# ---------------------------------------------------------------------------


def bamboo_sky():
    cv = Canvas(fill="#04080f")
    stops = [(0.0, "#02060c"), (0.22, "#05101b"), (0.46, "#091c2b"), (0.68, "#0f2e40"), (0.83, "#174357"),
             (0.93, "#20586b"), (1.0, "#153748")]
    sky_ramp(cv, stops, 20, BAYER8)
    # horizon glow + ground haze
    ys = np.arange(H, dtype=np.float32) + 0.5
    cov = np.clip((ys - 176) / 70.0, 0, 1) ** 1.6
    dither_region(cv, 0, 0, np.repeat(cov[:, None], W, axis=1), "#3d8a8c", 0.34, BAYER8)
    cov2 = np.clip((ys - 226) / 26.0, 0, 1) ** 1.2
    dither_region(cv, 0, 0, np.repeat(cov2[:, None], W, axis=1), "#0f3446", 0.85, BAYER8)
    cv.rect(0, 252, W, H, "#0b2433")
    # stars
    add_stars(cv, 5101, 150, y_max=200, excl=((470, 84, 82),), twinkles=7,
              colors=("#e9f2f4", "#9fd8e6", "#f2d28a"))
    # moon
    draw_moon(cv, 470, 84, 38, "#ecf4e6", "#fbfff4", "#b7d6d4", "#7fe7ff", 0.38, seed=11, mare="#a8c9c8",
              halo_outer=2.9, halo_inner=1.6)
    # thin clouds (woodblock mist bars)
    cl = [(-10, 150, 190, 7, 0.55), (300, 128, 150, 5, 0.5), (382, 104, 122, 5, 0.8), (165, 190, 230, 8, 0.55),
          (470, 186, 170, 7, 0.55), (60, 206, 180, 8, 0.5), (520, 36, 110, 4, 0.4), (230, 54, 120, 4, 0.35)]
    for (x, y, L, t, a) in cl:
        draw_kasumi(cv, x, y, L, t, "#1b4a5e", hi="#3a7f92", lo="#123444", alpha=a, hi_alpha=0.55, lo_alpha=0.6)
    return cv


def bamboo_far():
    cv = Canvas(wrap=True)
    rng = np.random.default_rng(5202)
    c1 = ridge_curve(205, 24, 21, harm=(1, 2, 3, 5, 7), peaks=((118, 18, 120, 1.25, 0), (430, 24, 140, 1.15, 0), (606, 14, 96, 1.2, 0)))
    fill_ridge(cv, c1, "#143c50", rim="#22586c", rim_px=2, rim_alpha=0.95, rim2="#1a4a60")
    # bamboo clumps on the first ridge
    for x in (40, 88, 182, 236, 300, 398, 462, 540, 604, 632):
        draw_bamboo_far_cluster(cv, x, c1[int(x) % W] + 3, 7, 14, 34, ("#113648", "#0f3042", "#164056"), rng, alpha=0.95,
                                leaf_tick="#123a4d")
    # small far pagoda
    bx = 352
    by = int(c1[bx]) + 5
    draw_pagoda(cv, bx, by, tiers=5, wall_w=18, wall_h=5, roof_h=4, shrink=0.86, overhang=5, c_wall="#102f41",
                c_wall_dark="#0c2534", c_roof="#0d2839", c_roof_dark="#0a2030", c_rim="#2c677c", rim_alpha=0.7,
                c_spire="#173e52", c_spire_rim="#34748a", spire_h=13)
    c2 = ridge_curve(228, 14, 22, harm=(1, 2, 3, 4, 6), peaks=((258, 14, 110, 1.3, 0), (556, 12, 96, 1.25, 0), (30, 10, 80, 1.3, 0)))
    fill_ridge(cv, c2, "#0f2b3d", rim="#1b4659", rim_px=1, rim_alpha=0.85)
    for x in (18, 64, 124, 292, 330, 500, 584, 622):
        draw_bamboo_far_cluster(cv, x, c2[int(x) % W] + 3, 8, 18, 40, ("#0d2637", "#0c2433", "#113046"), rng, alpha=0.95,
                                leaf_tick="#0f2c3d")
    # mist strips near horizon (wrapped)
    for (x, y, L, t, a) in ((14, 228, 210, 6, 0.42), (330, 236, 190, 5, 0.38), (470, 222, 150, 5, 0.35)):
        draw_kasumi(cv, x, y, L, t, "#1d4d61", hi="#2d6c80", alpha=a, hi_alpha=0.55, wrap=True)
    cv.rect(0, 246, W, H, "#0d2838")
    return cv


def bamboo_mid():
    cv = Canvas(wrap=True)
    rng = np.random.default_rng(5303)
    # ground band
    cv.rect(0, 246, W, H, "#081821")
    cv.rect(0, 244, W, 246, "#0e2a36")
    cv.rect(0, 246, W, 248, "#0a1e29")
    # dim back bamboo through the centre (low contrast)
    for x in (178, 204, 232, 268, 296, 334, 362, 402, 438, 468):
        top = int(rng.integers(118, 186))
        draw_bamboo(cv, x, 252, top, 3 if x % 2 else 2, "#0d2732", "#163f4a", "#1a4a54",
                    ("#103540", "#154552"), leaf_alpha=0.8, alpha=0.9, rng=rng, leaf_amount=0.75)
    # left grove (crosses the tile seam: stalks at x=0..)
    left = [(-2, 4, 14), (8, 5, 58), (19, 4, 28), (30, 5, 8), (42, 4, 86), (53, 5, 34), (64, 3, 120), (74, 4, 52),
            (84, 5, 16), (95, 3, 132), (106, 4, 74), (117, 3, 146), (142, 3, 106), (152, 2, 158)]
    for (x, w, top) in left:
        main = ("#0f2c36", "#12363f", "#0b232d")[x % 3]
        draw_bamboo(cv, x, 252, top, w, main, "#1f5c60", "#2c787a", ("#144651", "#1d5d61", "#0f3741", "#236a6c"),
                    rng=rng, dark="#081a22")
    # right grove (tallest at the seam)
    right = [(496, 3, 150), (508, 4, 112), (520, 3, 132), (532, 4, 88), (544, 5, 104), (556, 4, 62), (568, 5, 36),
             (580, 4, 72), (591, 5, 18), (602, 4, 46), (613, 5, 10), (624, 4, 56), (633, 5, 22), (640, 4, 68)]
    for (x, w, top) in right:
        main = ("#12363f", "#0f2c36", "#0b232d")[x % 3]
        draw_bamboo(cv, x, 252, top, w, main, "#1f5c60", "#2c787a", ("#144651", "#1d5d61", "#0f3741", "#236a6c"),
                    rng=rng, dark="#081a22")
    # centre bushes along the horizon line
    for (x, h, sp) in ((212, 30, 12), (272, 24, 10), (330, 32, 13), (388, 26, 11), (452, 30, 12)):
        draw_grass(cv, x, 254, h, "#0e2d38", 0.95, True, rng, blades=7, spread=sp, thick=2)
        for _ in range(2):
            draw_leaf_cluster(cv, x + int(rng.integers(-14, 15)), 252 - int(rng.integers(4, 14)), 1 if rng.random() < 0.5 else -1,
                              int(rng.integers(10, 16)), "#134450", 0.95, True, rng, 3)
    # horizon mist strips (wrap-safe)
    for (x, y, L, t, a) in ((30, 234, 190, 6, 0.34), (360, 238, 180, 5, 0.30), (540, 230, 150, 5, 0.28)):
        draw_kasumi(cv, x, y, L, t, "#1b4a5c", hi="#2c6c80", alpha=a, hi_alpha=0.5, wrap=True)
    # torii shrine gate (left of centre)
    dither_glow(cv, 132, 240, 10, 60, "#7fe7ff", 0.10, 2.0, BAYER4, True)
    draw_torii(cv, 132, 252, 80, 96, "#7c2436", c_dark="#3e1420", c_light="#c84a5c", wrap=True,
               stone="#16323c", tablet="#8f2c3e", tablet_mark="#f2d28a")
    # stone lantern beside the gate
    draw_stone_lantern(cv, 190, 253, 36, c_stone="#143039", c_dark="#0a1c25", c_light="#2c5c68", c_glow="#8fe7ff", wrap=True)
    # low grass in front
    for (x, h, sp) in ((70, 16, 10), (240, 14, 9), (300, 18, 10), (420, 15, 9), (476, 16, 9)):
        draw_grass(cv, x, 254, h, "#0b2530", 0.95, True, rng, blades=6, spread=sp, thick=1)
    return cv


def bamboo_near():
    cv = Canvas(wrap=True)
    rng = np.random.default_rng(5404)
    c = "#030b11"
    c2 = "#071720"
    # tall clumps only at tile edges (x<70 / x>570); wrapped so the tile seam is framed
    draw_grass(cv, 6, 300, 78, c, 0.93, True, rng, blades=16, spread=30, lean=0.10, thick=2)
    draw_grass(cv, 52, 310, 62, c, 0.9, True, rng, blades=11, spread=20, lean=-0.12, thick=2)
    draw_grass(cv, 634, 302, 80, c, 0.93, True, rng, blades=16, spread=30, lean=-0.10, thick=2)
    draw_grass(cv, 590, 312, 58, c, 0.9, True, rng, blades=10, spread=18, lean=0.12, thick=2)
    for (x, y, side, L) in ((4, 250, 1, 26), (16, 232, 1, 22), (630, 246, -1, 28), (642, 234, -1, 24), (30, 268, 1, 18)):
        draw_leaf_cluster(cv, x, y, side, L, c, 0.92, True, rng, 3)
    # sparse low tufts inside (bases below y=300, tips stay under ~y=284)
    for x in (118, 196, 286, 372, 452, 536):
        bx = x + int(rng.integers(-12, 13))
        draw_grass(cv, bx, int(rng.integers(330, 350)), int(rng.integers(28, 40)), c if rng.random() < 0.6 else c2,
                   0.85, True, rng, blades=6, spread=16, thick=1)
    # a few dark rim blades
    for (x, b, h, l) in ((14, 300, 70, 0.1), (628, 302, 68, -0.1), (70, 330, 34, 0.15)):
        draw_grass(cv, x, b, h, c2, 0.5, True, rng, blades=4, spread=8, lean=l, thick=1)
    return cv


def draw_tenshu(cv, cx, base_y, tiers=3, base_w=84, tier_h=18, roof_h=13, shrink=0.8, overhang=18,
                c_wall="#2c1a22", c_wall_dark="#1a0e16", c_roof="#1a0d18", c_roof_dark="#0e0710",
                c_rim="#ff8a5c", rim_alpha=0.5, c_window="#ff9a5c", c_window_hi="#ffe0a0", lit_ratio=0.4,
                alpha=1.0, wrap=None, seed=5, plinth=None, tiles=None, lift=None, alpha_win=0.95):
    """Keep / turret with sloped stone plinth, plastered tiers, tile roofs."""
    rng = np.random.default_rng(seed)
    cx = int(cx)
    y = int(base_y)
    ww = float(base_w)
    if plinth is not None:
        ph = max(6, int(tier_h * 0.6))
        cv.poly([(cx - ww / 2 - 8, y), (cx + ww / 2 + 8, y), (cx + ww / 2 + 2, y - ph), (cx - ww / 2 - 2, y - ph)], plinth, alpha, wrap)
        cv.rect(cx - int(ww / 2) - 6, y - ph, cx + int(ww / 2) + 6, y - ph + 2, c_rim, alpha * rim_alpha * 0.8, wrap)
        for k in range(3):
            yy = y - ph + 4 + k * 5
            if yy < y:
                cv.rect(cx - int(ww / 2) - 3 + k, yy, cx + int(ww / 2) + 3 - k, yy + 1, c_wall_dark, alpha * 0.6, wrap)
        y -= ph - 1
    for i in range(tiers):
        w = int(round(ww))
        xl = cx - w // 2
        xr = xl + w
        yt = y - tier_h
        cv.rect(xl, yt, xr, y, c_wall, alpha, wrap)
        cv.rect(xl, yt, xl + max(2, w // 4), y, c_wall_dark, alpha, wrap)
        cv.rect(xr - max(2, w // 6), yt, xr, y, c_wall_dark, alpha * 0.7, wrap)
        cv.rect(xl, y - 2, xr, y, c_wall_dark, alpha * 0.85, wrap)
        cv.rect(xl + 1, yt, xr - 1, yt + 1, c_wall_dark, alpha * 0.6, wrap)
        # windows (lit or dark slits)
        if c_window is not None:
            nwin = max(2, w // 20)
            span = w - 12
            for k in range(nwin):
                wx = int(xl + 6 + (k + 0.5) * span / nwin) - 2
                lit = rng.random() < lit_ratio
                if lit:
                    cv.rect(wx, yt + 4, wx + 5, yt + tier_h - 4, c_window, alpha * alpha_win, wrap)
                    cv.rect(wx + 1, yt + 6, wx + 3, yt + tier_h - 6, c_window_hi or c_window, alpha * alpha_win, wrap)
                    cv.rect(wx + 2, yt + 4, wx + 3, yt + tier_h - 4, c_wall_dark, alpha * 0.9, wrap)
                else:
                    cv.rect(wx + 1, yt + 5, wx + 4, yt + tier_h - 5, c_wall_dark, alpha * 0.95, wrap)
        hw = w // 2 + overhang
        draw_roof(cv, cx, yt + 2, hw, roof_h, c_roof, c_roof_dark, c_rim, rim_alpha, wrap, lift=lift, alpha=alpha,
                  tiles=tiles, curve=0.4)
        y = yt + 2 - roof_h + 2
        ww *= shrink
    # ridge ornaments (shachihoko) on the top roof
    th = max(1, int((ww / shrink / 2 + overhang) * 0.4))
    for sgn in (-1, 1):
        ox = cx + sgn * th
        cv.poly([(ox - sgn * 2, y - 1), (ox + sgn * 2, y - 6), (ox + sgn * 4, y - 7), (ox + sgn * 3, y - 2), (ox + sgn * 1, y + 1)],
                c_roof, alpha, wrap)
        if c_rim is not None:
            cv.px([(ox + sgn * 4, y - 7)], c_rim, alpha * rim_alpha, 1, wrap)
    return y


def castle_sky():
    cv = Canvas(fill="#080812")
    stops = [(0.0, "#07070f"), (0.2, "#110e1c"), (0.42, "#21111e"), (0.6, "#3c1820"), (0.75, "#642522"),
             (0.86, "#8e3725"), (0.94, "#bd542c"), (1.0, "#6a2a22")]
    sky_ramp(cv, stops, 20, BAYER8)
    ys = np.arange(H, dtype=np.float32) + 0.5
    cov = np.clip((ys - 130) / 110.0, 0, 1) ** 1.4
    dither_region(cv, 0, 0, np.repeat(cov[:, None], W, axis=1), "#ff8a5c", 0.22, BAYER8)
    # hazy ember sun low on the right
    dither_glow(cv, 452, 190, 26, 190, "#ff8a5c", 0.30, 1.8, BAYER8)
    draw_moon(cv, 452, 188, 30, "#ffb469", "#ffd79a", "#ef8646", "#ff8a5c", 0.42, seed=31, mare="#f09a56",
              halo_outer=2.2, halo_inner=1.5, sh=0.26)
    # sparse dim stars up high
    add_stars(cv, 6101, 46, y_max=120, colors=("#ffd9a8", "#f2e2c8", "#ff9a6a"), amin=0.15, amax=0.55,
              excl=((452, 188, 70),), twinkles=2)
    # smoke / cloud banks: dark maroon with ember-lit undersides
    clouds = [(6, 84, 200, 10, 0.9, "#191019", "#6a2a24"), (240, 56, 180, 9, 0.9, "#1d111b", "#4e2022"),
              (400, 104, 230, 10, 0.92, "#1a101b", "#8a3a26"), (120, 148, 170, 8, 0.85, "#24131d", "#a84a2c"),
              (500, 152, 160, 8, 0.88, "#22121c", "#b8502c"), (300, 172, 140, 6, 0.8, "#2c1620", "#c25a30"),
              (56, 196, 150, 6, 0.75, "#2a1520", "#a8462a"), (470, 208, 190, 6, 0.7, "#2a1520", "#b04c2a"),
              (520, 22, 150, 7, 0.8, "#150e18", "#3c1a20"), (160, 16, 130, 6, 0.75, "#130d17", "#341820"),
              (318, 26, 150, 6, 0.72, "#140e18", "#3a1a20"), (46, 50, 160, 7, 0.8, "#170e18", "#4a1f22"),
              (352, 72, 130, 5, 0.6, "#1b101b", "#5a2424")]
    for (x, y, L, t, a, col, lo) in clouds:
        draw_kasumi(cv, x, y, L, t, col, hi=None, lo=lo, alpha=a, lo_alpha=0.75)
    # embers drifting upward
    rng = np.random.default_rng(6102)
    for _ in range(70):
        x = int(rng.integers(0, W)); y = int(rng.integers(30, 246))
        col = ("#ffd08a", "#ff8a5c", "#f2d28a", "#ffb36a")[int(rng.integers(0, 4))]
        a = rng.uniform(0.25, 0.85)
        sz = 2 if rng.random() < 0.2 else 1
        cv.rect(x, y, x + sz, y + sz, col, a)
    # ground haze
    cov2 = np.clip((ys - 226) / 26.0, 0, 1) ** 1.2
    dither_region(cv, 0, 0, np.repeat(cov2[:, None], W, axis=1), "#3a1a1e", 0.85, BAYER8)
    cv.rect(0, 252, W, H, "#2a1218")
    return cv


def castle_far():
    cv = Canvas(wrap=True)
    rng = np.random.default_rng(6202)
    c1 = ridge_curve(206, 20, 41, harm=(1, 2, 3, 5, 7), peaks=((70, 20, 110, 1.15, 0), (300, 14, 120, 1.3, 0), (566, 22, 130, 1.2, 0)))
    fill_ridge(cv, c1, "#321625", rim="#5e2a2c", rim_px=2, rim_alpha=0.9, rim2="#42202a")
    # far keep silhouettes
    bx = 216
    draw_pagoda(cv, bx, int(c1[bx]) + 5, tiers=4, wall_w=44, wall_h=10, roof_h=8, shrink=0.78, overhang=11,
                c_wall="#25121f", c_wall_dark="#1a0c17", c_roof="#1a0d1a", c_roof_dark="#120813", c_rim="#ff8a5c",
                rim_alpha=0.45, c_window="#ff9a5c", c_window_hi="#ffc27a", spire_h=15, c_spire="#24121e",
                c_spire_rim="#ff8a5c", lift=3, lit_ratio=0.35, seed=7)
    bx2 = 128
    draw_pagoda(cv, bx2, int(c1[bx2]) + 5, tiers=3, wall_w=28, wall_h=8, roof_h=6, shrink=0.8, overhang=8,
                c_wall="#23111e", c_wall_dark="#180b16", c_roof="#180c18", c_roof_dark="#100812", c_rim="#e07a4c",
                rim_alpha=0.35, c_window="#ff9a5c", c_window_hi="#ffc27a", spire_h=8, c_spire="#20101c", lift=2,
                lit_ratio=0.3, seed=8)
    # ridge walls with tiny merlons
    for x in range(150, 640, 9):
        col = int(x) % W
        if c1[col] > 190:
            continue
        cv.rect(x, int(c1[col]) - 3, x + 5, int(c1[col]) + 1, "#241320", 0.95, True)
    c2 = ridge_curve(228, 12, 42, harm=(1, 2, 3, 4, 6), peaks=((190, 12, 90, 1.3, 0), (468, 12, 100, 1.25, 0)))
    fill_ridge(cv, c2, "#211122", rim="#3e1c28", rim_px=1, rim_alpha=0.9)
    for (tx, tw_, th_) in ((56, 32, 10), (404, 28, 9), (600, 36, 11), (310, 22, 8)):
        by = int(c2[tx]) + 2
        cv.rect(tx - tw_ // 2 + 3, by - th_, tx + tw_ // 2 - 3, by + 2, "#28131f", 0.95, True)
        draw_roof(cv, tx, by - th_ + 2, tw_ // 2, 8, "#1a0d18", "#110812", "#ff8a5c", 0.4, True, lift=3)
    # ember mist (wrapped)
    for (x, y, L, t, a) in ((10, 230, 220, 6, 0.42), (300, 238, 200, 5, 0.38), (480, 226, 170, 5, 0.34)):
        draw_kasumi(cv, x, y, L, t, "#7a3026", hi="#d86a3e", lo="#4a1e22", alpha=a, hi_alpha=0.5, wrap=True)
    cv.rect(0, 247, W, H, "#1c0e18")
    return cv


def castle_mid():
    cv = Canvas(wrap=True)
    rng = np.random.default_rng(6303)
    cv.rect(0, 246, W, H, "#150c14")
    cv.rect(0, 244, W, 246, "#2a1620")
    cv.rect(0, 246, W, 248, "#1c0f18")

    # --- left gatehouse rampart + turret
    cv.poly([(8, 254), (134, 254), (122, 212), (22, 212)], "#26141f", 1.0, True)
    for yy in range(216, 254, 5):
        inset = int((254 - yy) * 0.14)
        cv.rect(10 + inset, yy, 132 - inset, yy + 1, "#1a0c16", 0.6, True)
        for xx in range(22 + inset + ((yy // 5) % 2) * 9, 126 - inset, 18):
            cv.rect(xx, yy - 5, xx + 1, yy, "#1a0c16", 0.5, True)
    cv.rect(22, 212, 122, 214, "#6e322a", 0.75, True)
    draw_tenshu(cv, 70, 214, tiers=2, base_w=60, tier_h=17, roof_h=12, shrink=0.8, overhang=15,
                c_wall="#2e1a22", c_wall_dark="#1b0e16", c_roof="#1b0e19", c_roof_dark="#100811",
                c_rim="#e0703e", rim_alpha=0.6, c_window="#ff9a5c", c_window_hi="#ffe0a0", lit_ratio=0.5,
                seed=13, tiles="#2c1620")
    # banner on left turret
    draw_banner(cv, 26, 148, 12, 44, 236, "#1a0d16", "#8f2233", "#5c1524", c_border="#d94a52", crest=5, crest_col="#f2d28a", wrap=True)

    # --- right main keep on a tall rampart (crosses the tile seam at x=640)
    cv.poly([(484, 254), (652, 254), (638, 204), (500, 204)], "#281520", 1.0, True)
    for yy in range(210, 254, 5):
        inset = int((254 - yy) * 0.15)
        cv.rect(488 + inset, yy, 648 - inset, yy + 1, "#1b0e18", 0.6, True)
        for xx in range(500 + inset + ((yy // 5) % 2) * 10, 642 - inset, 20):
            cv.rect(xx, yy - 5, xx + 1, yy, "#1b0e18", 0.5, True)
    cv.rect(500, 204, 638, 206, "#7a362a", 0.8, True)
    # battlement spikes along rampart
    for xx in range(498, 644, 16):
        cv.rect(xx, 200, xx + 8, 206, "#2c1621", 1.0, True)
        cv.rect(xx, 200, xx + 8, 201, "#a04c34", 0.6, True)
    draw_tenshu(cv, 566, 206, tiers=3, base_w=86, tier_h=19, roof_h=14, shrink=0.8, overhang=19,
                c_wall="#301c24", c_wall_dark="#1c0f17", c_roof="#1b0e19", c_roof_dark="#100811",
                c_rim="#ef7a40", rim_alpha=0.62, c_window="#ff9a5c", c_window_hi="#ffe0a0", lit_ratio=0.55,
                seed=14, plinth="#1e1019", tiles="#2e1822")
    draw_tenshu(cv, 622, 214, tiers=2, base_w=40, tier_h=15, roof_h=11, shrink=0.8, overhang=11,
                c_wall="#2a1820", c_wall_dark="#190d15", c_roof="#1a0d18", c_roof_dark="#0f0811",
                c_rim="#e0703e", rim_alpha=0.55, c_window="#ff9a5c", c_window_hi="#ffe0a0", lit_ratio=0.4,
                seed=15, tiles="#2c1620")

    # --- centre wall with merlons
    cv.rect(124, 234, 500, 256, "#22121d", 1.0, True)
    cv.rect(124, 234, 500, 236, "#4a2428", 0.8, True)
    for yy in range(240, 254, 5):
        cv.rect(126, yy, 498, yy + 1, "#180c16", 0.55, True)
        for xx in range(130 + ((yy // 5) % 2) * 9, 496, 18):
            if rng.random() < 0.8:
                cv.rect(xx, yy - 5, xx + 1, yy, "#180c16", 0.5, True)
    for xx in range(128, 494, 26):
        cv.rect(xx, 228, xx + 15, 236, "#26141f", 1.0, True)
        cv.rect(xx, 228, xx + 15, 229, "#8a402e", 0.7, True)
        cv.rect(xx + 15, 228, xx + 16, 236, "#150b14", 0.8, True)
    # arrow slits
    for xx in (182, 262, 384, 452):
        cv.rect(xx, 240, xx + 2, 245, "#ff9a5c", 0.75, True)
        cv.rect(xx, 242, xx + 2, 243, "#ffe0a0", 0.7, True)

    # --- nobori banners in the centre (narrow, dark enough for the combat band)
    draw_banner(cv, 214, 150, 13, 46, 234, "#1b0e17", "#8f2233", "#5a1523", c_border="#d94a52", crest=5, crest_col="#f2d28a", wrap=True)
    draw_banner(cv, 318, 158, 13, 40, 234, "#1b0e17", "#7e1f30", "#50131f", c_border="#c8454c", crest=5, crest_col="#f2d28a", wrap=True)
    draw_banner(cv, 424, 146, 13, 48, 234, "#1b0e17", "#8f2233", "#5a1523", c_border="#d94a52", crest=5, crest_col="#f2d28a", wrap=True)

    # --- braziers on the wall
    for bx, seed in ((166, 3), (474, 4)):
        dither_glow(cv, bx, 220, 3, 26, "#ff8a5c", 0.30, 1.9, BAYER4, True)
        cv.line([(bx - 5, 234), (bx - 3, 228)], "#140b12", 2, 1.0, True)
        cv.line([(bx + 5, 234), (bx + 3, 228)], "#140b12", 2, 1.0, True)
        cv.poly([(bx - 8, 220), (bx + 8, 220), (bx + 5, 228), (bx - 5, 228)], "#1c1016", 1.0, True)
        cv.rect(bx - 8, 220, bx + 8, 221, "#c2563a", 0.9, True)
        draw_flame(cv, bx, 220, 11, 15, "#ff7a48", "#ffb05c", "#fff0b8", 1.0, True, seed)
    # ember mist strips
    for (x, y, L, t, a) in ((24, 236, 190, 5, 0.30), (350, 240, 180, 5, 0.26), (540, 232, 150, 5, 0.26)):
        draw_kasumi(cv, x, y, L, t, "#6e2e26", hi="#d0603a", lo="#3e1a1e", alpha=a, hi_alpha=0.5, wrap=True)
    return cv


def castle_near():
    cv = Canvas(wrap=True)
    rng = np.random.default_rng(6404)
    c = "#0c0610"
    c2 = "#24101a"
    # edge framing: torn banner pole (left) and leaning spear (right)
    cv.rect(34, 228, 37, 340, c, 0.95, True)
    cv.poly([(37, 234), (58, 240), (52, 252), (58, 262), (44, 274), (37, 268)], c, 0.93, True)
    cv.line([(37, 234), (58, 240)], c2, 1, 0.5, True)
    cv.rect(31, 232, 40, 235, c, 0.95, True)
    draw_grass(cv, 30, 336, 66, c, 0.93, True, rng, blades=13, spread=24, thick=2)
    draw_grass(cv, 62, 318, 40, c, 0.9, True, rng, blades=8, spread=16, thick=2)
    # right: broken spear + grass
    cv.line([(612, 330), (596, 246)], c, 5, 0.95, True)
    cv.poly([(592, 250), (598, 232), (601, 248)], "#3a1c22", 0.9, True)
    cv.line([(614, 322), (606, 300)], c2, 2, 0.6, True)
    draw_grass(cv, 612, 332, 62, c, 0.93, True, rng, blades=12, spread=22, lean=-0.08, thick=2)
    draw_grass(cv, 580, 320, 36, c, 0.9, True, rng, blades=7, spread=14, thick=2)
    # interior low tufts and stuck arrows (tips stay around/below y=288)
    for x in (112, 188, 262, 344, 418, 492, 546):
        bx = x + int(rng.integers(-10, 11))
        draw_grass(cv, bx, int(rng.integers(326, 344)), int(rng.integers(26, 40)), c if rng.random() < 0.65 else c2, 0.86, True, rng,
                   blades=6, spread=15, thick=1)
    for (ax, ay, ang) in ((146, 336, -0.22), (296, 342, 0.18), (462, 334, -0.15), (528, 340, 0.25)):
        tx = ax + math.sin(ang) * 46
        ty = ay - math.cos(ang) * 46
        cv.line([(ax, ay), (tx, ty)], c, 2, 0.9, True)
        d = 1 if ang < 0 else -1
        cv.line([(tx - 3, ty + 2), (tx, ty), (tx + 3, ty + 2)], c2, 2, 0.8, True)
    # rocks
    for (rx, ry, rxr, ryr) in ((90, 342, 26, 12), (300, 352, 34, 12), (560, 346, 22, 10)):
        cv.disc(rx, ry, rxr, ryr, c, 0.92, True)
        cv.line([(rx - rxr + 4, ry - ryr + 3), (rx + rxr - 6, ry - ryr + 3)], c2, 1, 0.45, True)
    return cv


# ---------------------------------------------------------------------------
# THEME: ICE (氷結の社) — cold blue night, pale ice moon, glacial spires & dead pines
# ---------------------------------------------------------------------------


def ice_sky():
    cv = Canvas(fill="#030812")
    stops = [(0.0, "#02060f"), (0.2, "#061120"), (0.44, "#0b1f3a"), (0.66, "#133154"), (0.83, "#1c4670"),
             (0.93, "#2c6896"), (1.0, "#173a5c")]
    sky_ramp(cv, stops, 20, BAYER8)
    ys = np.arange(H, dtype=np.float32) + 0.5
    cov = np.clip((ys - 168) / 80.0, 0, 1) ** 1.6
    dither_region(cv, 0, 0, np.repeat(cov[:, None], W, axis=1), "#4f9ccc", 0.30, BAYER8)
    cov2 = np.clip((ys - 226) / 26.0, 0, 1) ** 1.2
    dither_region(cv, 0, 0, np.repeat(cov2[:, None], W, axis=1), "#0e2744", 0.85, BAYER8)
    cv.rect(0, 252, W, H, "#0b2038")
    add_stars(cv, 7101, 175, y_max=210, excl=((176, 78, 74),), twinkles=8,
              colors=("#f2f8ff", "#a9d8ff", "#cfe4f6"))
    draw_moon(cv, 176, 78, 33, "#eef6ff", "#ffffff", "#bcd6ee", "#a9d8ff", 0.40, seed=41, mare="#a9c6e2",
              halo_outer=2.8, halo_inner=1.6)
    cl = [(330, 64, 150, 5, 0.42), (60, 128, 160, 5, 0.45), (420, 132, 190, 6, 0.5), (106, 100, 96, 4, 0.7),
          (250, 190, 210, 7, 0.45), (480, 200, 160, 6, 0.45), (540, 30, 120, 4, 0.35)]
    for (x, y, L, t, a) in cl:
        draw_kasumi(cv, x, y, L, t, "#1b3f66", hi="#4f84b2", lo="#122c4a", alpha=a, hi_alpha=0.55)
    # drifting ice crystals
    rng = np.random.default_rng(7102)
    for _ in range(36):
        x = int(rng.integers(0, W)); y = int(rng.integers(120, 240))
        cv.px([(x, y)], "#dff1ff", rng.uniform(0.25, 0.7), 1)
    return cv


def ice_far():
    cv = Canvas(wrap=True)
    peaks = ((42, 84, 66, 1.1, 0), (148, 98, 82, 1.08, 0), (262, 62, 58, 1.15, 0), (356, 86, 78, 1.1, 0),
             (468, 70, 66, 1.2, 0), (566, 94, 86, 1.08, 0), (628, 52, 50, 1.2, 0))
    c1 = ridge_curve(224, 9, 61, harm=(1, 3, 5, 7), peaks=peaks, floor_y=224)
    fill_ridge(cv, c1, "#1a3e64", rim="#2f5f8c", rim_px=2, rim_alpha=0.95)
    # snow fields on the upper part of each peak
    xs = np.arange(W, dtype=np.float32)
    sdepth = 15.0 + 7.0 * np.sin(2 * math.pi * 3 * xs / W + 0.6) + 4.0 * np.sin(2 * math.pi * 7 * xs / W + 1.9)
    ys = np.arange(H, dtype=np.float32)[:, None]
    yt = np.rint(c1).astype(np.int32)
    snow = ((ys >= yt[None, :]) & (ys < (yt + sdepth)[None, :])).astype(np.float32)
    cv.over_mask(0, 0, snow, "#b7d5ee", 0.96)
    rim = ((ys >= yt[None, :]) & (ys < (yt + 3)[None, :])).astype(np.float32)
    cv.over_mask(0, 0, rim, "#f0f8ff", 0.95)
    # shadowed flank lines inside the snow
    shade = ((ys >= (yt + sdepth - 4)[None, :]) & (ys < (yt + sdepth - 1)[None, :]) &
             ((np.sin(2 * math.pi * 5 * xs / W + 0.3) * 0.5 + 0.5) < 0.55)[None, :]).astype(np.float32)
    cv.over_mask(0, 0, shade, "#8fb8da", 0.55)
    # nearer ridge with small pines
    c2 = ridge_curve(237, 8, 62, harm=(1, 2, 3, 5), peaks=((110, 10, 86, 1.35, 0), (430, 12, 96, 1.3, 0), (610, 8, 60, 1.3, 0)), floor_y=238)
    fill_ridge(cv, c2, "#12294a", rim="#3f6f9e", rim_px=1, rim_alpha=0.9)
    rng = np.random.default_rng(7202)
    for x, hh, ln in ((28, 26, 1), (74, 34, -1), (196, 28, 1), (300, 22, 0), (336, 30, -1), (500, 26, 1), (548, 34, 0), (598, 24, -1)):
        by = int(c2[x % W]) + 4
        cv.rect(x - 1, by - hh, x + 1, by, "#0f2744", 0.95, True)
        for k in range(4):
            yy = by - hh + 4 + k * max(3, hh // 5)
            ww = int(hh * (0.14 + 0.07 * k) * (1 if k % 2 == 0 else -1))
            cv.poly([(x, yy), (x + ww, yy + 3), (x + ww, yy + 5), (x, yy + 2)], "#0f2744", 0.95, True)
            cv.line([(x + (1 if ww > 0 else -1), yy + 1), (x + ww, yy + 4)], "#d7e9fa", 1, 0.8, True)
    for (x, y, L, t, a) in ((18, 228, 200, 6, 0.36), (310, 238, 190, 5, 0.32), (490, 228, 170, 5, 0.30)):
        draw_kasumi(cv, x, y, L, t, "#2f5c88", hi="#6fa3cf", alpha=a, hi_alpha=0.5, wrap=True)
    cv.rect(0, 248, W, H, "#0d2440")
    return cv


def ice_mid():
    cv = Canvas(wrap=True)
    rng = np.random.default_rng(7303)
    cv.rect(0, 246, W, H, "#0b1d35")
    cv.rect(0, 244, W, 246, "#1f4266")
    cv.rect(0, 246, W, 248, "#122a48")
    CB, CL, CD, CH, CC = "#21466f", "#3f719f", "#152e50", "#c8e2f8", "#e8f4ff"
    # dim central shards + snow drift (kept low and calm)
    for (x, by, h, lean, w) in ((238, 256, 28, 2, 14), (322, 256, 36, -2, 16), (404, 256, 24, 2, 12), (452, 256, 18, -1, 10)):
        draw_crystal(cv, x, by, w, h, lean, "#1b3c60", "#2f5a86", "#122a48", "#7fb2d8", "#bcdcf6", 0.95, True)
    for (cx, cy, rx, ry) in ((196, 252, 30, 9), (286, 254, 34, 8), (366, 252, 30, 9), (430, 253, 26, 8), (250, 256, 26, 7), (480, 254, 22, 8)):
        cv.disc(cx, cy, rx, ry, "#142f52", 0.97, True)
        cv.line([(cx - rx + 4, cy - ry + 1), (cx + rx - 5, cy - ry + 1)], "#5f93c0", 1, 0.5, True)
    # small frozen shrubs in the centre
    for x in (214, 356, 414):
        draw_pine(cv, x, 252, 24, "#102844", "#3a6690", "#cfe4f6", 0.95, True, seed=x, trunk_w=2)
    # --- left cluster: big ice spires + dead pine
    draw_crystal(cv, 14, 254, 26, 64, 3, CB, CL, CD, CH, CC, 1.0, True, snow="#16345a")
    draw_crystal(cv, 36, 254, 46, 124, 7, CB, CL, CD, CH, CC, 1.0, True, snow="#18385e")
    draw_crystal(cv, 70, 254, 30, 86, -5, CB, CL, CD, CH, CC, 1.0, True, snow="#16345a")
    draw_crystal(cv, 98, 254, 22, 52, 5, CB, CL, CD, CH, CC, 1.0, True, snow="#16345a")
    draw_crystal(cv, 116, 254, 15, 30, 3, CB, CL, CD, CH, CC, 0.95, True)
    draw_pine(cv, 152, 254, 96, "#10263f", "#3f6f9c", "#d7e9fa", 1.0, True, seed=5, trunk_w=5, lean=0.02)
    # --- right cluster
    draw_crystal(cv, 548, 254, 18, 40, -3, CB, CL, CD, CH, CC, 1.0, True)
    draw_crystal(cv, 582, 254, 26, 68, -4, CB, CL, CD, CH, CC, 1.0, True, snow="#16345a")
    draw_crystal(cv, 612, 254, 40, 110, -6, CB, CL, CD, CH, CC, 1.0, True, snow="#18385e")
    draw_crystal(cv, 633, 254, 24, 58, 4, CB, CL, CD, CH, CC, 1.0, True, snow="#16345a")
    draw_pine(cv, 506, 254, 84, "#10263f", "#3f6f9c", "#d7e9fa", 1.0, True, seed=9, trunk_w=4, lean=-0.03)
    draw_pine(cv, 590, 254, 118, "#0e2239", "#3f6f9c", "#dff0ff", 1.0, True, seed=12, trunk_w=6, lean=0.02)
    # snow banks at the feet of the clusters (wrap-safe)
    for (cx, cy, rx, ry) in ((34, 254, 46, 9), (100, 254, 30, 7), (610, 254, 44, 9), (560, 254, 24, 7)):
        cv.disc(cx, cy, rx, ry, "#17365c", 1.0, True)
        cv.line([(cx - rx + 6, cy - ry + 2), (cx + rx - 8, cy - ry + 2)], "#6fa3cf", 1, 0.55, True)
    for (x, y, L, t, a) in ((40, 236, 180, 5, 0.30), (350, 240, 190, 5, 0.24), (520, 234, 150, 5, 0.26)):
        draw_kasumi(cv, x, y, L, t, "#2a547e", hi="#6fa3cf", alpha=a, hi_alpha=0.45, wrap=True)
    return cv


def ice_near():
    cv = Canvas(wrap=True)
    rng = np.random.default_rng(7404)
    c = "#071322"
    c2 = "#152c48"
    # edge crystal clusters (tall, only at tile edges)
    for (x, by, w, h, lean) in ((30, 326, 32, 96, 7), (54, 322, 22, 62, -5), (10, 320, 18, 50, 4)):
        draw_crystal(cv, x, by, w, h, lean, "#081729", "#0e2238", "#040e1a", "#5a8cc0", "#a9d8ff", 0.95, True, snow="#0a1a2e")
    for (x, by, w, h, lean) in ((608, 326, 32, 98, -7), (584, 322, 22, 60, 5), (630, 320, 18, 48, -4)):
        draw_crystal(cv, x, by, w, h, lean, "#081729", "#0e2238", "#040e1a", "#5a8cc0", "#a9d8ff", 0.95, True, snow="#0a1a2e")
    # low snow mounds / dark drifts across the bottom (kept low)
    for (cx, cy, rx, ry) in ((130, 346, 46, 14), (240, 352, 40, 12), (350, 348, 56, 14), (470, 350, 46, 13), (556, 344, 30, 12)):
        cv.disc(cx, cy, rx, ry, "#081423", 0.92, True)
        cv.line([(cx - rx + 8, cy - ry + 3), (cx + rx - 10, cy - ry + 3)], c2, 1, 0.5, True)
    # small interior crystals (tips stay under ~y=292)
    for (x, by, w, h, lean) in ((226, 350, 14, 58, 3), (318, 352, 12, 50, -2), (428, 350, 14, 56, 2), (120, 346, 12, 40, -2)):
        draw_crystal(cv, x, by, w, h, lean, "#081729", "#0e2238", "#040e1a", "#4a7ab0", "#8fc0e8", 0.92, True)
    # dry twigs
    for x in (182, 282, 388, 512):
        cv.line([(x, 350), (x + 6, 322), (x + 12, 314)], c, 2, 0.9, True)
        cv.line([(x + 6, 324), (x - 2, 312)], c, 1, 0.9, True)
        cv.line([(x + 8, 320), (x + 16, 318)], c, 1, 0.9, True)
    return cv


# ---------------------------------------------------------------------------
# THEME: STORM (雷鳴の塔) — slate thunderstorm, lightning, five-storey pagoda & tall torii
# ---------------------------------------------------------------------------


def storm_sky():
    cv = Canvas(fill="#04050b")
    stops = [(0.0, "#03040a"), (0.22, "#090c18"), (0.45, "#111726"), (0.66, "#1b2234"), (0.85, "#262d45"),
             (1.0, "#353b55")]
    sky_ramp(cv, stops, 18, BAYER8)
    # lightning-lit patches in the cloud deck
    dither_glow(cv, 500, 68, 24, 188, "#ffe066", 0.27, 1.9, BAYER8)
    dither_glow(cv, 128, 72, 16, 118, "#ffe066", 0.14, 1.9, BAYER8)
    # heavy layered cloud banks (top-heavy), lit undersides near the bolts
    banks = [(-30, -6, 300, 34, 0.96, "#06080f", "#0a0d19"), (220, -10, 260, 30, 0.96, "#070911", "#0b0e1b"),
             (430, -8, 250, 32, 0.96, "#06080f", "#0d111e"),
             (62, -14, 170, 22, 0.95, "#080a13", "#0d1120"), (300, -16, 150, 20, 0.95, "#080a14", "#0c1020"),
             (548, -12, 140, 24, 0.95, "#080a13", "#0f1424"),
             (-20, 22, 220, 26, 0.95, "#0a0d19", "#1a2038"), (180, 18, 190, 24, 0.93, "#0b0e1c", "#1c233c"),
             (340, 24, 230, 26, 0.95, "#0a0d1a", "#232a46"), (540, 16, 150, 26, 0.93, "#0b0e1c", "#2a3050"),
             (152, 40, 130, 16, 0.92, "#0c1020", "#262e4e"), (330, 36, 150, 15, 0.92, "#0c1020", "#2a3252"),
             (486, 34, 150, 18, 0.93, "#0c1020", "#6e6238"),
             (40, 56, 200, 20, 0.92, "#0c1020", "#2c3454"), (250, 52, 170, 18, 0.9, "#0d1122", "#2f3758"),
             (408, 54, 190, 20, 0.93, "#0c1020", "#a8903a"), (560, 52, 150, 18, 0.9, "#0d1122", "#d8b84a"),
             (74, 72, 130, 12, 0.86, "#0e1326", "#39426a"), (196, 68, 120, 11, 0.84, "#0e1326", "#303a5c"),
             (470, 70, 130, 12, 0.88, "#0e1326", "#c8a642"),
             (96, 88, 170, 14, 0.88, "#0e1326", "#3a4368"), (286, 86, 150, 12, 0.85, "#0f1428", "#454f76"),
             (452, 88, 180, 14, 0.9, "#0e1326", "#c8a642"), (566, 86, 140, 12, 0.86, "#0f1428", "#e6c452"),
             (232, 100, 120, 9, 0.80, "#10152a", "#4a557e"), (360, 102, 90, 8, 0.76, "#10152a", "#505c86"),
             (546, 102, 96, 8, 0.80, "#10152a", "#d8b84a"),
             (20, 110, 120, 9, 0.72, "#111730", "#3a4368"), (376, 112, 110, 8, 0.7, "#111730", "#5a6690"),
             (536, 114, 120, 9, 0.75, "#111730", "#a8903a")]
    for (x, y, L, t, a, col, lo) in banks:
        draw_kasumi(cv, x, y, L, t, col, hi=None, lo=lo, alpha=a, lo_alpha=0.7)
    # rain curtains (subtle)
    rng = np.random.default_rng(8103)
    for _ in range(90):
        x = int(rng.integers(0, W + 20)); y = int(rng.integers(80, 232))
        a = rng.uniform(0.08, 0.17)
        cv.line([(x, y), (x - 2, y + 6)], "#a9bbd8", 1, a)
    # horizon mist
    ys = np.arange(H, dtype=np.float32) + 0.5
    cov = np.clip((ys - 196) / 56.0, 0, 1) ** 1.4
    dither_region(cv, 0, 0, np.repeat(cov[:, None], W, axis=1), "#6a7398", 0.26, BAYER8)
    cov2 = np.clip((ys - 230) / 24.0, 0, 1) ** 1.2
    dither_region(cv, 0, 0, np.repeat(cov2[:, None], W, axis=1), "#141a2c", 0.85, BAYER8)
    cv.rect(0, 252, W, H, "#101524")
    # bolts (main right, secondary left)
    rngb = np.random.default_rng(8110)
    draw_bolt(cv, rngb, 506, 8, 490, 160, color="#fffbe0", halo="#ffe066", width=3, branches=5, branch_len=36)
    rngb2 = np.random.default_rng(8111)
    draw_bolt(cv, rngb2, 134, 22, 120, 128, color="#f6ecb0", halo="#d8c05a", width=2, branches=3, branch_len=24)
    return cv


def storm_far():
    cv = Canvas(wrap=True)
    c1 = ridge_curve(216, 18, 71, harm=(1, 2, 3, 5, 7), peaks=((70, 28, 74, 1.3, 0), (392, 22, 122, 1.35, 0), (590, 26, 84, 1.25, 0)), floor_y=218)
    fill_ridge(cv, c1, "#181f35", rim="#4a5478", rim_px=2, rim_alpha=0.9)
    # lightning rim glow on the ridge top near the main bolt
    xs = np.arange(W, dtype=np.float32)
    wgt = np.clip(1.0 - np.abs(xs - 500) / 190.0, 0, 1) ** 1.3 * 0.95
    ys = np.arange(H)[:, None]
    yt = np.rint(c1).astype(np.int32)
    bb = BAYER4.sub(0, 0, W, H)
    gm = ((ys >= yt[None, :]) & (ys < (yt + 2)[None, :]) & (wgt[None, :] > bb)).astype(np.float32)
    cv.over_mask(0, 0, gm, "#ffe066", 0.85)
    bx = 206
    draw_pagoda(cv, bx, int(c1[bx]) + 5, tiers=4, wall_w=26, wall_h=8, roof_h=6, shrink=0.82, overhang=8,
                c_wall="#141b2f", c_wall_dark="#0d1222", c_roof="#0f1528", c_roof_dark="#090d1a", c_rim="#ffe066",
                rim_alpha=0.4, c_window="#ffe066", c_window_hi="#fff3b0", spire_h=14, c_spire="#1c233a",
                c_spire_rim="#ffe066", lift=2, lit_ratio=0.25, seed=21)
    c2 = ridge_curve(236, 10, 72, harm=(1, 2, 3, 4, 6), peaks=((250, 13, 100, 1.4, 0), (540, 11, 90, 1.3, 0)), floor_y=238)
    fill_ridge(cv, c2, "#10162a", rim="#39425f", rim_px=1, rim_alpha=0.9)
    for (x, y, L, t, a) in ((14, 230, 210, 6, 0.34), (320, 238, 190, 5, 0.30), (490, 228, 170, 5, 0.28)):
        draw_kasumi(cv, x, y, L, t, "#2e3654", hi="#7782a8", alpha=a, hi_alpha=0.45, wrap=True)
    cv.rect(0, 248, W, H, "#0c1120")
    return cv


def storm_mid():
    cv = Canvas(wrap=True)
    rng = np.random.default_rng(8303)
    cv.rect(0, 246, W, H, "#090c18")
    cv.rect(0, 244, W, 246, "#1a2036")
    cv.rect(0, 246, W, 248, "#0e1222")
    # low fence / rail across the centre
    for xx in range(152, 492, 42):
        cv.rect(xx, 236, xx + 3, 254, "#0e1326", 1.0, True)
        cv.rect(xx - 1, 233, xx + 5, 236, "#2c3554", 1.0, True)
        cv.rect(xx - 1, 233, xx + 5, 234, "#55618c", 0.6, True)
    cv.rect(150, 241, 494, 243, "#141a30", 0.95, True)
    cv.rect(150, 241, 494, 242, "#2c3658", 0.55, True)
    # dim small torii in the centre-left
    draw_torii(cv, 240, 254, 46, 58, "#151b30", c_dark="#0b0f1e", c_light="#2f3a5c", wrap=True, stone="#0e1326")
    # big five-storey pagoda (left)
    draw_pagoda(cv, 94, 253, tiers=5, wall_w=56, wall_h=16, roof_h=14, shrink=0.84, overhang=16,
                c_wall="#1c2238", c_wall_dark="#0e1224", c_roof="#0e1326", c_roof_dark="#070a14", c_rim="#ffe066",
                rim_alpha=0.62, c_window="#2a3352", c_window_hi="#ffd86a", spire_h=32, c_spire="#2a3050",
                c_spire_rim="#ffe066", wrap=True, tiles="#202844", seed=3, lit_ratio=0.4, base_plinth="#0d1122", lift=5)
    # tall torii (right)
    draw_torii(cv, 548, 254, 96, 122, "#2c1a2c", c_dark="#140b17", c_light="#b8984a", wrap=True,
               stone="#141a2e", tablet="#c8a84e", tablet_mark="#2a1a20", lean=3)
    # tiny vermilion accents: two paper lanterns hanging from the torii's nuki
    for lx in (520, 576):
        cv.rect(lx - 1, 208, lx + 1, 214, "#140b17", 1.0, True)
        dither_glow(cv, lx, 220, 2, 14, "#ffd86a", 0.22, 1.9, BAYER4, True)
        cv.rect(lx - 4, 214, lx + 4, 225, "#d8a84a", 1.0, True)
        cv.rect(lx - 4, 214, lx + 4, 216, "#8a6a34", 1.0, True)
        cv.rect(lx - 4, 223, lx + 4, 225, "#8a6a34", 1.0, True)
        cv.rect(lx - 1, 217, lx + 1, 222, "#fff0b8", 0.85, True)
        cv.rect(lx - 1, 225, lx + 1, 229, "#8a6a34", 0.9, True)
    # mist strips
    for (x, y, L, t, a) in ((20, 236, 190, 5, 0.30), (340, 240, 200, 5, 0.26), (520, 232, 150, 5, 0.26)):
        draw_kasumi(cv, x, y, L, t, "#262e48", hi="#6f7aa0", alpha=a, hi_alpha=0.45, wrap=True)
    return cv


def storm_near():
    cv = Canvas(wrap=True)
    rng = np.random.default_rng(8404)
    c = "#05070f"
    c2 = "#18203a"
    # wind-bent grass, tall only at the edges (leaning right)
    draw_grass(cv, 12, 326, 100, c, 0.94, True, rng, blades=18, spread=28, lean=0.22, thick=2)
    draw_grass(cv, 58, 330, 56, c, 0.9, True, rng, blades=9, spread=16, lean=0.26, thick=2)
    draw_grass(cv, 622, 328, 102, c, 0.94, True, rng, blades=18, spread=28, lean=0.2, thick=2)
    draw_grass(cv, 580, 332, 52, c, 0.9, True, rng, blades=8, spread=14, lean=0.28, thick=2)
    # wooden posts + rope + paper shide (left & right edges)
    for px, dirn in ((46, 1), (626, -1)):
        cv.poly([(px - 4, 342), (px + 4, 342), (px + 3, 240), (px - 3, 240)], c, 0.95, True)
        cv.rect(px - 5, 237, px + 5, 241, c, 0.95, True)
        cv.line([(px + 3, 242), (px + 3, 340)], c2, 1, 0.5, True)
        # sagging rope with shide
        rp = [(px + dirn * 4, 262), (px + dirn * 26, 272), (px + dirn * 48, 276), (px + dirn * 66, 270)]
        cv.line(rp, c, 2, 0.9, True)
        sx = px + dirn * 40
        cv.poly([(sx, 276), (sx + 3, 278), (sx + 1, 283), (sx + 4, 286), (sx + 1, 291), (sx + 3, 296), (sx - 2, 296), (sx - 1, 284), (sx - 3, 279)],
                "#7580a0", 1.0, True)
    # interior tufts (tips under ~y=292)
    for x in (122, 194, 268, 340, 412, 486, 550):
        bx = x + int(rng.integers(-10, 11))
        draw_grass(cv, bx, int(rng.integers(334, 350)), int(rng.integers(28, 40)), c if rng.random() < 0.6 else c2, 0.86, True, rng,
                   blades=6, spread=14, lean=0.3, thick=1)
    # small debris: broken planks
    cv.line([(206, 346), (240, 338)], c, 3, 0.9, True)
    cv.line([(430, 348), (458, 344)], c, 3, 0.9, True)
    return cv


SKULL7 = [".ooooo.", "ooooooo", "oxooxoo", "ooxxxoo", ".ooooo.", "..o.o.."]
SKULL10 = ["..oooooo..", ".oooooooo.", "oooooooooo", "oooooooooo", "oxxooooxxo", "oxxxoooxxx",
           ".ooxxxxoo.", "..oooooo..", "...o..o..."]


# ---------------------------------------------------------------------------
# THEME: CITADEL (鬼の城) — crimson blood moon, demon gate & horned fortress
# ---------------------------------------------------------------------------


def citadel_sky():
    cv = Canvas(fill="#05040a")
    stops = [(0.0, "#040309"), (0.2, "#0c0610"), (0.42, "#190a13"), (0.62, "#2b0e1a"), (0.8, "#461522"),
             (0.92, "#6a1c29"), (1.0, "#32101c")]
    sky_ramp(cv, stops, 20, BAYER8)
    ys = np.arange(H, dtype=np.float32) + 0.5
    cov = np.clip((ys - 150) / 96.0, 0, 1) ** 1.5
    dither_region(cv, 0, 0, np.repeat(cov[:, None], W, axis=1), "#c23048", 0.24, BAYER8)
    dither_glow(cv, 486, 96, 40, 190, "#ff4d6d", 0.26, 1.7, BAYER8)
    add_stars(cv, 9101, 100, y_max=190, excl=((486, 96, 104),), twinkles=5,
              colors=("#ffd9de", "#f2d28a", "#e8b0b8", "#ff9aac"), amin=0.2, amax=0.7)
    draw_moon(cv, 486, 96, 46, "#e23b4e", "#ff6b7d", "#a8263c", "#ff4d6d", 0.40, seed=51, mare="#b52a41",
              halo_outer=2.3, halo_inner=1.5, sh=0.22)
    # dark smoke bands (some crossing the moon)
    cl = [(386, 120, 210, 8, 0.9, "#1c0a14", "#6e1e2c"), (544, 142, 140, 7, 0.86, "#1e0a15", "#7a2230"),
          (40, 148, 190, 7, 0.85, "#1a0a14", "#4e1622"), (280, 184, 200, 6, 0.82, "#200b16", "#6a1e2a"),
          (470, 204, 180, 6, 0.78, "#220c16", "#7a2030"), (132, 74, 150, 5, 0.8, "#160912", "#451420"),
          (12, 34, 150, 5, 0.8, "#140812", "#3a101c"), (560, 54, 130, 5, 0.8, "#160912", "#481622"),
          (330, 140, 110, 4, 0.6, "#1d0a14", "#5a1824")]
    for (x, y, L, t, a, col, lo) in cl:
        draw_kasumi(cv, x, y, L, t, col, hi=None, lo=lo, alpha=a, lo_alpha=0.72)
    # rising crimson motes and ash
    rng = np.random.default_rng(9102)
    for _ in range(60):
        x = int(rng.integers(0, W)); y = int(rng.integers(30, 246))
        col = ("#ffd9de", "#ff4d6d", "#f2d28a", "#ff8a9c")[int(rng.integers(0, 4))]
        cv.rect(x, y, x + (2 if rng.random() < 0.18 else 1), y + 1, col, rng.uniform(0.25, 0.8))
    cov2 = np.clip((ys - 226) / 28.0, 0, 1) ** 1.2
    dither_region(cv, 0, 0, np.repeat(cov2[:, None], W, axis=1), "#2a0c18", 0.85, BAYER8)
    cv.rect(0, 252, W, H, "#1e0a14")
    return cv


def citadel_far():
    cv = Canvas(wrap=True)
    peaks = ((52, 72, 50, 1.03, 0), (122, 44, 62, 1.2, 0), (212, 58, 72, 1.1, 0), (332, 48, 92, 1.25, 0),
             (430, 80, 56, 1.0, 0), (522, 44, 68, 1.2, 0), (604, 66, 54, 1.05, 0))
    c1 = ridge_curve(222, 8, 81, harm=(1, 3, 5, 7), peaks=peaks, floor_y=224)
    fill_ridge(cv, c1, "#240e1b", rim="#ff4d6d", rim_px=2, rim_alpha=0.30, rim2="#4a182c")
    # distant horned keep
    bx = 310
    draw_pagoda(cv, bx, int(c1[bx]) + 5, tiers=4, wall_w=36, wall_h=9, roof_h=8, shrink=0.78, overhang=10,
                c_wall="#1e0c18", c_wall_dark="#150812", c_roof="#170914", c_roof_dark="#0f060e", c_rim="#ff4d6d",
                rim_alpha=0.38, c_window="#ff4d6d", c_window_hi="#ff9aac", spire_h=18, c_spire="#1c0b17",
                c_spire_rim="#ff4d6d", lift=3, lit_ratio=0.3, seed=31)
    for sgn in (-1, 1):
        hx = bx + sgn * 10
        topy = int(c1[bx]) + 5 - 6 - 4 * (9 + 8 - 3) - 18
        cv.poly([(hx - sgn * 1, topy + 2), (hx + sgn * 5, topy - 12), (hx + sgn * 2, topy + 3)], "#1e0c18", 0.95, True)
    c2 = ridge_curve(238, 9, 82, harm=(1, 2, 3, 5), peaks=((90, 14, 82, 1.15, 0), (470, 13, 100, 1.2, 0)), floor_y=240)
    fill_ridge(cv, c2, "#1a0a15", rim="#5a1c2e", rim_px=1, rim_alpha=0.85)
    for (x, y, L, t, a) in ((12, 230, 210, 6, 0.40), (310, 238, 200, 5, 0.34), (490, 226, 170, 5, 0.34)):
        draw_kasumi(cv, x, y, L, t, "#5a1828", hi="#c2405a", lo="#3a0f1c", alpha=a, hi_alpha=0.5, wrap=True)
    cv.rect(0, 248, W, H, "#130812")
    return cv


def citadel_mid():
    cv = Canvas(wrap=True)
    rng = np.random.default_rng(9303)
    cv.rect(0, 246, W, H, "#0d050c")
    cv.rect(0, 244, W, 246, "#3a1222")
    cv.rect(0, 246, W, 248, "#1e0a14")

    # --- right demon fortress wall (wraps across the tile seam x=640 -> 0..64)
    cv.poly([(476, 256), (706, 256), (694, 216), (490, 216)], "#1c0c16", 1.0, True)
    for yy in range(222, 256, 5):
        inset = int((256 - yy) * 0.13)
        cv.rect(480 + inset, yy, 702 - inset, yy + 1, "#120710", 0.65, True)
        for xx in range(492 + inset + ((yy // 5) % 2) * 10, 694 - inset, 20):
            if rng.random() < 0.8:
                cv.rect(xx, yy - 5, xx + 1, yy, "#120710", 0.55, True)
    cv.rect(490, 216, 694, 218, "#7a2238", 0.65, True)
    # jagged crenellations / iron spikes
    for xx in range(482, 704, 18):
        cv.poly([(xx, 218), (xx + 5, 202), (xx + 10, 218)], "#170a13", 1.0, True)
        cv.line([(xx + 5, 202), (xx + 10, 218)], "#5a1e30", 1, 0.55, True)
        cv.rect(xx + 10, 212, xx + 14, 218, "#170a13", 1.0, True)
    # horned pillars
    for (px, top_y) in ((508, 154), (562, 140), (618, 154), (672, 144)):
        cv.rect(px - 8, top_y + 5, px + 8, 256, "#1b0b15", 1.0, True)
        cv.rect(px - 8, top_y + 5, px - 5, 256, "#0f060d", 1.0, True)
        cv.rect(px + 5, top_y + 5, px + 8, 256, "#3a1626", 0.95, True)
        for yy in range(top_y + 16, 250, 22):
            cv.rect(px - 8, yy, px + 8, yy + 1, "#0f060d", 0.7, True)
        # capital with horns
        cv.rect(px - 11, top_y, px + 11, top_y + 6, "#23101c", 1.0, True)
        cv.rect(px - 11, top_y, px + 10, top_y + 1, "#6a2236", 0.8, True)
        cv.poly([(px - 11, top_y + 2), (px - 17, top_y - 10), (px - 12, top_y - 22), (px - 5, top_y)], "#2a0f1d", 1.0, True)
        cv.poly([(px + 11, top_y + 2), (px + 17, top_y - 10), (px + 12, top_y - 22), (px + 5, top_y)], "#2a0f1d", 1.0, True)
        cv.line([(px - 12, top_y - 22), (px - 17, top_y - 10), (px - 11, top_y + 2)], "#ff4d6d", 1, 0.55, True)
        cv.line([(px + 12, top_y - 22), (px + 17, top_y - 10), (px + 11, top_y + 2)], "#ff4d6d", 1, 0.55, True)
        # glowing arrow slit
        cv.rect(px - 2, top_y + 34, px + 2, top_y + 54, "#ff4d6d", 0.60, True)
        cv.rect(px - 1, top_y + 38, px + 1, top_y + 50, "#ffb0bc", 0.7, True)
    # skull banners hanging between the pillars (one wraps the seam)
    for (bx, by, sd) in ((535, 172, 1), (590, 168, 2), (645, 172, 3)):
        cv.rect(bx - 9, by, bx + 9, by + 2, "#140810", 1.0, True)
        cv.rect(bx - 8, by + 2, bx + 8, by + 32, "#8a1f34", 1.0, True)
        cv.rect(bx - 8, by + 2, bx - 6, by + 32, "#5a1324", 1.0, True)
        cv.rect(bx + 6, by + 2, bx + 8, by + 32, "#5a1324", 1.0, True)
        cv.poly([(bx - 8, by + 32), (bx - 4, by + 38), (bx, by + 32), (bx + 4, by + 38), (bx + 8, by + 32)], "#8a1f34", 1.0, True)
        cv.stamp(bx - 3, by + 6, SKULL7, {"o": "#e8dcc8", "x": "#2a0c18"}, 1.0, True)
        cv.rect(bx - 8, by + 16, bx + 8, by + 18, "#c2405a", 0.75, True)

    # --- centre wall with jagged merlons
    cv.rect(142, 236, 488, 256, "#170a14", 1.0, True)
    cv.rect(142, 236, 488, 238, "#3e1526", 0.85, True)
    for yy in range(243, 254, 5):
        cv.rect(144, yy, 486, yy + 1, "#0f060d", 0.6, True)
    for xx in range(148, 482, 22):
        cv.poly([(xx, 236), (xx, 229), (xx + 8, 226), (xx + 12, 232), (xx + 12, 236)], "#1b0b16", 1.0, True)
        cv.line([(xx + 8, 226), (xx + 12, 232), (xx + 12, 236)], "#6a2236", 1, 0.6, True)
    for xx in (186, 310, 372, 452):
        cv.rect(xx, 241, xx + 3, 250, "#ff4d6d", 0.5, True)
        cv.rect(xx + 1, 243, xx + 2, 248, "#ffb0bc", 0.6, True)
    # small skull banner poles on the centre wall
    for (px, by) in ((250, 197), (408, 199)):
        cv.rect(px, by - 2, px + 2, 238, "#1a0c16", 1.0, True)
        cv.rect(px, by - 2, px + 17, by + 1, "#1a0c16", 1.0, True)
        cv.rect(px + 2, by, px + 15, by + 22, "#7e1d30", 1.0, True)
        cv.rect(px + 2, by, px + 4, by + 22, "#50131f", 1.0, True)
        cv.rect(px + 13, by, px + 15, by + 22, "#50131f", 1.0, True)
        cv.poly([(px + 2, by + 22), (px + 1, by + 28), (px + 6, by + 22), (px + 11, by + 22), (px + 11, by + 28), (px + 15, by + 22)],
                "#7e1d30", 1.0, True)
        cv.stamp(px + 5, by + 6, SKULL7, {"o": "#e8dcc8", "x": "#2a0c18"}, 1.0, True)
        cv.rect(px + 2, by + 3, px + 15, by + 4, "#c2405a", 0.7, True)
        cv.px([(px, by - 4)], "#ff4d6d", 0.7, 2, True)

    # --- left demon gate (giant horned torii)
    gx, gw, gh = 102, 86, 106
    top = 254 - gh
    dither_glow(cv, gx, 230, 8, 58, "#ff4d6d", 0.12, 2.0, BAYER4, True)
    draw_torii(cv, gx, 254, gw, gh, "#1c0c16", c_dark="#0e060d", c_light="#6a2236", wrap=True,
               stone="#24101a", tablet="#2a101c", tablet_mark="#ff4d6d", end_lift=6)
    half = gw // 2
    x0 = gx - half - 3
    x1 = gx + half + 3
    # horns rising from the lintel ends
    cv.poly([(x0, top + 8), (x0 - 12, top - 16), (x0 - 4, top - 22), (x0 + 6, top + 4)], "#2a0f1d", 1.0, True)
    cv.poly([(x1, top + 8), (x1 + 12, top - 16), (x1 + 4, top - 22), (x1 - 6, top + 4)], "#2a0f1d", 1.0, True)
    cv.line([(x0 - 4, top - 22), (x0 - 12, top - 16), (x0, top + 8)], "#ff4d6d", 1, 0.55, True)
    cv.line([(x1 + 4, top - 22), (x1 + 12, top - 16), (x1, top + 8)], "#ff4d6d", 1, 0.55, True)
    # skull shrine emblem
    cv.stamp(gx - 5, top + 44, SKULL10, {"o": "#e8dcc8", "x": "#2a0c18"}, 1.0, True)
    # crimson spirit wisps in the gate opening
    for (wx, wy, wl) in ((gx - 20, 242, 5), (gx + 14, 236, 4), (gx + 2, 246, 6)):
        dither_glow(cv, wx, wy, 1, 12, "#ff4d6d", 0.22, 2.0, BAYER4, True)

    for (x, y, L, t, a) in ((18, 238, 170, 5, 0.30), (350, 240, 190, 5, 0.24), (520, 234, 150, 5, 0.26)):
        draw_kasumi(cv, x, y, L, t, "#3a1020", hi="#a83048", alpha=a, hi_alpha=0.45, wrap=True)
    return cv


def citadel_near():
    cv = Canvas(wrap=True)
    rng = np.random.default_rng(9404)
    c = "#07030a"
    c2 = "#3a1424"
    # left edge: skull pike + grass
    cv.rect(25, 222, 29, 342, c, 0.96, True)
    cv.poly([(23, 222), (27, 200), (31, 222)], "#120812", 0.95, True)
    cv.line([(27, 204), (30, 220)], "#5a1e30", 1, 0.55, True)
    cv.stamp(22, 224, SKULL10, {"o": "#3a1e2c", "x": "#07030a"}, 0.95, True)
    draw_grass(cv, 14, 338, 60, c, 0.93, True, rng, blades=11, spread=22, thick=2)
    # right edge: obsidian spikes + grass
    for (sx, by, w, h, lean) in ((618, 338, 26, 104, 4), (600, 334, 16, 62, -3), (634, 336, 20, 82, 5), (586, 336, 12, 40, -2)):
        cv.poly([(sx - w / 2, by), (sx - w * 0.18, by - h * 0.5), (sx + lean, by - h), (sx + w * 0.24, by - h * 0.42), (sx + w / 2, by)],
                c, 0.95, True)
        cv.line([(sx - w * 0.18, by - h * 0.5), (sx + lean, by - h)], c2, 1, 0.6, True)
    draw_grass(cv, 628, 342, 50, c, 0.93, True, rng, blades=9, spread=18, thick=2)
    # interior: ash grass, small spikes, half-buried skulls (tips under ~y=292)
    for x in (114, 190, 262, 340, 414, 486, 548):
        bx = x + int(rng.integers(-10, 11))
        draw_grass(cv, bx, int(rng.integers(336, 352)), int(rng.integers(26, 38)), c if rng.random() < 0.65 else c2, 0.85, True, rng,
                   blades=6, spread=14, thick=1)
    for (sx, by, w, h) in ((160, 352, 16, 54), (466, 350, 14, 46), (300, 356, 12, 40)):
        cv.poly([(sx - w / 2, by), (sx + 1, by - h), (sx + w / 2, by)], c, 0.9, True)
    cv.stamp(214, 340, SKULL7, {"o": "#341a28", "x": "#07030a"}, 0.9, True)
    cv.stamp(392, 344, SKULL7, {"o": "#341a28", "x": "#07030a"}, 0.9, True)
    return cv


# ---------------------------------------------------------------------------
# SPECIAL: title_bg.png — key art (crimson moon, torii, lone swordsman)
# ---------------------------------------------------------------------------


def draw_swordsman(cv, cx=330, base_y=318):
    ink = "#070b16"
    inner = "#0d1730"
    rim = "#8b9cc8"
    rim_d = "#5a6c98"
    scarf = "#a3273d"
    scarf_hi = "#e25162"
    scarf_dk = "#6e1a2c"
    gold = "#e8c47a"
    steel = "#e6eef6"
    steel_dk = "#8fa0bc"

    # ground shadow
    cv.disc(cx, base_y + 2, 50, 7, "#03060d", 0.55)

    def P(dx, dy):
        return (cx + dx, base_y - 58 + dy)

    oy = base_y - 58  # all the coordinates below assume feet bottom at y = 318 when cx=330, oy=260

    def T(pts):
        return [(cx + (x - 330), oy + (y - 260)) for x, y in pts]

    # --- topknot, short ponytail trailing down the back, head
    cv.line([(cx - 8, 207), (cx - 13, 213), (cx - 16, 222), (cx - 15, 230)], ink, 4)
    cv.disc(cx - 5, 204, 5.5, 5, ink)
    cv.px([(cx - 8, 203), (cx - 6, 202)], inner, 0.75, 2)
    cv.px([(cx - 14, 224), (cx - 14, 228)], rim_d, 0.6, 1)
    cv.disc(cx + 1, 218, 10, 12, ink)
    cv.poly(T([(340, 214), (344, 220), (340, 224), (336, 228), (331, 231), (326, 230), (326, 224)]), ink)  # nose + jaw
    # --- neck
    cv.rect(cx - 3, 228, cx + 5, 238, ink)
    # --- scarf tail flowing behind (left)
    tail = T([(322, 235), (304, 230), (292, 241), (280, 236), (274, 247), (288, 251), (298, 245), (310, 250), (323, 245)])
    cv.poly(tail, scarf_dk)
    cv.line([(cx - 10, 233), (cx - 26, 230), (cx - 38, 241), (cx - 49, 237)], scarf, 4)
    cv.line([(cx - 10, 232), (cx - 26, 229), (cx - 38, 240), (cx - 50, 236)], scarf_hi, 1, 0.85)
    cv.line([(cx - 52, 246), (cx - 44, 248), (cx - 38, 251)], scarf_hi, 1, 0.55)
    # scarf wrap around the neck
    cv.poly(T([(320, 230), (341, 228), (344, 236), (337, 243), (321, 242)]), scarf)
    cv.line([(cx - 9, 230), (cx + 10, 229)], scarf_hi, 1, 0.8)
    # --- torso / haori
    cv.poly(T([(320, 236), (346, 236), (353, 246), (356, 276), (350, 284), (316, 284), (309, 272), (312, 246)]), ink)
    cv.poly(T([(323, 242), (337, 242), (339, 276), (318, 279)]), inner, 0.85)
    # haori hem flare
    cv.poly(T([(311, 270), (355, 268), (361, 285), (304, 288)]), ink)
    # --- back (left) arm + sleeve, hanging clear of the torso
    cv.poly(T([(314, 245), (305, 251), (297, 268), (298, 279), (306, 283), (313, 273), (319, 252)]), ink)
    cv.disc(cx - 26, base_y - 58 + 285 - 260, 4.0, 4.4, ink)
    # --- hakama legs (two separate legs with a gap)
    cv.poly(T([(312, 263), (333, 263), (331, 292), (325, 303), (297, 301), (302, 282)]), ink)
    cv.poly(T([(333, 263), (350, 262), (361, 292), (362, 302), (340, 304), (332, 292)]), ink)
    cv.poly(T([(311, 269), (320, 268), (315, 289), (308, 299), (303, 286)]), "#16233f", 0.9)
    cv.poly(T([(338, 268), (347, 267), (357, 292), (350, 299), (341, 288)]), "#16233f", 0.9)
    cv.line([(cx + 3, 266), (cx + 3, 289), (cx + 4, 297)], "#2a3a5e", 1, 0.8)
    # shins + feet (sandals)
    cv.rect(cx - 26, 300, cx - 14, 312, ink)
    cv.rect(cx + 13, 302, cx + 25, 311, ink)
    cv.poly(T([(298, 311), (320, 311), (321, 317), (296, 317)]), ink)
    cv.poly(T([(340, 311), (356, 311), (365, 316), (365, 318), (340, 318)]), ink)
    # --- front (right) arm holding the katana
    cv.poly(T([(348, 245), (357, 249), (361, 271), (355, 280), (347, 270), (345, 255)]), ink)
    # --- katana (grip in right hand, blade pointing down-right)
    # tsuka (grip) up-left from the hand
    cv.line([(cx + 22, 262), (cx + 29, 277)], "#121b30", 5)
    for k in range(3):
        t = 0.15 + k * 0.3
        gx = cx + 22 + (29 - 22) * t
        gy = 262 + (277 - 262) * t
        cv.line([(gx - 2, gy + 1), (gx + 2, gy - 1)], gold, 1, 0.9)
    cv.px([(cx + 20, 259)], gold, 0.95, 2)
    # hand
    cv.disc(cx + 27, base_y - 58 + 276 - 260 + 0.5, 4.6, 4.2, ink)
    # tsuba (guard)
    cv.line([(cx + 24, 278), (cx + 33, 284)], gold, 3)
    cv.line([(cx + 24, 278), (cx + 33, 284)], "#8a6a3a", 1, 0.6)
    # blade
    b0 = (cx + 31, 281)
    tip = (cx + 51, 313)
    d = (tip[0] - b0[0], tip[1] - b0[1])
    L = math.hypot(*d)
    ux, uy = d[0] / L, d[1] / L
    px_, py_ = -uy, ux
    w0 = 2.6
    blade_pts = [(b0[0] + px_ * w0, b0[1] + py_ * w0), (b0[0] + ux * L * 0.86 + px_ * w0 * 0.82, b0[1] + uy * L * 0.86 + py_ * w0 * 0.82),
                 (tip[0], tip[1]), (b0[0] - px_ * w0, b0[1] - py_ * w0)]
    cv.poly(blade_pts, steel)
    cv.line([(b0[0] + px_ * w0 * 0.85, b0[1] + py_ * w0 * 0.85), (tip[0] - ux * 2, tip[1] - uy * 2)], steel_dk, 2, 0.85)
    cv.line([(b0[0] - px_ * w0 + 1, b0[1] - py_ * w0 + 0.5), (tip[0], tip[1])], "#ffffff", 1, 0.9)
    # glint near the tip
    cv.px([(tip[0] - 6, tip[1] - 9)], "#ffffff", 0.95, 1)
    # --- moonlit rim lights on right-facing edges
    for ang in range(-72, 36, 11):
        a = math.radians(ang)
        rx = cx + 1 + math.cos(a) * 9.4
        ry = 218 + math.sin(a) * 11.3
        cv.px([(rx, ry)], rim, 0.85, 2)
    cv.line([(cx + 22, 250), (cx + 27, 258), (cx + 30, 272)], rim_d, 2, 0.75)
    cv.line([(cx + 27, 270), (cx + 30, 282)], rim, 2, 0.7)
    cv.line([(cx + 21, 264), (cx + 31, 290), (cx + 32, 300)], rim_d, 2, 0.65)
    cv.line([(cx + 33, 304), (cx + 34, 314), (cx + 35, 316)], rim_d, 2, 0.55)
    cv.line([(cx + 17, 240), (cx + 24, 250), (cx + 26, 268)], rim_d, 2, 0.6)
    cv.px([(cx + 6, 208), (cx - 2, 207)], rim_d, 0.6, 2)
    cv.px([(cx - 4, 231), (cx + 3, 229)], rim, 0.6, 1)
    # cool sky rim on the back (left) contour so the figure separates from the dark field
    cv.line([(cx - 17, 246), (cx - 26, 252), (cx - 33, 268), (cx - 32, 276)], "#3e5280", 2, 0.7)
    cv.line([(cx - 19, 272), (cx - 20, 282)], "#2e4068", 1, 0.7)
    cv.line([(cx - 27, 284), (cx - 33, 299)], "#3e5280", 2, 0.75)
    cv.line([(cx - 15, 270), (cx - 17, 292), (cx - 20, 301)], "#1e2e50", 1, 0.7)
    cv.line([(cx + 12, 266), (cx + 20, 288), (cx + 22, 299)], "#1e2e50", 1, 0.7)
    cv.px([(cx - 30, 316), (cx - 22, 317), (cx - 14, 317)], rim_d, 0.55, 1)


def title_bg():
    cv = Canvas(fill="#04060e")
    stops = [(0.0, "#03050c"), (0.22, "#060b18"), (0.46, "#0c152b"), (0.68, "#15213d"), (0.86, "#223258"),
             (0.95, "#31436e"), (1.0, "#1a2844")]
    sky_ramp(cv, stops, 20, BAYER8)
    ys = np.arange(H, dtype=np.float32) + 0.5
    cov = np.clip((ys - 170) / 82.0, 0, 1) ** 1.5
    dither_region(cv, 0, 0, np.repeat(cov[:, None], W, axis=1), "#3a5290", 0.26, BAYER8)
    dither_glow(cv, 452, 96, 50, 230, "#e23b4e", 0.26, 1.6, BAYER8)
    # stars (thinner inside the menu column)
    add_stars(cv, 11101, 120, y_max=205, excl=((452, 96, 96),), twinkles=7, x_max=392,
              colors=("#eef3f8", "#a9c8e8", "#f2d28a"), amin=0.3, amax=0.9)
    add_stars(cv, 11102, 26, y_max=150, y_min=6, excl=((452, 96, 96),), twinkles=2, x_max=640,
              colors=("#dfe8f4", "#f2d28a"), amin=0.25, amax=0.7)
    # big crimson moon
    draw_moon(cv, 452, 96, 56, "#d9354a", "#f2586a", "#a8283c", "#e23b4e", 0.36, seed=61, mare="#bd2c40",
              halo_outer=2.3, halo_inner=1.42, sh=0.18)
    # thin cloud bars
    for (x, y, L, t, a, col, hi) in ((300, 148, 250, 7, 0.78, "#141a32", "#3a4a7a"), (392, 124, 118, 5, 0.82, "#2a1a2e", "#e2586a"),
                                    (486, 131, 108, 4, 0.85, "#22152a", "#c84a60"),
                                    (30, 98, 170, 5, 0.45, "#121a30", "#2c3c66"), (528, 52, 120, 4, 0.5, "#141c34", "#34446e"),
                                    (60, 190, 200, 6, 0.55, "#18233e", "#3c5080")):
        draw_kasumi(cv, x, y, L, t, col, hi=hi, alpha=a, hi_alpha=0.55)
    # far mountains
    cA = ridge_curve(226, 24, 101, harm=(1, 2, 3, 5, 8), peaks=((104, 42, 124, 1.15, 0), (328, 28, 140, 1.2, 0), (566, 54, 116, 1.1, 0)),
                     floor_y=236)
    fill_ridge(cv, cA, "#151f3c", rim="#34477a", rim_px=2, rim_alpha=0.85, rim2="#22315a")
    # small far torii on the right ridge
    bxr = 566
    draw_torii(cv, bxr, int(cA[bxr]) + 6, 34, 42, "#0f1830", c_dark="#0a1124", c_light="#3e5488", alpha=0.95)
    cB = ridge_curve(241, 12, 102, harm=(1, 2, 3, 4, 6), peaks=((60, 18, 96, 1.2, 0), (430, 20, 122, 1.2, 0), (616, 16, 84, 1.2, 0)),
                     floor_y=246)
    fill_ridge(cv, cB, "#0e162c", rim="#283a62", rim_px=1, rim_alpha=0.8)
    # valley mist
    for (x, y, L, t, a) in ((20, 240, 230, 6, 0.36), (300, 246, 200, 5, 0.32), (470, 236, 170, 5, 0.3)):
        draw_kasumi(cv, x, y, L, t, "#2a3c6a", hi="#5a74a8", alpha=a, hi_alpha=0.45)
    # mid: bamboo grove (left edge; a few stalks at the right edge)
    rng = np.random.default_rng(11202)
    for (x, w, top) in ((-3, 4, 22), (8, 5, 58), (20, 4, 96), (31, 5, 14), (43, 4, 118), (54, 3, 40), (63, 4, 104),
                        (74, 3, 132), (86, 4, 68), (96, 3, 146)):
        draw_bamboo(cv, x, 256, top, w, "#0a1226", "#1c2c50", "#2a3f6c", ("#0e1a36", "#15264a", "#0b142a"),
                    rng=rng, dark="#060b18", leaf_amount=0.7, alpha=0.98)
    for (x, w, top) in ((606, 4, 70), (618, 5, 30), (630, 4, 92), (638, 4, 54)):
        draw_bamboo(cv, x, 256, top, w, "#080f22", "#18284a", "#243a66", ("#0c1832", "#12224a"), rng=rng, dark="#050912",
                    leaf_amount=0.7)
    # big torii (dark silhouette, crimson moon rim)
    draw_torii(cv, 206, 257, 74, 86, "#0c1428", c_dark="#070c1a", c_light="#a8354a", stone="#080e1e",
               tablet="#0e1730", tablet_mark="#e25162")
    # horizon bushes
    for x in range(0, 640, 26):
        draw_grass(cv, x + int(rng.integers(-6, 7)), 256, int(rng.integers(12, 22)), "#080e1e", 0.95, False, rng, blades=4, spread=9)
    # ground
    ys2 = np.arange(H, dtype=np.float32) + 0.5
    ramp_g = sample_ramp([(0.0, "#0a1122"), (0.35, "#070c18"), (1.0, "#04060e")], 8)
    tt = np.clip((ys2 - 250.0) / 110.0, 0, 1)
    bb = BAYER4.sub(0, 0, W, H)
    idx = np.clip(np.floor((tt * 7)[:, None] + bb), 0, 7).astype(np.int32)
    ground = ramp_g[idx]
    gmask = np.repeat((ys2 >= 250)[:, None], W, axis=1).astype(np.float32)
    cv.over_mask(0, 0, gmask, "#ffffff", 1.0)
    cv.a[..., :3] = np.where((ys2 >= 250)[:, None, None], ground, cv.a[..., :3])
    # moonlit sheen path on the ground beneath the moon
    covx = np.clip(1.0 - np.abs(np.arange(W, dtype=np.float32) - 452.0) / 170.0, 0, 1)
    covy = np.clip((ys2 - 250) / 26.0, 0, 1) * np.clip((360 - ys2) / 80.0, 0, 1)
    covp = covy[:, None] * covx[None, :] * 0.85
    dither_region(cv, 0, 0, covp, "#3a2a48", 0.5, BAYER8)
    # ground tufts
    for x in range(8, 640, 34):
        draw_grass(cv, x + int(rng.integers(-8, 9)), int(rng.integers(262, 272)), int(rng.integers(7, 14)), "#04070f", 0.85, False, rng, blades=3, spread=6)
    # lone swordsman
    draw_swordsman(cv, 330, 318)
    # foreground grass (corners)
    draw_grass(cv, 20, 356, 52, "#03050b", 0.95, False, rng, blades=12, spread=34, lean=0.08, thick=2)
    draw_grass(cv, 618, 356, 46, "#03050b", 0.95, False, rng, blades=10, spread=28, lean=-0.08, thick=2)
    # drifting petals and embers
    rp = np.random.default_rng(11303)
    petal_cols = ("#f4b8c6", "#ffd7de", "#e88a9c", "#f7c9d2")
    for _ in range(64):
        x = rp.uniform(60, 636); y = rp.uniform(40, 350)
        if x < 335 and y < 222 and rp.random() < 0.55:
            continue  # keep the logo zone calmer
        col = petal_cols[int(rp.integers(0, 4))]
        a = rp.uniform(0.35, 0.8)
        w_ = int(rp.integers(2, 4))
        cv.rect(x, y, x + w_, y + (2 if rp.random() < 0.5 else 1), col, a)
        if rp.random() < 0.5:
            cv.rect(x + w_ - 1, y + 2, x + w_ + 1, y + 3, col, a * 0.65)
    for _ in range(34):
        x = rp.uniform(230, 636); y = rp.uniform(60, 350)
        col = ("#f2d28a", "#ff8a5c", "#e23b4e")[int(rp.integers(0, 3))]
        cv.rect(x, y, x + 1, y + 1, col, rp.uniform(0.35, 0.85))
    # petals resting on the ground
    for _ in range(46):
        x = rp.uniform(6, 634); y = rp.uniform(264, 354)
        col = petal_cols[int(rp.integers(0, 4))]
        cv.rect(x, y, x + int(rp.integers(2, 5)), y + 1, col, rp.uniform(0.3, 0.6))
    return cv


def draw_shoji(cv, x0, y0, x1, y1, frame="#2a1c18", paper="#5c6c8e", paper_hi="#8294b6", grid="#1c1519", seed=1):
    rng = np.random.default_rng(seed)
    cv.rect(x0, y0, x1, y1, paper)
    # cool moonlit wash: lighter toward the top, dithered
    hh = (y1 - 34) - y0
    yy = np.arange(y0, y1 - 34, dtype=np.float32) + 0.5
    cov = np.clip((y1 - 34 - yy) / float(hh), 0, 1) ** 1.3
    dither_region(cv, x0, y0, np.repeat(cov[:, None], x1 - x0, axis=1) * 0.9, paper_hi, 0.55, BAYER4)
    # kumiko lattice
    ky = y1 - 32
    ncol = max(2, (x1 - x0) // 15)
    nrow = max(2, hh // 24)
    for i in range(1, ncol):
        vx = x0 + int(round(i * (x1 - x0) / ncol))
        cv.rect(vx - 1, y0, vx + 1, ky, grid, 0.92)
    for j in range(1, nrow):
        hy = y0 + int(round(j * hh / nrow))
        cv.rect(x0, hy - 1, x1, hy + 1, grid, 0.92)
    # frame
    cv.rect(x0, y0, x0 + 4, y1, frame)
    cv.rect(x1 - 4, y0, x1, y1, frame)
    cv.rect(x0, y0, x1, y0 + 4, frame)
    cv.rect(x0 + 4, y0 + 4, x0 + 5, ky, "#3e2c24", 0.6)
    cv.rect(x0, ky - 4, x1, ky, frame)
    # kick panel
    cv.rect(x0, ky, x1, y1, "#1e1512")
    cv.rect(x0, ky, x1, ky + 2, "#3a2a22", 0.9)
    cv.rect(x0 + 4, ky + 2, x0 + 5, y1, "#3a2a22", 0.4)
    for _ in range(5):
        gx = int(rng.integers(x0 + 8, x1 - 20)); gy = int(rng.integers(ky + 6, y1 - 4))
        cv.rect(gx, gy, gx + int(rng.integers(6, 14)), gy + 1, "#140e0e", 0.55)
    cv.rect(x0, y1 - 3, x1, y1, "#120c0e", 0.9)


def draw_kakejiku(cv, cx, top, w, h, seed=0):
    """Hanging scroll: brocade mount, ivory paper, ink enso, seal."""
    x0 = cx - w // 2
    x1 = x0 + w
    # hanging cord
    cv.line([(cx, top - 16), (x0 + 5, top)], "#6a5a48", 2, 0.9)
    cv.line([(cx, top - 16), (x1 - 5, top)], "#6a5a48", 2, 0.9)
    cv.px([(cx, top - 17)], "#c8a45a", 0.9, 2)
    # top rod
    cv.rect(x0 - 4, top, x1 + 4, top + 5, "#231915")
    cv.rect(x0 - 4, top, x1 + 4, top + 1, "#4a3628", 0.9)
    cv.rect(x0 - 6, top - 1, x0 - 3, top + 6, "#3a2a20"); cv.rect(x1 + 3, top - 1, x1 + 6, top + 6, "#3a2a20")
    # brocade mount
    my0 = top + 5
    my1 = my0 + h - 12
    cv.rect(x0, my0, x1, my1, "#222a3c")
    cv.rect(x0, my0, x1, my0 + 2, "#33405a", 0.7)
    for yy in range(my0 + 8, my1 - 4, 12):
        for xx in range(x0 + 6, x1 - 4, 12):
            cv.px([(xx + ((yy // 12) % 2) * 6, yy)], "#2e3950", 0.8, 1)
    cv.rect(x0 + 2, my0 + 2, x1 - 2, my1 - 2, "#1a2130", 0.9)
    # paper
    px0, py0, px1, py1 = x0 + 8, my0 + 16, x1 - 8, my1 - 12
    cv.rect(px0, py0, px1, py1, "#c9bfa2")
    # aged paper shading
    yy = np.arange(py0, py1, dtype=np.float32) + 0.5
    cov = np.clip((yy - (py0 + 20)) / float(max(1, py1 - py0 - 20)), 0, 1)
    dither_region(cv, px0, py0, np.repeat(cov[:, None], px1 - px0, axis=1) * 0.8, "#a89e84", 0.6, BAYER4)
    dither_region(cv, px0, py0, np.ones((py1 - py0, px1 - px0), dtype=np.float32) * 0.35, "#d8cfb4", 0.5, BAYER8)
    # enso (brush circle with a gap)
    ecx = (px0 + px1) // 2
    ecy = py0 + 40
    R = 16
    for deg in range(-50, 255, 6):
        a = math.radians(deg)
        t = (deg + 50) / 305.0
        rr = R * (0.94 + 0.06 * math.sin(t * 6.0))
        thick = 4.2 - 1.6 * t + 0.8 * math.sin(t * 9.0)
        cv.disc(ecx + math.cos(a) * rr, ecy + math.sin(a) * rr, thick * 0.5, thick * 0.5, "#1b1716", 0.9)
    for _ in range(14):
        a = math.radians(255 + 40 + (deg * 7 % 30)); rr = R * 1.02
        cv.px([(ecx + math.cos(a) * rr, ecy + math.sin(a) * rr)], "#1b1716", 0.45, 1)
    # small ink marks (signature) + red seal
    rng = np.random.default_rng(seed + 5)
    for k in range(3):
        gx = px0 + 10; gy = py0 + 66 + k * 8
        cv.rect(gx, gy, gx + 5, gy + 1, "#1b1716", 0.8)
        cv.rect(gx + 1, gy + 2, gx + 4, gy + 3, "#1b1716", 0.7)
        cv.rect(gx + 2, gy + 1, gx + 3, gy + 4, "#1b1716", 0.7)
    cv.rect(px1 - 16, py1 - 16, px1 - 8, py1 - 8, "#a8352f", 0.92)
    cv.rect(px1 - 14, py1 - 14, px1 - 10, py1 - 10, "#7a221e", 0.9)
    cv.px([(px1 - 13, py1 - 13)], "#d0605a", 0.7, 1)
    # bottom rod
    cv.rect(x0 - 4, my1, x1 + 4, my1 + 6, "#231915")
    cv.rect(x0 - 4, my1, x1 + 4, my1 + 1, "#4a3628", 0.9)
    cv.rect(x0 - 7, my1 - 1, x0 - 3, my1 + 7, "#3a2a20"); cv.rect(x1 + 3, my1 - 1, x1 + 7, my1 + 7, "#3a2a20")
    # tassels
    cv.rect(x0 + 2, my1 + 6, x0 + 4, my1 + 16, "#7a2630", 0.9)
    cv.rect(x1 - 4, my1 + 6, x1 - 2, my1 + 16, "#7a2630", 0.9)


def draw_katana(cv, hilt_x, hilt_y, tip_x, tip_y, saya="#121826", hilt="#262436", gold="#c8a45a", cord="#8a2a38", alpha=1.0):
    """Sheathed katana lying along a line (hilt at hilt_x,hilt_y; scabbard tip at tip_x,tip_y)."""
    dx, dy = tip_x - hilt_x, tip_y - hilt_y
    L = math.hypot(dx, dy)
    ux, uy = dx / L, dy / L
    px_, py_ = -uy, ux
    # scabbard from 30% to 100%
    sx, sy = hilt_x + dx * 0.28, hilt_y + dy * 0.28
    ex, ey = tip_x, tip_y
    sw = 3.2
    cv.poly([(sx + px_ * sw, sy + py_ * sw), (ex + px_ * sw * 0.9, ey + py_ * sw * 0.9),
             (ex - px_ * sw * 0.9, ey - py_ * sw * 0.9), (sx - px_ * sw, sy - py_ * sw)], saya, alpha)
    cv.line([(sx + px_ * (sw - 1), sy + py_ * (sw - 1)), (ex + px_ * (sw - 1.2), ey + py_ * (sw - 1.2))], "#3a4c6c", 1, alpha * 0.8)
    # hilt from 0% to 26%
    hx0, hy0 = hilt_x, hilt_y
    hx1, hy1 = hilt_x + dx * 0.26, hilt_y + dy * 0.26
    cv.poly([(hx0 + px_ * 2.8, hy0 + py_ * 2.8), (hx1 + px_ * 2.8, hy1 + py_ * 2.8),
             (hx1 - px_ * 2.8, hy1 - py_ * 2.8), (hx0 - px_ * 2.8, hy0 - py_ * 2.8)], hilt, alpha)
    for t in (0.06, 0.13, 0.20):
        mx, my = hx0 + dx * t, hy0 + dy * t
        cv.px([(mx - 1, my), (mx, my - 1), (mx + 1, my), (mx, my + 1)], "#b8a888", alpha * 0.75, 1)
    cv.px([(hx0, hy0)], gold, alpha, 2)
    # tsuba
    gx, gy = hilt_x + dx * 0.285, hilt_y + dy * 0.285
    cv.line([(gx + px_ * 6, gy + py_ * 6), (gx - px_ * 6, gy - py_ * 6)], gold, 3, alpha)
    cv.line([(gx + px_ * 6, gy + py_ * 6), (gx - px_ * 6, gy - py_ * 6)], "#7a6030", 1, alpha * 0.6)
    # koiguchi / kojiri fittings
    for t in (0.34, 0.62, 0.97):
        mx, my = hilt_x + dx * t, hilt_y + dy * t
        cv.px([(mx + px_ * 2, my + py_ * 2), (mx - px_ * 2, my - py_ * 2)], gold, alpha * 0.85, 1)
    # sageo cord loop
    cx_, cy_ = hilt_x + dx * 0.42, hilt_y + dy * 0.42
    cv.line([(cx_ + px_ * 3, cy_ + py_ * 3), (cx_ + px_ * 9, cy_ + py_ * 9 + 3), (cx_ + px_ * 4, cy_ + py_ * 5 + 7)], cord, 2, alpha)


def draw_chochin(cv, x, top, w=22, h=32, lit=True):
    """Hanging paper lantern (chochin) with warm glow."""
    x = int(x)
    top = int(top)
    hw = w // 2
    if lit:
        dither_glow(cv, x, top + 18 + h // 2, 6, 58, "#f2a85c", 0.20, 1.9, BAYER4)
    # cord + cap
    cv.rect(x - 1, top, x + 1, top + 8, "#1a1214")
    cv.rect(x - hw + 3, top + 8, x + hw - 2, top + 13, "#1c1214")
    cv.rect(x - hw + 4, top + 8, x + hw - 4, top + 9, "#4a3628", 0.7)
    # body
    by0 = top + 12
    by1 = top + 12 + h
    cv.rect(x - hw + 2, by0, x + hw - 1, by1, "#d9a24e")
    cv.disc(x, by0 + 4, hw - 2, 5, "#d9a24e")
    cv.disc(x, by1 - 4, hw - 2, 5, "#d9a24e")
    # inner light
    cv.rect(x - hw + 4, by0 + 5, x + hw - 3, by1 - 4, "#fbe3a0", 0.95)
    cv.rect(x - hw + 6, by0 + 9, x + hw - 5, by1 - 9, "#fff3cc", 0.9)
    cv.disc(x, by0 + 5, hw - 4, 4, "#f0c470", 0.9)
    cv.disc(x, by1 - 5, hw - 4, 4, "#f0c470", 0.9)
    # ribs
    for k in range(1, 5):
        ry = by0 + int(k * h / 5.0) + 1
        cv.rect(x - hw + 3, ry, x + hw - 2, ry + 1, "#b8803a", 0.62)
    # vertical seam + crest dab
    cv.rect(x - 1, by0 + 6, x + 1, by1 - 5, "#c8903e", 0.5)
    cv.rect(x - 3, top + 12 + h // 2 - 3, x + 3, top + 12 + h // 2 + 3, "#a8283c", 0.75)
    # base cap + tassel
    cv.rect(x - hw + 3, by1 - 1, x + hw - 2, by1 + 4, "#1c1214")
    cv.rect(x - hw + 4, by1 - 1, x + hw - 4, by1, "#4a3628", 0.7)
    cv.rect(x - 1, by1 + 4, x + 1, by1 + 12, "#8a2a38", 0.9)
    cv.rect(x - 1, by1 + 12, x + 2, by1 + 15, "#6a1e2c", 0.9)


def dojo_bg():
    cv = Canvas(fill="#120e12")
    rng = np.random.default_rng(12101)
    # ================= garden seen through the open shoji (separate canvas, pasted) =================
    g = Canvas(fill="#070d1e")
    ramp = sample_ramp([(0.0, "#060b1a"), (0.32, "#0b1730"), (0.62, "#132644"), (0.84, "#1e385c"), (1.0, "#294a70")], 16)
    b = BAYER8.sub(0, 0, W, H)
    ys = np.arange(H, dtype=np.float32) + 0.5
    t = np.clip(ys / 250.0, 0, 1)
    idx = np.clip(np.floor((t * 15)[:, None] + b), 0, 15).astype(np.int32)
    g.a[..., :3] = ramp[idx]
    g.a[..., 3] = 255.0
    rg = np.random.default_rng(12102)
    # stars inside the garden view
    for _ in range(70):
        x = int(rg.integers(150, 500)); y = int(rg.integers(6, 190))
        if (x - 300) ** 2 + (y - 74) ** 2 < 70 ** 2:
            continue
        if rg.random() < 0.3 and (x < 220 or x > 430):
            continue
        g.px([(x, y)], ("#eef3f8", "#a9c8e8", "#f2d28a")[int(rg.integers(0, 3))], rg.uniform(0.3, 0.85), 1)
    # moon
    draw_moon(g, 300, 74, 28, "#f4e8c4", "#fffbe6", "#c9b890", "#f2d28a", 0.34, seed=71, mare="#c2b48e",
              halo_outer=2.6, halo_inner=1.6)
    for (x, y, L, t_, a, col, hi) in ((210, 124, 170, 5, 0.55, "#16294a", "#4a6a9a"), (356, 152, 180, 5, 0.5, "#1b3052", "#5578a8"),
                                     (250, 188, 220, 6, 0.5, "#1d3558", "#5a7eac")):
        draw_kasumi(g, x, y, L, t_, col, hi=hi, alpha=a, hi_alpha=0.5)
    # bamboo in the garden
    for (x, w, top) in ((158, 4, 46), (170, 5, 18), (182, 3, 96), (194, 5, 58), (206, 4, 112), (218, 3, 78), (230, 4, 126)):
        draw_bamboo(g, x, 252, top, w, "#0c1c32", "#1e3a58", "#28486a", ("#12324a", "#1b4262", "#0f2a42"), rng=rg, dark="#081424")
    for (x, w, top) in ((420, 4, 120), (432, 3, 84), (444, 5, 52), (457, 4, 98), (470, 5, 22), (482, 4, 66), (494, 3, 110)):
        draw_bamboo(g, x, 252, top, w, "#0c1c32", "#1e3a58", "#28486a", ("#12324a", "#1b4262", "#0f2a42"), rng=rg, dark="#081424")
    for (x, w, top) in ((262, 3, 142), (318, 3, 132), (346, 3, 150), (384, 3, 136)):
        draw_bamboo(g, x, 252, top, w, "#0e2138", "#1c3856", "#254464", ("#13344e", "#1a4264"), rng=rg, dark="#0a182a", alpha=0.9, leaf_amount=0.6)
    # low bamboo fence (takegaki) along the back of the garden
    for fx0, fx1 in ((146, 262), (366, 504)):
        g.rect(fx0, 230, fx1, 234, "#16283f")
        g.rect(fx0, 230, fx1, 231, "#32547c", 0.85)
        for xx in range(fx0 + 2, fx1, 5):
            g.rect(xx, 234, xx + 2, 250, "#10203a", 0.92)
            g.rect(xx, 234, xx + 1, 250, "#1c3654", 0.55)
        for xx in range(fx0, fx1, 29):
            g.rect(xx, 226, xx + 3, 252, "#0c1a2e")
            g.rect(xx + 2, 226, xx + 3, 252, "#2c4c72", 0.7)
            g.rect(xx, 225, xx + 3, 227, "#2c4c72", 0.8)
    # garden ground + stepping stones
    g.rect(146, 246, 504, 262, "#0c1a2c")
    g.rect(146, 244, 504, 247, "#1d3a5c")
    for (cx, cy, rx, ry) in ((272, 249, 16, 3), (322, 251, 14, 3), (368, 249, 17, 3), (300, 253, 12, 2)):
        g.disc(cx, cy, rx, ry, "#152a44")
        g.line([(cx - rx + 3, cy - ry + 1), (cx + rx - 4, cy - ry + 1)], "#3e628c", 1, 0.6)
    for (x, y, L, t_, a) in ((156, 232, 140, 5, 0.4), (338, 226, 160, 5, 0.36), (250, 240, 140, 4, 0.3)):
        draw_kasumi(g, x, y, L, t_, "#27486e", hi="#6a92bc", alpha=a, hi_alpha=0.5)
    draw_stone_lantern(g, 398, 252, 38, c_stone="#16283a", c_dark="#0a1626", c_light="#325672", c_glow="#ffe0a0", glow=True, glow_alpha=0.32)
    for (x, h, sp) in ((244, 18, 9), (366, 16, 8), (412, 20, 9), (280, 14, 7)):
        draw_grass(g, x, 254, h, "#0e2238", 0.95, False, rg, blades=6, spread=sp, thick=1)

    # ================= interior shell =================
    # ceiling
    cv.rect(0, 0, W, 28, "#0c0a0e")
    for x in range(0, W, 72):
        cv.rect(x, 0, x + 7, 28, "#171218", 0.95)
        cv.rect(x + 7, 0, x + 8, 28, "#08070a", 0.9)
    # paste garden view into the opening
    gx0, gx1 = 146, 504
    cv.a[0:252, gx0:gx1] = g.a[0:252, gx0:gx1]
    # interior walls (vertical boards)
    for (wx0, wx1) in ((0, 140), (510, W)):
        cv.rect(wx0, 28, wx1, 252, "#1a1316")
        for x in range(wx0, wx1, 17):
            cv.rect(x, 28, x + 1, 252, "#100b0e", 0.85)
            cv.rect(x + 1, 28, x + 2, 252, "#261b1c", 0.35)
        # wainscot rail
        cv.rect(wx0, 222, wx1, 252, "#150f12")
        cv.rect(wx0, 220, wx1, 224, "#30221f")
        cv.rect(wx0, 220, wx1, 221, "#4a352a", 0.45)
        cv.rect(wx0, 244, wx1, 252, "#100b0e", 0.8)
    # wall posts framing the opening
    for px_ in (136, 500):
        cv.rect(px_, 28, px_ + 10, 252, "#231820")
        cv.rect(px_, 28, px_ + 2, 252, "#100b0e", 0.85)
        cv.rect(px_ + 8, 28, px_ + 10, 252, "#3c2a26", 0.6)
    # ================= shoji screens (slid open at both sides) =================
    draw_shoji(cv, 146, 38, 216, 252, seed=3)
    draw_shoji(cv, 434, 38, 504, 252, seed=4)
    # lintel beam (kamoi) across the top of the shoji
    cv.rect(132, 26, 512, 40, "#241820")
    cv.rect(132, 26, 512, 28, "#3e2b26", 0.9)
    cv.rect(132, 28, 512, 29, "#55392e", 0.5)
    cv.rect(132, 38, 512, 40, "#120c0f", 0.9)
    for _ in range(18):
        gx = int(rng.integers(140, 496)); gy = int(rng.integers(30, 37))
        cv.rect(gx, gy, gx + int(rng.integers(8, 24)), gy + 1, "#2e1f1c", 0.6)
    # ================= wall decor =================
    draw_kakejiku(cv, 70, 58, 52, 150, seed=1)
    # small wooden shelf with a vase on the left wall below the scroll
    cv.rect(22, 224, 118, 228, "#2a1c18"); cv.rect(22, 224, 118, 225, "#4a3628", 0.7)
    # --- katana rack on the right wall ---
    rx0, rx1 = 520, 634
    cv.rect(rx0, 98, rx1, 210, "#1d1513")
    cv.rect(rx0, 98, rx1, 101, "#33241e", 0.9)
    cv.rect(rx0, 98, rx0 + 3, 210, "#120c0c", 0.9)
    cv.rect(rx1 - 3, 98, rx1, 210, "#33241e", 0.6)
    cv.rect(rx0 + 6, 104, rx1 - 6, 204, "#151011", 0.9)
    # rack shelves & pegs
    for sy_ in (150, 180):
        cv.rect(rx0 + 8, sy_, rx1 - 8, sy_ + 4, "#3a2a22")
        cv.rect(rx0 + 8, sy_, rx1 - 8, sy_ + 1, "#5e4636", 0.8)
    cv.rect(rx0 + 16, 104, rx0 + 21, 204, "#241a18"); cv.rect(rx1 - 21, 104, rx1 - 16, 204, "#241a18")
    draw_katana(cv, rx0 + 14, 140, rx1 - 12, 134, saya="#121a2a", hilt="#2a2838", gold="#c8a45a", cord="#8a2a38")
    draw_katana(cv, rx0 + 18, 171, rx1 - 16, 168, saya="#1a1420", hilt="#2e2a36", gold="#b8934e", cord="#5a6a8a")
    # small hanging plaque / crest above the rack
    cv.rect(rx0 + 40, 116, rx0 + 74, 140, "#221a18")
    cv.rect(rx0 + 42, 118, rx0 + 72, 138, "#2e2420", 0.9)
    cv.disc(rx0 + 57, 128, 7, 7, "#c8a45a", 0.75)
    cv.disc(rx0 + 57, 128, 4, 4, "#2e2420", 1.0)
    # ================= engawa (veranda) =================
    cv.rect(0, 252, W, 316, "#33251f")
    boards = ((256, 271, "#3c2c24"), (271, 286, "#35261f"), (286, 301, "#2d211c"), (301, 316, "#251b19"))
    for i, (ya, yb, col) in enumerate(boards):
        cv.rect(0, ya, W, yb, col)
        cv.rect(0, ya, W, ya + 2, "#110c0d", 0.9)
        cv.rect(0, ya + 2, W, ya + 3, "#5e4737", 0.5)
        for _ in range(22):
            gx = int(rng.integers(0, W - 30)); gy = int(rng.integers(ya + 5, yb - 2))
            cv.rect(gx, gy, gx + int(rng.integers(8, 28)), gy + 1, ("#241a18", "#463528", "#1e1615")[int(rng.integers(0, 3))], 0.5)
        for x in range(int(rng.integers(0, 50)) + i * 27, W, 104):
            cv.rect(x, ya + 2, x + 1, yb, "#120d0e", 0.85)
    # sill / threshold beam under the shoji
    cv.rect(132, 248, 512, 257, "#2a1c18")
    cv.rect(132, 248, 512, 250, "#5e4636", 0.85)
    cv.rect(132, 255, 512, 257, "#100b0c", 0.9)
    # moonlit sheen on the veranda in front of the opening (trapezoid spreading toward the viewer)
    X = np.arange(W, dtype=np.float32)[None, :]
    Yv = np.arange(256, 316, dtype=np.float32)[:, None] + 0.5
    halfw = 108.0 + (Yv - 256.0) * 0.50
    zone_x = np.clip((X - (326.0 - halfw)) / 16.0, 0, 1) * np.clip(((326.0 + halfw) - X) / 16.0, 0, 1)
    zone_y = np.clip((Yv - 256.0) / 4.0, 0, 1) * np.clip((318.0 - Yv) / 40.0, 0, 1) ** 1.2
    covm = zone_x * zone_y
    dither_region(cv, 0, 256, covm * 0.95, "#7f98b8", 0.26, BAYER8)
    dither_region(cv, 0, 256, (covm ** 2.8) * 0.9, "#c2d2e8", 0.18, BAYER8)
    # crisp reflection streaks along the board grain inside the lit zone
    for (ya, xa, xb) in ((263, 250, 404), (278, 240, 414), (293, 226, 428), (308, 214, 438)):
        cv.rect(xa, ya, xb, ya + 1, "#9db4d2", 0.30)
        cv.rect(xa + 34, ya + 3, xa + 112, ya + 4, "#c8d8ee", 0.24)
        cv.rect(xb - 70, ya + 6, xb - 18, ya + 7, "#8fa6c6", 0.22)
    # warm lantern pools on the veranda sill
    for lx in (232, 418):
        Xl = np.arange(lx - 46, lx + 46, dtype=np.float32)[None, :] + 0.5
        Yl = np.arange(252, 300, dtype=np.float32)[:, None] + 0.5
        covl = np.clip(1.0 - np.sqrt(((Xl - lx) / 42.0) ** 2 + ((Yl - 262) / 26.0) ** 2), 0, 1) * 1.6
        dither_region(cv, lx - 46, 252, covl, "#f2a85c", 0.26, BAYER4)
    # foreground room floor (step down in front of the veranda)
    cv.rect(0, 316, W, H, "#161012")
    cv.rect(0, 314, W, 318, "#3a2a22", 0.95)
    cv.rect(0, 316, W, 317, "#0c0809", 0.9)
    ramp_f = sample_ramp([(0.0, "#1a1315"), (0.5, "#130e11"), (1.0, "#0d0a0d")], 6)
    tt = np.clip((ys - 318.0) / 42.0, 0, 1)
    idxf = np.clip(np.floor((tt * 5)[:, None] + BAYER4.sub(0, 0, W, H)), 0, 5).astype(np.int32)
    floorf = ramp_f[idxf]
    sel = ys >= 318
    cv.a[sel, :, :3] = floorf[sel]
    for x in range(38, W, 118):
        cv.rect(x, 318, x + 2, H, "#0b080a", 0.8)
    for yy in (338, 356):
        cv.rect(0, yy, W, yy + 2, "#0b080a", 0.7)
        cv.rect(0, yy + 2, W, yy + 3, "#221819", 0.4)
    # ================= props on the veranda =================
    # tea tray on the left
    cv.disc(88, 293, 22, 5.5, "#1a1214")
    cv.line([(68, 291), (108, 291)], "#4a3628", 1, 0.65)
    cv.disc(82, 286, 8.5, 7, "#141c26"); cv.line([(77, 282), (82, 280), (87, 282)], "#3e5670", 1, 0.7)
    cv.line([(90, 286), (97, 282)], "#141c26", 3); cv.line([(75, 285), (71, 283), (73, 290)], "#141c26", 2)
    cv.px([(82, 278)], "#3e5670", 0.8, 2)
    cv.disc(99, 289, 4.5, 3.6, "#1c2632"); cv.line([(96, 287), (102, 287)], "#506a86", 1, 0.7)
    # geta sandals on the right
    for gx in (560, 578):
        cv.rect(gx, 292, gx + 13, 297, "#1c1414"); cv.rect(gx + 1, 289, gx + 12, 292, "#2a1c18")
        cv.px([(gx + 3, 297), (gx + 9, 297)], "#0d0a0b", 0.9, 2)
        cv.line([(gx + 2, 290), (gx + 10, 290)], "#7a2a38", 2, 0.85)
    # ================= hanging lanterns =================
    draw_chochin(cv, 232, 40, 24, 32, True)
    draw_chochin(cv, 418, 40, 24, 32, True)
    # ================= drifting petals + dust motes =================
    rp = np.random.default_rng(12103)
    for _ in range(16):
        px2 = rp.uniform(168, 486); py2 = rp.uniform(120, 300)
        col = ("#f4c8d2", "#e8b0bc", "#f7d6de")[int(rp.integers(0, 3))]
        cv.rect(px2, py2, px2 + int(rp.integers(2, 4)), py2 + 1, col, rp.uniform(0.3, 0.6))
    for _ in range(12):
        px2 = rp.uniform(226, 446); py2 = rp.uniform(262, 310)
        cv.rect(px2, py2, px2 + int(rp.integers(2, 5)), py2 + 1, "#f0c0cc", rp.uniform(0.3, 0.45))
    for _ in range(18):
        px2 = rp.uniform(150, 500); py2 = rp.uniform(60, 240)
        cv.px([(px2, py2)], "#f2d28a", rp.uniform(0.2, 0.5), 1)
    return cv


def result_bg():
    cv = Canvas(fill="#06070f")
    stops = [(0.0, "#05060e"), (0.26, "#0f0e1c"), (0.48, "#201523"), (0.68, "#3a1f2a"), (0.83, "#5e2e34"),
             (0.93, "#88403c"), (1.0, "#3a2028")]
    sky_ramp(cv, stops, 20, BAYER8)
    ys = np.arange(H, dtype=np.float32) + 0.5
    cov = np.clip((ys - 150) / 92.0, 0, 1) ** 1.5
    dither_region(cv, 0, 0, np.repeat(cov[:, None], W, axis=1), "#c2564a", 0.24, BAYER8)
    dither_glow(cv, 424, 190, 30, 190, "#e2585a", 0.28, 1.8, BAYER8)
    add_stars(cv, 13101, 60, y_max=176, excl=((424, 190, 82),), twinkles=3, colors=("#f2e6e0", "#e8b8b8", "#f2d28a"),
              amin=0.2, amax=0.65)
    # low crimson moon (left of the planted katana so both read clearly)
    draw_moon(cv, 424, 190, 34, "#d64852", "#ee7a72", "#a13244", "#e2585a", 0.38, seed=81, mare="#b83c4c",
              halo_outer=2.3, halo_inner=1.5, sh=0.24)
    # dusk cloud bars
    for (x, y, L, t_, a, col, hi) in ((24, 148, 210, 6, 0.6, "#241628", "#7a3a40"), (316, 122, 200, 6, 0.6, "#201426", "#8a4244"),
                                     (476, 180, 170, 5, 0.68, "#2e1a2a", "#c2605a"), (58, 208, 190, 5, 0.55, "#33202e", "#a8504a"),
                                     (486, 84, 160, 5, 0.5, "#1a1426", "#4a2a3a"), (240, 62, 150, 4, 0.45, "#181226", "#3e2638")):
        draw_kasumi(cv, x, y, L, t_, col, hi=hi, alpha=a, hi_alpha=0.5)
    # far ridge with abandoned banners and pikes
    cA = ridge_curve(224, 12, 111, harm=(1, 2, 3, 5), peaks=((84, 14, 112, 1.3, 0), (524, 16, 124, 1.25, 0), (330, 8, 90, 1.4, 0)), floor_y=238)
    fill_ridge(cv, cA, "#2c1c30", rim="#6a3a44", rim_px=2, rim_alpha=0.85, rim2="#3e2838")
    rng = np.random.default_rng(13202)
    for (bx, hh, fl) in ((52, 26, 1), (76, 34, -1), (146, 22, 1), (188, 30, 1), (548, 34, -1), (576, 24, 1), (610, 30, 1), (300, 18, -1)):
        by = int(cA[bx % W]) + 3
        cv.rect(bx, by - hh, bx + 2, by + 2, "#1e1426", 0.95)
        if fl > 0:
            cv.poly([(bx + 2, by - hh), (bx + 12, by - hh + 5), (bx + 2, by - hh + 9)], "#3a2030", 0.9)
        else:
            cv.poly([(bx, by - hh), (bx - 10, by - hh + 5), (bx, by - hh + 9)], "#3a2030", 0.9)
        cv.px([(bx + 1, by - hh - 2)], "#8a4a4a", 0.8, 2)
    # a lone broken torii far left
    draw_torii(cv, 238, int(cA[238]) + 6, 32, 34, "#241830", c_dark="#1a1226", c_light="#7a4450", alpha=0.9)
    # ember-dusk mist over the field edge
    for (x, y, L, t_, a) in ((10, 226, 230, 6, 0.36), (300, 234, 200, 5, 0.3), (480, 224, 170, 5, 0.3)):
        draw_kasumi(cv, x, y, L, t_, "#6a3440", hi="#c06a5c", lo="#3c1f2c", alpha=a, hi_alpha=0.45)
    # ================= field =================
    ramp_f = sample_ramp([(0.0, "#2c1c2e"), (0.3, "#211626"), (0.65, "#181220"), (1.0, "#0d0b16")], 10)
    tt = np.clip((ys - 240.0) / 120.0, 0, 1)
    b4 = BAYER4.sub(0, 0, W, H)
    idxf = np.clip(np.floor((tt * 9)[:, None] + b4), 0, 9).astype(np.int32)
    field = ramp_f[idxf]
    sel = ys >= 240
    cv.a[sel, :, :3] = field[sel]
    cv.a[sel, :, 3] = 255.0
    cv.rect(0, 238, W, 241, "#4a2e3c", 0.9)
    cv.rect(0, 240, W, 242, "#2a1c2c", 0.8)
    # field grass ticks in perspective rows + dark tussocks
    for i, gy in enumerate((247, 256, 267, 280, 296, 315, 337, 356)):
        n = 34 + i * 5
        for _ in range(n):
            x = int(rng.uniform(0, W)); y = int(gy + rng.uniform(-3, 3))
            ln = 2 + i // 2 + int(rng.integers(0, 3))
            cv.rect(x, y, x + ln, y + 1, ("#181222", "#1e1628", "#3a2838")[int(rng.integers(0, 3))], 0.6)
            if rng.random() < 0.3:
                cv.px([(x + ln, y - 1)], "#4a3444", 0.5, 1)
        if gy > 280:
            for _ in range(3 + i):
                txx = int(rng.uniform(20, W - 20)); tyy = int(gy + rng.uniform(-4, 6))
                draw_grass(cv, txx, tyy + 4, 8 + i * 2, "#0d0a14", 0.85, False, rng, blades=5, spread=8 + i, thick=1)
    # ================= sheathed katana planted in the field =================
    draw_sheathed_katana(cv, 478, 326, lean=0.17)
    # ================= scattered & drifting petals =================
    rp = np.random.default_rng(13303)
    pcols = ("#eaa9b5", "#f6cbd2", "#cf8c9c", "#f9d9dd")
    # petals resting on the field: small two-row petal shapes, denser in the mid-distance
    for _ in range(76):
        x = rp.uniform(4, 630); y = rp.uniform(246, 354)
        col = pcols[int(rp.integers(0, 4))]
        a = rp.uniform(0.42, 0.82) * (0.72 + 0.28 * ((y - 246) / 110.0))
        w_ = int(rp.integers(3, 6))
        cv.rect(x, y, x + w_, y + 1, col, a)
        if rp.random() < 0.6:
            cv.rect(x + 1, y + 1, x + w_ - 1, y + 2, "#bf7e90", a * 0.7)
        if rp.random() < 0.3:
            cv.px([(x + w_, y - 1)], col, a * 0.8, 1)
    # drifting petals in the air
    for _ in range(40):
        x = rp.uniform(20, 630); y = rp.uniform(70, 330)
        col = pcols[int(rp.integers(0, 4))]
        a = rp.uniform(0.32, 0.7)
        if rp.random() < 0.62:
            w_ = int(rp.integers(3, 5))
            cv.rect(x, y, x + w_, y + 2, col, a)
            cv.rect(x + w_ - 2, y + (2 if rp.random() < 0.5 else -1), x + w_, y + 3, col, a * 0.7)
        else:
            w_ = int(rp.integers(5, 8))
            cv.rect(x, y, x + w_, y + 2, col, a * 0.9)
            cv.rect(x + 1, y + 2, x + w_ - 2, y + 3, "#c48494", a * 0.75)
            cv.rect(x + w_ - 3, y - 1, x + w_, y + 1, col, a * 0.8)
    # foreground grass silhouettes (corners)
    draw_grass(cv, 16, 356, 44, "#06050d", 0.95, False, rng, blades=11, spread=30, lean=0.08, thick=2)
    draw_grass(cv, 622, 356, 40, "#06050d", 0.95, False, rng, blades=10, spread=26, lean=-0.08, thick=2)
    for (gx, gh) in ((118, 26), (236, 20), (556, 30), (664 % 640, 24)):
        draw_grass(cv, gx, 358, gh, "#07060e", 0.92, False, rng, blades=7, spread=16, thick=2)
    return cv


def draw_sheathed_katana(cv, bx, by, lean=0.17):
    """Sheathed katana planted tip-down in the earth, hilt in the air, dusk rim light."""
    ink = "#0a0c16"
    ink_hi = "#2a3350"
    rim = "#c86a64"
    gold = "#d0a85a"
    gold_dk = "#6a5228"
    cord = "#8a2438"
    ux, uy = lean, -1.0
    L = math.hypot(ux, uy)
    ux, uy = ux / L, uy / L
    px_, py_ = -uy, ux

    def at(d):
        return (bx + ux * d, by + uy * d)

    def seg(d0, d1, hw, col, alpha=1.0):
        a = at(d0); b = at(d1)
        cv.poly([(a[0] + px_ * hw, a[1] + py_ * hw), (b[0] + px_ * hw, b[1] + py_ * hw),
                 (b[0] - px_ * hw, b[1] - py_ * hw), (a[0] - px_ * hw, a[1] - py_ * hw)], col, alpha)

    # ground shadow + disturbed earth/grass at the base
    cv.disc(bx + 3, by, 14, 4.0, "#07060e", 0.6)
    cv.disc(bx + 8, by + 3, 24, 4.5, "#08070f", 0.4)
    # scabbard (saya): 0..96
    seg(4, 96, 3.4, ink)
    # edge highlights
    a = at(8); b = at(94)
    cv.line([(a[0] + px_ * 2.4, a[1] + py_ * 2.4), (b[0] + px_ * 2.4, b[1] + py_ * 2.4)], ink_hi, 1, 0.8)
    cv.line([(a[0] - px_ * 2.8, a[1] - py_ * 2.8), (b[0] - px_ * 2.8, b[1] - py_ * 2.8)], rim, 1, 0.65)
    # sageo cord wraps
    for d in (34, 38, 42):
        seg(d, d + 2.4, 4.0, cord)
    ca = at(40)
    cv.line([(ca[0] - px_ * 4, ca[1] - py_ * 4), (ca[0] - px_ * 11, ca[1] - py_ * 8 + 4), (ca[0] - px_ * 7, ca[1] - py_ * 5 + 15)], cord, 2, 0.95)
    # koiguchi (mouth fitting) + tsuba
    seg(92, 97, 4.0, gold, 0.9)
    g = at(99)
    cv.line([(g[0] + px_ * 7.5, g[1] + py_ * 7.5), (g[0] - px_ * 7.5, g[1] - py_ * 7.5)], gold, 3)
    cv.line([(g[0] + px_ * 7.5, g[1] + py_ * 7.5), (g[0] - px_ * 7.5, g[1] - py_ * 7.5)], gold_dk, 1, 0.6)
    # hilt (tsuka): 102..130
    seg(102, 130, 3.6, "#131a2c")
    for k in range(5):
        d = 105 + k * 5
        c = at(d)
        cv.px([(c[0] + px_ * 2, c[1] + py_ * 2), (c[0], c[1]), (c[0] - px_ * 2, c[1] - py_ * 2)], "#c8b088", 0.8, 1)
    seg(128, 132, 4.0, gold, 0.95)
    # rim light on the hilt
    a = at(104); b = at(130)
    cv.line([(a[0] - px_ * 3.2, a[1] - py_ * 3.2), (b[0] - px_ * 3.2, b[1] - py_ * 3.2)], rim, 1, 0.5)
    # low grass at the base
    rng = np.random.default_rng(77)
    draw_grass(cv, bx + 4, by + 6, 12, "#0a0913", 0.9, False, rng, blades=7, spread=12, thick=1)


SKY_FUNCS = {"bamboo": bamboo_sky, "castle": castle_sky, "ice": ice_sky, "storm": storm_sky, "citadel": citadel_sky}
FAR_FUNCS = {"bamboo": bamboo_far, "castle": castle_far, "ice": ice_far, "storm": storm_far, "citadel": citadel_far}
MID_FUNCS = {"bamboo": bamboo_mid, "castle": castle_mid, "ice": ice_mid, "storm": storm_mid, "citadel": citadel_mid}
NEAR_FUNCS = {"bamboo": bamboo_near, "castle": castle_near, "ice": ice_near, "storm": storm_near, "citadel": citadel_near}
FLOOR_BODY = {"bamboo": (34, 53, 44), "castle": (58, 35, 32), "ice": (38, 58, 82), "storm": (47, 47, 72), "citadel": (44, 22, 34)}

EXPECTED = []
for _t in THEMES:
    for _s in ("sky", "far", "mid", "near", "floor"):
        EXPECTED.append((f"{_t}_{_s}.png", 64 if _s == "floor" else 640, 64 if _s == "floor" else 360))
EXPECTED += [("title_bg.png", 640, 360), ("dojo_bg.png", 640, 360), ("result_bg.png", 640, 360)]


def bg_path(name):
    return os.path.join(BG_DIR, name)


def generate_all():
    os.makedirs(BG_DIR, exist_ok=True)
    os.makedirs(DOCS_DIR, exist_ok=True)
    t_all = time.time()
    for theme in THEMES:
        t0 = time.time()
        SKY_FUNCS[theme]().save(bg_path(f"{theme}_sky.png"))
        FAR_FUNCS[theme]().save(bg_path(f"{theme}_far.png"))
        MID_FUNCS[theme]().save(bg_path(f"{theme}_mid.png"))
        NEAR_FUNCS[theme]().save(bg_path(f"{theme}_near.png"))
        Image.fromarray(FLOOR_FUNCS[theme](), "RGBA").save(bg_path(f"{theme}_floor.png"), optimize=True)
        print(f"  [theme] {theme:8s} sky/far/mid/near/floor  {time.time() - t0:5.2f}s")
    for name, fn in (("title_bg.png", title_bg), ("dojo_bg.png", dojo_bg), ("result_bg.png", result_bg)):
        t0 = time.time()
        fn().save(bg_path(name))
        print(f"  [scene] {name:14s} {time.time() - t0:5.2f}s")
    print(f"  total generation: {time.time() - t_all:5.2f}s")


# ---------------------------------------------------------------------------
# Validation
# ---------------------------------------------------------------------------


def seam_metrics(path):
    arr = np.asarray(Image.open(path).convert("RGBA"), dtype=np.float32)
    seam = float(np.abs(arr[:, 0] - arr[:, -1]).mean())
    adj = np.abs(arr[:, 1:] - arr[:, :-1]).mean(axis=(0, 2))  # per boundary gap
    adj_all = float(adj.mean())
    adj_edge = float(max(adj[0], adj[-1]))
    adj_max = float(adj.max())
    return seam, adj_all, adj_edge, adj_max


def validate():
    print("\n== File validation ==")
    ok = True
    for name, w, h in EXPECTED:
        p = bg_path(name)
        if not os.path.exists(p):
            print(f"  MISSING {name}")
            ok = False
            continue
        im = Image.open(p)
        size = os.path.getsize(p)
        good = (im.size == (w, h) and im.mode in ("RGBA", "RGB") and size > 200)
        if not good:
            ok = False
        print(f"  {'OK ' if good else 'BAD'} {name:20s} {im.size[0]}x{im.size[1]} {im.mode} {size:8d} bytes")
    print("\n== Seam check (mean abs diff across the wrap boundary vs. ordinary adjacent columns) ==")
    print("  seam    = mean|col[63 or 639] - col[0]|  (the gap the tiler creates)")
    print("  edge    = mean of the two ordinary gaps right next to it: |col1-col0| and |col_last-col_{last-1}|")
    print("  all     = mean over every ordinary adjacent column gap in the tile\n")
    print("  file                  seam       edge       all     seam/edge  seam/all   verdict")
    for theme in THEMES:
        for layer in ("far", "mid", "near", "floor"):
            name = f"{theme}_{layer}.png"
            seam, adj_mean, adj_edge, adj_max = seam_metrics(bg_path(name))
            r_edge = seam / max(adj_edge, 0.05)
            r_all = seam / max(adj_mean, 0.05)
            # seamless when the wrap gap is no worse than the local neighbourhood gaps
            ok_line = (seam <= 1.6 * adj_edge + 0.75) or (seam <= 1.35 * adj_mean + 0.6)
            if not ok_line:
                ok = False
            print(f"  {name:20s} {seam:8.3f}  {adj_edge:8.3f}  {adj_mean:8.3f}   {r_edge:8.3f}  {r_all:8.3f}   {'PASS' if ok_line else 'FAIL'}")
    # sanity: sky opaque, overlays mostly transparent
    for theme in THEMES:
        sky = np.asarray(Image.open(bg_path(f"{theme}_sky.png")).convert("RGBA"))
        assert sky[..., 3].min() == 255, f"{theme}_sky not opaque"
        for layer in ("far", "mid", "near"):
            a = np.asarray(Image.open(bg_path(f"{theme}_{layer}.png")).convert("RGBA"))[..., 3]
            frac = (a > 0).mean()
            assert 0.02 < frac < 0.999 or layer == "far", f"{theme}_{layer} coverage odd: {frac:.3f}"
    print(f"\n  overall: {'ALL CHECKS PASS' if ok else 'SOME CHECKS FAILED'}")
    return ok


# ---------------------------------------------------------------------------
# Review sheets
# ---------------------------------------------------------------------------


def _font(size=13):
    for name in ("consola.ttf", "arial.ttf", "DejaVuSans.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except Exception:
            pass
    try:
        return ImageFont.load_default(size=size)
    except Exception:
        return ImageFont.load_default()


def _label(draw, x, y, text, font, fill=(230, 226, 210)):
    draw.rectangle([x, y, x + 8 + 7 * len(text), y + 19], fill=(14, 16, 26))
    draw.text((x + 4, y + 2), text, font=font, fill=fill)


def load_layers(theme):
    return [Image.open(bg_path(f"{theme}_{s}.png")).convert("RGBA") for s in ("sky", "far", "mid", "near")]


def game_composite(theme, with_floor=True, tiled=False):
    """sky+far+mid+near (+ floor strip + dark ground body) as the stage draws it."""
    sky, far, mid, near = load_layers(theme)
    cw = 1280 if tiled else 640
    im = Image.new("RGBA", (cw, 360), (0, 0, 0, 255))
    reps = 2 if tiled else 1
    for r in range(reps):
        im.paste(sky, (r * 640, 0))
        for layer in (far, mid, near):
            im.alpha_composite(layer, (r * 640, 0))
    if with_floor:
        fl = Image.open(bg_path(f"{theme}_floor.png")).convert("RGBA")
        body = FLOOR_BODY[theme]
        # mimic stage.gd ground body (darkened bands below the 64px tile strip)
        px = ImageDraw.Draw(im)
        px.rectangle([0, 316, cw, 338], fill=tuple(int(v * 0.38) for v in body) + (255,))
        px.rectangle([0, 338, cw, 360], fill=tuple(int(v * 0.30) for v in body) + (255,))
        for r in range(cw // 64):
            im.alpha_composite(fl, (r * 64, 252))
    return im


def build_previews():
    font = _font(13)
    # ---------------- main contact sheet ----------------
    cell_w, cell_h = 648, 384
    pad = 8
    cols = 2
    rows = 4
    sheet_w = cols * cell_w + 3 * pad
    grid_h = rows * cell_h + (rows + 1) * pad
    floor_box = 356
    sheet_h = 26 + grid_h + 26 + floor_box + 10
    sheet = Image.new("RGB", (sheet_w, sheet_h), (22, 24, 34))
    dr = ImageDraw.Draw(sheet)
    dr.text((pad + 2, 5), "BLADE ECHO — background review sheet (1x). Theme composites include the stage floor strip at y=252.", font=font, fill=(235, 230, 212))
    items = []
    for theme in THEMES:
        items.append((f"{theme}  (sky + far + mid + near + floor)", game_composite(theme, True)))
    for name in ("title_bg.png", "dojo_bg.png", "result_bg.png"):
        items.append((name, Image.open(bg_path(name)).convert("RGBA")))
    for idx, (label, im) in enumerate(items):
        r, c = divmod(idx, cols)
        x = pad + c * (cell_w + pad)
        y = 26 + pad + r * (cell_h + pad)
        dr.rectangle([x, y, x + cell_w, y + cell_h], fill=(14, 16, 24))
        _label(dr, x, y, label, font)
        sheet.paste(im.convert("RGB"), (x + 4, y + 22))
    # floors row
    fy = 26 + grid_h + 24
    dr.text((pad + 2, fy), "Floor tiles (64x64): 4x zoom | 4 tiles tiled at 1x (seam check)", font=font, fill=(235, 230, 212))
    fy += 22
    for i, theme in enumerate(THEMES):
        fl = Image.open(bg_path(f"{theme}_floor.png")).convert("RGBA")
        x = pad + i * (256 + 8)
        dr.rectangle([x, fy, x + 256, fy + floor_box - 10], fill=(14, 16, 24))
        _label(dr, x, fy, f"{theme}_floor", font)
        sheet.paste(fl.resize((256, 256), Image.NEAREST).convert("RGB"), (x, fy + 22))
        strip = Image.new("RGBA", (256, 64), FLOOR_BODY[theme] + (255,))
        for k in range(4):
            strip.alpha_composite(fl, (k * 64, 0))
        sheet.paste(strip.convert("RGB"), (x, fy + 22 + 256 + 8))
        dr.text((x, fy + 22 + 256 + 76), f"{theme}_floor.png  (4x tile strip below)", font=_font(11), fill=(170, 172, 188))
    sheet.save(os.path.join(DOCS_DIR, "bg_preview.png"), optimize=True)

    # ---------------- seam sheet (layers tiled 2x across, no floor) ----------------
    sw = 1280 + 16
    row_h = 360 + 22 + 6
    sh = 24 + 5 * row_h + 24 + 22 + 256 + 14
    seam = Image.new("RGB", (sw, sh), (22, 24, 34))
    ds = ImageDraw.Draw(seam)
    ds.text((10, 4), "BLADE ECHO — horizontal tiling check: each layer stack tiled 2x (640px tile; wrap seam at x=640). Floors at 4x below.", font=font, fill=(235, 230, 212))
    for i, theme in enumerate(THEMES):
        y = 24 + i * row_h
        _label(ds, 8, y, f"{theme}: sky+far+mid+near tiled 2x  (seam at x = 8 + 640 = 648)", font)
        im = game_composite(theme, False, True)
        seam.paste(im.convert("RGB"), (8, y + 22))
    fy = 24 + 5 * row_h + 22
    _label(ds, 8, fy, "floors at 4x zoom: bamboo | castle | ice | storm | citadel  (each 256x256, tiles internally)", font)
    for i, theme in enumerate(THEMES):
        fl = Image.open(bg_path(f"{theme}_floor.png")).convert("RGBA")
        x = 8 + i * (256 + 2)
        seam.paste(fl.resize((256, 256), Image.NEAREST).convert("RGB"), (x, fy + 22))
    seam.save(os.path.join(DOCS_DIR, "bg_preview_seams.png"), optimize=True)
    print("  previews: docs/bg_preview.png, docs/bg_preview_seams.png")


def main():
    args = set(sys.argv[1:])
    if "--no-generate" not in args:
        generate_all()
    ok = validate()
    if "--no-preview" not in args:
        build_previews()
    if not ok:
        sys.exit(1)


if __name__ == "__main__":
    main()
