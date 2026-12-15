#!/usr/bin/env python3
"""Procedural pixel-art generator for 刃響 — BLADE ECHO.

Generates every sprite sheet in assets/sprites/ (+ sprites.json), all
backgrounds in assets/bg/, and reviewer contact sheets in docs/.

Usage (from the repository root):
    python tools/generate_assets.py                 # everything
    python tools/generate_assets.py --sprites-only  # sprites + art preview
    python tools/generate_assets.py --bg-only       # backgrounds + bg preview
    python tools/generate_assets.py --only player   # one sheet (dev)

Deterministic; only Pillow, numpy and the standard library are used.
"""
from __future__ import annotations

import argparse
import json
import math
import random
import sys
import time
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
SPRITES_DIR = ROOT / "assets" / "sprites"
BG_DIR = ROOT / "assets" / "bg"
DOCS_DIR = ROOT / "docs"

COLS = 8
INK = (11, 14, 26)
OUTLINE = (10, 12, 22)

# ---------------------------------------------------------------------------
# Small colour / math helpers
# ---------------------------------------------------------------------------


def hx(s: str):
    s = s.lstrip("#")
    return (int(s[0:2], 16), int(s[2:4], 16), int(s[4:6], 16))


def mix(a, b, t):
    if isinstance(a, str):
        a = hx(a)
    if isinstance(b, str):
        b = hx(b)
    return tuple(int(round(a[i] * (1 - t) + b[i] * t)) for i in range(3))


def shade(c, f):
    """f < 0 darkens toward deep indigo, f > 0 lightens toward warm white."""
    if isinstance(c, str):
        c = hx(c)
    if f < 0:
        return tuple(int(round(c[i] * (1 + f))) for i in range(3))
    return tuple(int(round(c[i] + (255 - c[i]) * f)) for i in range(3))


def rgba(c, a=255):
    return (c[0], c[1], c[2], a)


def clamp(v, lo, hi):
    return lo if v < lo else hi if v > hi else v


def lerp(a, b, t):
    return a + (b - a) * t


def lerp_angle(a, b, t):
    d = (b - a) % 360.0
    if d > 180.0:
        d -= 360.0
    return a + d * t


def vec(angle_deg, length=1.0):
    """Limb space: 0 = straight down, +90 = forward (right), +180 = up."""
    r = math.radians(angle_deg)
    return (math.sin(r) * length, math.cos(r) * length)


def add(p, q, s=1.0):
    return (p[0] + q[0] * s, p[1] + q[1] * s)


def rot_pt(p, c, deg):
    r = math.radians(deg)
    x, y = p[0] - c[0], p[1] - c[1]
    return (c[0] + x * math.cos(r) - y * math.sin(r),
            c[1] + x * math.sin(r) + y * math.cos(r))


# ---------------------------------------------------------------------------
# Crisp pixel drawing primitives (no anti-aliasing)
# ---------------------------------------------------------------------------


def col(c, a=255):
    return rgba(c, a) if len(c) == 3 else c


def poly(d, pts, fill):
    d.polygon([(int(round(x)), int(round(y))) for x, y in pts], fill=col(fill))


def ell(d, cx, cy, rx, ry, fill):
    x0, y0 = int(round(cx - rx)), int(round(cy - ry))
    x1, y1 = int(round(cx + rx)), int(round(cy + ry))
    if x1 < x0 or y1 < y0:
        return
    d.ellipse((x0, y0, x1, y1), fill=col(fill))


def rect(d, x0, y0, x1, y1, fill):
    x0, x1 = int(round(x0)), int(round(x1))
    y0, y1 = int(round(y0)), int(round(y1))
    if x1 < x0 or y1 < y0:
        x0, x1 = x1, x0
        y0, y1 = y1, y0
    d.rectangle((x0, y0, x1, y1), fill=col(fill))


def line(d, p0, p1, fill, width=1):
    d.line([(int(round(p0[0])), int(round(p0[1]))),
            (int(round(p1[0])), int(round(p1[1])))], fill=col(fill), width=width)


def capsule(d, p0, p1, w0, w1, fill):
    """Tapered limb segment between two joints with rounded caps."""
    x0, y0 = p0
    x1, y1 = p1
    dx, dy = x1 - x0, y1 - y0
    L = math.hypot(dx, dy)
    if L < 0.01:
        ell(d, x0, y0, max(w0, w1) * 0.5, max(w0, w1) * 0.5, fill)
        return
    nx, ny = -dy / L, dx / L
    a = w0 * 0.5
    b = w1 * 0.5
    poly(d, [(x0 + nx * a, y0 + ny * a), (x1 + nx * b, y1 + ny * b),
             (x1 - nx * b, y1 - ny * b), (x0 - nx * a, y0 - ny * a)], fill)
    ell(d, x0, y0, a, a, fill)
    ell(d, x1, y1, b, b, fill)


def taper_quad(d, x0, y0, x1, y1, w0, w1, fill):
    """Quad along x axis at two stations (used for flat garment shapes)."""
    poly(d, [(x0, y0), (x1, y1), (x1, y1 + w1), (x0, y0 + w0)], fill)


def dot(d, x, y, fill, size=1):
    rect(d, x, y, x + size - 1, y + size - 1, fill)


def dilate_outline(layer: Image.Image, color=OUTLINE, diag=True) -> Image.Image:
    """Add a 1px outline around every opaque region of an RGBA layer."""
    a = np.array(layer)
    alpha = a[..., 3] > 0
    h, w = alpha.shape
    pad = np.pad(alpha, 1, mode="constant", constant_values=False)
    dil = np.zeros_like(alpha)
    if diag:
        for dy in range(3):
            for dx in range(3):
                dil |= pad[dy:dy + h, dx:dx + w]
    else:
        for dy, dx in ((0, 1), (1, 0), (1, 2), (2, 1), (1, 1)):
            dil |= pad[dy:dy + h, dx:dx + w]
    edge = dil & ~alpha
    out = a.copy()
    out[edge, 0] = color[0]
    out[edge, 1] = color[1]
    out[edge, 2] = color[2]
    out[edge, 3] = 255
    return Image.fromarray(out, "RGBA")


def comp(base: Image.Image, layer: Image.Image) -> Image.Image:
    return Image.alpha_composite(base, layer)


def new_layer(w, h):
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    return img, ImageDraw.Draw(img)


# ---------------------------------------------------------------------------
# Effects (slash arcs, sparks, glints, speed lines, dust, aura)
# ---------------------------------------------------------------------------
# FX angles use screen-space degrees: 0 = right, 90 = down, -90 = up.

FX_LAYERED = {}


def _arc_poly(cx, cy, r, a0, a1, thick, steps=20, power=0.65):
    pts_out, pts_in = [], []
    for i in range(steps + 1):
        t = i / steps
        a = math.radians(lerp(a0, a1, t))
        prof = math.sin(math.pi * t) ** power
        ro = r
        ri = r - max(0.6, thick * prof)
        pts_out.append((cx + math.cos(a) * ro, cy + math.sin(a) * ro))
        pts_in.append((cx + math.cos(a) * ri, cy + math.sin(a) * ri))
    return pts_out + pts_in[::-1]


def draw_arc(d, cx, cy, r, a0, a1, w, colors, alpha=255, steps=22, power=0.65):
    """Crescent slash trail. `colors` runs outer -> inner (2 or 3 entries)."""
    cols = colors if isinstance(colors, (list, tuple)) else [colors]
    n = len(cols)
    for k, c in enumerate(cols):
        # outer bright band, then progressively thinner inner bands
        t_out = 1.0 - 0.0
        # each band uses its own radius range so they nest cleanly
        segs = []
        for i in range(steps + 1):
            t = i / steps
            a = math.radians(lerp(a0, a1, t))
            prof = math.sin(math.pi * t) ** power
            ro = r - (k * w / n)
            ri = max(r - w, r - (k + 1) * w / n - prof * w / (n if n > 1 else 1) * 0.55)
            segs.append((math.cos(a), math.sin(a), ro, ri))
        outer = [(cx + cs[0] * cs[2], cy + cs[1] * cs[2]) for cs in segs]
        inner = [(cx + cs[0] * cs[3], cy + cs[1] * cs[3]) for cs in segs[::-1]]
        poly(d, outer + inner, col(c, alpha))


def draw_fx(d, items, ctx):
    """Draw a list of effect dictionaries on an RGBA FX layer."""
    if not items:
        return
    ax, ay = ctx["ax"], ctx["ay"]
    xmin, xmax = 4.0, 2.0 * ax - 5.0
    ymin, ymax = 4.0, ay - 3.0

    def fit_pt(px, py, m=0.0):
        return (clamp(px, xmin + m, xmax - m), clamp(py, ymin + m, ymax - m))

    for fx in items:
        kind = fx.get("kind", "arc")
        ox, oy = fx.get("ox", 0), fx.get("oy", 0)
        al = fx.get("alpha", 255)
        if kind == "arc":
            # Auto-fit the crescent inside the frame and above the ground line.
            r = min(fx["r"], ax - 6.0)
            rcx = clamp(fx.get("cx", 0) + ox, -(ax - 6.0 - r), ax - 6.0 - r)
            rcy = min(fx.get("cy", 0) + oy, -(r + 4.0))
            draw_arc(d, ax + rcx, ay + rcy,
                     r, fx["a0"], fx["a1"], fx.get("w", 7), fx.get("c", ["#ffffff", "#dff4ff", "#7fe7ff"]),
                     al, fx.get("steps", 24), fx.get("power", 0.62))
        elif kind == "ring":
            # Auto-fit the ring inside the frame so a large halo never clips.
            ax_half = ctx["ax"]
            r0, r1 = fx["r0"], fx["r1"]
            r_max = min(ax_half - 6.0, (ay - 8.0) / 2.0)
            if r1 > r_max:
                k = r_max / r1
                r0, r1 = r0 * k, r_max
            rcx = clamp(fx.get("cx", 0), -(ax_half - 6.0 - r1), ax_half - 6.0 - r1)
            rcy = min(fx.get("cy", 0), -(r1 + 4.0))
            cx, cy = ctx["ax"] + rcx, ctx["ay"] + rcy
            for k in range(fx.get("n", 16)):
                a = 2 * math.pi * k / fx.get("n", 16) + fx.get("rot", 0)
                c = fx.get("c", ["#eaf6ff"])
                line(d, (cx + math.cos(a) * r0, cy + math.sin(a) * r0),
                     (cx + math.cos(a) * r1, cy + math.sin(a) * r1),
                     col(c[k % len(c)], al), fx.get("lw", 1))
        elif kind == "spark":
            s = int(fx.get("s", 4))
            cx, cy = fit_pt(ax + fx.get("cx", 0), ay + fx.get("cy", 0), 1)
            c = fx.get("c", "#ffffff")
            c2 = fx.get("c2", c)
            line(d, (cx - s, cy), (cx + s, cy), col(c, al), 1 if s < 4 else 2)
            line(d, (cx, cy - s), (cx, cy + s), col(c, al), 1 if s < 4 else 2)
            if s >= 3:
                q = max(1, s // 2)
                line(d, (cx - q, cy - q), (cx + q, cy + q), col(c2, al), 1)
                line(d, (cx - q, cy + q), (cx + q, cy - q), col(c2, al), 1)
            ell(d, cx, cy, max(1, s // 4), max(1, s // 4), col("#ffffff", al))
        elif kind == "glint":
            s = fx.get("s", 6)
            cx, cy = fit_pt(ax + fx.get("cx", 0), ay + fx.get("cy", 0), s)
            c = fx.get("c", "#ffffff")
            c2 = fx.get("c2", "#8fe7ff")
            poly(d, [(cx, cy - s), (cx + 1, cy - 1), (cx + s, cy), (cx + 1, cy + 1),
                     (cx, cy + s), (cx - 1, cy + 1), (cx - s, cy), (cx - 1, cy - 1)], col(c, al))
            ell(d, cx, cy, max(1, s // 3), max(1, s // 3), col(c2, al))
            ell(d, cx, cy, 1, 1, col("#ffffff", al))
        elif kind == "streak":
            length = fx.get("len", 18)
            x0 = clamp(ax + fx.get("x", 0), xmin + length, xmax)
            y0 = clamp(ay + fx.get("y", 0), ymin + 2, ymax - 2)
            c = fx.get("c", "#bfe9ff")
            line(d, (x0, y0), (x0 - length, y0), col(c, al), fx.get("w", 1))
            if fx.get("w2"):
                line(d, (x0, y0 + fx["w"] + 1), (x0 - length * 0.7, y0 + fx["w"] + 1), col(c, max(60, al - 90)), 1)
        elif kind == "dust":
            bx, by = ax + fx.get("cx", 0), ay + fx.get("cy", 0)
            for (px, py, pr, pc) in fx.get("puffs", []):
                cx = clamp(bx + px, xmin + pr, xmax - pr)
                cy = clamp(by + py, ymin + pr * 0.8, ymax - pr * 0.8)
                ell(d, cx, cy, pr, pr * 0.8, col(pc, al))
        elif kind == "burst":
            r = min(fx.get("r", 14), ax - 6.0)
            cx = ax + clamp(fx.get("cx", 0), -(ax - 6.0 - r), ax - 6.0 - r)
            cy = ay + min(fx.get("cy", 0), -(r + 4.0))
            n = fx.get("n", 8)
            cols = fx.get("c", ["#ffffff", "#8fe7ff"])
            for k in range(n):
                a = 2 * math.pi * k / n + fx.get("rot", 0)
                ra = r if k % 2 == 0 else r * 0.55
                w = 0.16 if k % 2 == 0 else 0.10
                pts = [(cx + math.cos(a) * ra, cy + math.sin(a) * ra),
                       (cx + math.cos(a + w) * ra * 0.32, cy + math.sin(a + w) * ra * 0.32),
                       (cx + math.cos(a - w) * ra * 0.32, cy + math.sin(a - w) * ra * 0.32)]
                poly(d, pts, col(cols[k % len(cols)], al))
            ell(d, cx, cy, 2, 2, col("#ffffff", al))
        elif kind == "petal":
            for (px, py, pc, ps) in fx.get("items", []):
                cx0, cy0 = fit_pt(ax + px, ay + py, ps + 1)
                poly(d, [(cx0, cy0 - ps), (cx0 + ps, cy0), (cx0, cy0 + ps), (cx0 - ps, cy0)], col(pc, al))
        elif kind == "leaf":
            for (px, py, pc, ps, ang) in fx.get("items", []):
                a = math.radians(ang)
                ca, sa = math.cos(a), math.sin(a)
                cx0, cy0 = fit_pt(ax + px, ay + py, ps + 1)
                pts = [(cx0 + ca * ps, cy0 + sa * ps), (cx0 - sa * ps * 0.4, cy0 + ca * ps * 0.4),
                       (cx0 - ca * ps, cy0 - sa * ps), (cx0 + sa * ps * 0.4, cy0 - ca * ps * 0.4)]
                poly(d, pts, col(pc, al))
        elif kind == "bolt":
            # jagged lightning polyline; pts relative to the foot anchor
            pts = fx.get("pts", [])
            c = fx.get("c", "#ffe066")
            w = fx.get("w", 2)
            screen = [fit_pt(ax + x, ay + y, 2) for x, y in pts]
            if len(screen) >= 2:
                d.line([(int(round(x)), int(round(y))) for x, y in screen], fill=col(c, al), width=w, joint="curve")
                if fx.get("core", True):
                    d.line([(int(round(x)), int(round(y))) for x, y in screen], fill=col("#ffffff", al), width=1)
        elif kind == "talisman":
            for (px, py, pc, ang) in fx.get("items", []):
                cx0, cy0 = fit_pt(ax + px, ay + py, 5)
                r = math.radians(ang)
                ca, sa = math.cos(r), math.sin(r)
                w2, h2 = 2, 3
                pts = [(cx0 - ca * w2 + sa * h2, cy0 - sa * w2 - ca * h2),
                       (cx0 + ca * w2 + sa * h2, cy0 + sa * w2 - ca * h2),
                       (cx0 + ca * w2 - sa * h2, cy0 + sa * w2 + ca * h2),
                       (cx0 - ca * w2 - sa * h2, cy0 - sa * w2 + ca * h2)]
                poly(d, pts, col(pc, al))
                line(d, (cx0, cy0 - 2), (cx0, cy0 + 2), col("#d92f45", al), 1)
        elif kind == "flame":
            for (px, py, pc, ps, ph) in fx.get("items", []):
                cx0 = clamp(ax + px, xmin + ps, xmax - ps)
                cy0 = clamp(ay + py, ymin + ph, ymax - 2)
                _flame(d, cx0, cy0, ps, ph, pc, al)
        elif kind == "ice":
            for (px, py, pc, ps, ang) in fx.get("items", []):
                cx0, cy0 = fit_pt(ax + px, ay + py, ps + 1)
                a = math.radians(ang)
                dx, dy = math.cos(a) * ps, math.sin(a) * ps
                nx, ny = -math.sin(a) * ps * 0.30, math.cos(a) * ps * 0.30
                poly(d, [(cx0 + dx, cy0 + dy), (cx0 + nx, cy0 + ny), (cx0 - dx, cy0 - dy), (cx0 - nx, cy0 - ny)],
                     col(pc, al))
                line(d, (cx0 - dx * 0.6, cy0 - dy * 0.6), (cx0 + dx * 0.8, cy0 + dy * 0.8), col("#ffffff", al), 1)


def _flame(d, cx, cy, w, h, c, al=255):
    """Chunky pixel flame with layered colours (c = list of 3 colours or one)."""
    cols = c if isinstance(c, (list, tuple)) else [c]
    outer = cols[0]
    poly(d, [(cx, cy - h), (cx + w * 0.55, cy - h * 0.35), (cx + w * 0.45, cy), (cx, cy + 2),
             (cx - w * 0.45, cy), (cx - w * 0.55, cy - h * 0.4), (cx - w * 0.2, cy - h * 0.55),
             (cx - w * 0.15, cy - h * 0.8)], col(outer, al))
    if len(cols) > 1:
        poly(d, [(cx, cy - h * 0.62), (cx + w * 0.3, cy - h * 0.15), (cx + w * 0.2, cy + 1),
                 (cx - w * 0.2, cy + 1), (cx - w * 0.3, cy - h * 0.15), (cx - w * 0.1, cy - h * 0.35)],
             col(cols[1], al))
    if len(cols) > 2:
        poly(d, [(cx, cy - h * 0.3), (cx + w * 0.12, cy), (cx - w * 0.12, cy)], col(cols[2], al))


# ---------------------------------------------------------------------------
# Cloth / ribbons
# ---------------------------------------------------------------------------


def ribbon_pts(start, angle, seg_len, n, phase, amp, freq=0.9, curve=0.0):
    pts = [start]
    cur = start
    a = angle
    for i in range(n):
        a_i = angle + curve * i + amp * math.sin(phase + i * freq)
        d = vec(a_i, seg_len)
        cur = (cur[0] + d[0], cur[1] + d[1])
        pts.append(cur)
    return pts


def draw_ribbon(d, pts, widths, colors, tip=True):
    n = len(pts) - 1
    for i in range(n):
        w0 = widths[min(i, len(widths) - 1)]
        w1 = widths[min(i + 1, len(widths) - 1)]
        c = colors[i % len(colors)]
        capsule(d, pts[i], pts[i + 1], w0, w1, c)
    if tip:
        p = pts[-1]
        q = pts[-2]
        dx, dy = p[0] - q[0], p[1] - q[1]
        L = math.hypot(dx, dy) or 1
        nx, ny = -dy / L, dx / L
        poly(d, [(p[0] + nx * 2.2, p[1] + ny * 2.2), (p[0] + dx / L * 3.2, p[1] + dy / L * 3.2),
                 (p[0] - nx * 1.5, p[1] - ny * 1.5)], colors[0])


# ---------------------------------------------------------------------------
# Pose + skeleton
# ---------------------------------------------------------------------------

DEFAULT_POSE = dict(
    dx=0.0, dy=0.0, py=None, air=False, lean=4.0, bob=0.0,
    arm_n=(10.0, 40.0), arm_f=(-18.0, 5.0),
    leg_n=(20.0, 6.0), leg_f=(-18.0, -10.0),
    hdx=0.0, hdy=0.0, htilt=0.0, face="normal",
    weapon=50.0, two_hand=False, grip_back=5.0, ik_bend=1,
    wind=0.0, cloth_amp=1.0, cloth_speed=1.0,
    fx=[], wx=0.0, wy=0.0, hide_weapon=False, gourd=False,
    sword_glow=0, dead_drop=False,
)


def P(**kw):
    d = dict(DEFAULT_POSE)
    d.update(kw)
    return d


def dp(p, **kw):
    d = dict(p)
    d.update(kw)
    return d


def knee(thigh, bend):
    return (thigh, thigh - bend)


def ik2(root, target, l1, l2, bend=1):
    dx, dy = target[0] - root[0], target[1] - root[1]
    d = math.hypot(dx, dy)
    dmax = l1 + l2 - 0.02
    dmin = abs(l1 - l2) + 0.02
    dc = clamp(d, dmin, dmax)
    base = math.atan2(dy, dx)
    cosA = clamp((l1 * l1 + dc * dc - l2 * l2) / (2 * l1 * dc), -1, 1)
    A = math.acos(cosA)
    ang = base + bend * A
    elbow = (root[0] + math.cos(ang) * l1, root[1] + math.sin(ang) * l1)
    hand = (root[0] + math.cos(base) * dc, root[1] + math.sin(base) * dc)
    return elbow, hand


def solve_skeleton(spec, pose):
    g = spec["geom"]
    W = spec["frame"]
    ax, ay = spec["anchor"]
    thigh, shin, sole = g["thigh"], g["shin"], g["sole"]
    leg_total = thigh + shin + sole
    # legs relative to pelvis
    def leg_rel(pair, hip_off):
        a1, a2 = pair
        k = add(hip_off, vec(a1, thigh))
        an = add(k, vec(a2, shin))
        return k, an
    hipN_off = (g.get("hip_split", 1.2), 0)
    hipF_off = (-g.get("hip_split", 1.2), 0)
    kN, aN = leg_rel(pose["leg_n"], hipN_off)
    kF, aF = leg_rel(pose["leg_f"], hipF_off)
    if pose.get("py") is not None:
        pelvis_y = ay + pose["py"]
        pelvis_x = ax + pose["dx"]
        air = True
    elif pose.get("air"):
        pelvis_y = ay - leg_total + pose["dy"]
        pelvis_x = ax + pose["dx"]
        air = True
    else:
        max_foot = max(aN[1], aF[1]) + sole
        pelvis_y = ay - max_foot + pose["dy"]
        pelvis_x = ax + pose["dx"]
        air = False
    P0 = (pelvis_x, pelvis_y)
    hipN = add(P0, hipN_off)
    hipF = add(P0, hipF_off)
    kneeN = add(hipN, vec(pose["leg_n"][0], thigh))
    ankleN = add(kneeN, vec(pose["leg_n"][1], shin))
    kneeF = add(hipF, vec(pose["leg_f"][0], thigh))
    ankleF = add(kneeF, vec(pose["leg_f"][1], shin))

    lean = pose["lean"]
    TL = g["torso"] + pose["bob"]
    S = (P0[0] + math.sin(math.radians(lean)) * TL,
         P0[1] - math.cos(math.radians(lean)) * TL)
    # torso frame
    perp = (math.cos(math.radians(lean)), math.sin(math.radians(lean)))  # forward
    up = (math.sin(math.radians(lean)), -math.cos(math.radians(lean)))
    N = add(S, up, g.get("neck", 2.0))
    h_tilt = pose["htilt"] + lean * 0.32
    hup = (math.sin(math.radians(h_tilt)), -math.cos(math.radians(h_tilt)))
    hperp = (math.cos(math.radians(h_tilt)), math.sin(math.radians(h_tilt)))
    hoff = g.get("head_off", 1.5)
    H = (N[0] + hup[0] * (g["head_ry"] * 0.78 + 0.5) + hperp[0] * hoff + pose["hdx"],
         N[1] + hup[1] * (g["head_ry"] * 0.78 + 0.5) + hperp[1] * hoff + pose["hdy"])
    sh_off = g.get("sh_y", 2.0)
    shN = (S[0] + perp[0] * (g["sh_w"] * g.get("sh_near", 0.14)) + 0.5,
           S[1] + perp[1] * (g["sh_w"] * g.get("sh_near", 0.14)) + sh_off)
    shF = (S[0] - perp[0] * (g["sh_w"] * g.get("sh_far", 0.30)),
           S[1] - perp[1] * (g["sh_w"] * g.get("sh_far", 0.30)) + sh_off)
    al1, al2 = g["arm_l1"], g["arm_l2"]
    an_u, an_l = pose["arm_n"]
    elN = add(shN, vec(an_u, al1))
    handN = add(elN, vec(an_l, al2))
    wdir = vec(pose["weapon"])
    wperp = vec(pose["weapon"] - 90)
    grip = (handN[0] + pose["wx"], handN[1] + pose["wy"])
    if pose["two_hand"]:
        target = add(add(grip, wdir, -pose["grip_back"]), wperp, 0.5)
        elF, handF = ik2(shF, target, al1, al2, pose["ik_bend"])
    else:
        af_u, af_l = pose["arm_f"]
        elF = add(shF, vec(af_u, al1))
        handF = add(elF, vec(af_l, al2))
    ctx = dict(ax=ax, ay=ay, ax0=W * 0.5, P=P0, S=S, N=N, H=H, up=up, perp=perp, hup=hup, hperp=hperp,
               hipN=hipN, hipF=hipF, kneeN=kneeN, kneeF=kneeF, ankleN=ankleN, ankleF=ankleF,
               shN=shN, shF=shF, elN=elN, handN=handN, elF=elF, handF=handF,
               grip=grip, wdir=wdir, wperp=wperp, air=air, pose=pose, anchors=(ax, ay),
               g=g)
    ctx["torso_pt"] = lambda u, v=0.0: (P0[0] + (S[0] - P0[0]) * u + perp[0] * v,
                                        P0[1] + (S[1] - P0[1]) * u + perp[1] * v)
    return ctx


# ---------------------------------------------------------------------------
# Generic body drawing
# ---------------------------------------------------------------------------


def draw_leg(d, hip, knee_p, ankle, spec, far=False):
    g = spec["geom"]
    pal = spec["pal"]
    pants = pal.get("pants", SHADE19)
    if far:
        pants = shade(pants, -0.24)
    boot = pal.get("boot", SHADE19)
    if far:
        boot = shade(boot, -0.2)
    w_th = g.get("thigh_w", 6.0)
    w_sh = g.get("shin_w", 5.0)
    capsule(d, hip, knee_p, w_th, w_th * 0.86, pants)
    capsule(d, knee_p, ankle, w_th * 0.84, w_sh, pants)
    # highlight strip on upper thigh (near leg only)
    if not far and g.get("leg_hi", True):
        a = add(hip, (1.2, 0.3))
        b = add(knee_p, (1.0, 0.0))
        line(d, a, b, col(shade(pants, 0.16)), 1)
    # boot / foot
    fl = g.get("foot_len", 5.0)
    fh = g.get("foot_h", 3.0)
    sole = g.get("sole", 2.0)
    by1 = ankle[1] + sole
    by0 = by1 - fh
    x0 = ankle[0] - 2.2
    x1 = ankle[0] + fl
    rect(d, x0, by0, x1, by1, boot)
    if not far:
        rect(d, x0, by0, x1, by0, shade(boot, 0.22))
    # tabi / wrap highlight band at ankle
    if g.get("leg_wrap", False):
        wc = pal.get("wrap", "#d8cfc0")
        if far:
            wc = shade(wc, -0.25)
        rect(d, ankle[0] - w_sh * 0.36, ankle[1] - 1.5, ankle[0] + w_sh * 0.28, ankle[1] + 1, wc)
    # knee guard accent
    if g.get("knee_guard"):
        kg = pal.get("knee", pal.get("armor", "#5b6478"))
        if far:
            kg = shade(kg, -0.24)
        ell(d, knee_p[0], knee_p[1], w_th * 0.42, w_th * 0.36, kg)


def draw_arm(d, sh, el, hand, spec, far=False):
    g = spec["geom"]
    pal = spec["pal"]
    armc = pal.get("arm", pal.get("skin", "#e8b98f"))
    handc = pal.get("hand", pal.get("skin", "#e8b98f"))
    if far:
        armc = shade(armc, -0.22)
        handc = shade(handc, -0.2)
    wu0, wu1, wf0, wf1 = g.get("arm_w", (5.0, 4.4, 4.4, 3.4))
    # robe sleeves can add volume
    capsule(d, sh, el, wu0, wu1, armc)
    capsule(d, el, hand, wf0, wf1, armc)
    w_hand = g.get("hand_r", 2.4)
    ell(d, hand[0], hand[1], w_hand, w_hand, handc)
    if not far and g.get("arm_hi", True):
        line(d, add(sh, (0.6, 0.6)), add(el, (0.4, 0.4)), col(shade(armc, 0.18)), 1)
    # cuff / bracer
    bc = pal.get("bracer")
    if bc:
        if far:
            bc = shade(bc, -0.2)
        t0, t1 = 0.68, 0.96
        p0 = (lerp(el[0], hand[0], t0), lerp(el[1], hand[1], t0))
        p1 = (lerp(el[0], hand[0], t1), lerp(el[1], hand[1], t1))
        capsule(d, p0, p1, wf0, wf1 + 0.4, bc)
        ell(d, hand[0], hand[1], w_hand, w_hand, handc)


def draw_torso(d, ctx, spec):
    g = spec["geom"]
    pal = spec["pal"]
    P0, S, perp = ctx["P"], ctx["S"], ctx["perp"]
    wb, wt = g.get("torso_w_bot", 11.0), g.get("torso_w_top", 15.0)
    # capsule body with shoulder bulk
    pts = []
    n = 6
    import math as _m
    for side in (0, 1):
        for i in range(n + 1):
            t = i / n
            u = t if side == 0 else 1 - t
            w = lerp(wb, wt, u) * 0.5
            px, py = ctx["torso_pt"](u, 0)
            sgn = 1 if side == 0 else -1
            bulge = _m.sin(_m.pi * u) ** 0.7
            pts.append((px + perp[0] * sgn * (w + bulge * g.get("torso_bulge", 0.0)),
                        py + perp[1] * sgn * (w + bulge * g.get("torso_bulge", 0.0))))
    poly(d, pts, pal["torso"])
    # shoulder round cap
    ell(d, S[0], S[1] + 1.2, wt * 0.5, 4.8, pal["torso"])
    ell(d, S[0], S[1] + 1.0, wt * 0.42, 3.4, pal.get("torso_hi", shade(pal["torso"], 0.10)))


def draw_head_base(d, ctx, spec):
    g = spec["geom"]
    pal = spec["pal"]
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    rx, ry = g["head_rx"], g["head_ry"]
    # neck
    neck_c = pal.get("neck", pal.get("skin", "#e8b98f"))
    capsule(d, add(ctx["N"], ctx["up"], -1.5), add(H, hup, -ry * 0.55), g.get("neck_w", 4.6), g.get("neck_w", 4.6) - 0.6, neck_c)
    # head
    ell(d, H[0], H[1], rx, ry, pal.get("skin", "#e8b98f"))
    # cheek / jaw shading toward the back
    ell(d, H[0] - rx * 0.25, H[1] + ry * 0.25, rx * 0.68, ry * 0.62, pal.get("skin", "#e8b98f"))
    # light under eye
    ell(d, H[0] + rx * 0.30, H[1] + ry * 0.18, rx * 0.45, ry * 0.36, pal.get("skin_hi", shade(pal.get("skin", "#e8b98f"), 0.18)))
    face = ctx["pose"].get("face", "normal")
    if g.get("face", True):
        ex = H[0] + hperp[0] * (rx * 0.46) + hup[0] * (ry * 0.02) - 0.5
        ey = H[1] + hperp[1] * (rx * 0.46) + hup[1] * (ry * 0.02)
        eyec = pal.get("eye", "#1a1b2e")
        if face in ("normal", "angry", "hurt"):
            # eye 2x2 chunky
            rect(d, ex, ey, ex + 1, ey + 1, eyec)
            if pal.get("eye_glow"):
                dot(d, ex + 1, ey, pal["eye_glow"], 2)
            else:
                dot(d, ex + 1, ey, shade(pal.get("skin_hi", "#fff1dc"), 0.5), 1)
            if face == "angry" or g.get("fierce"):
                line(d, (ex - 1, ey - 2), (ex + 2, ey - 1), col(eyec), 1)
            elif pal.get("brow", True):
                line(d, (ex - 1, ey - 2), (ex + 2, ey - 2), col(shade(pal.get("hair", "#22222f"), 0.0)), 1)
        elif face == "closed":
            line(d, (ex - 1, ey + 1), (ex + 2, ey + 1), col(eyec), 1)
            line(d, (ex, ey), (ex + 1, ey), col(eyec), 1)
        elif face == "dead":
            line(d, (ex - 1, ey - 1), (ex + 2, ey + 1), col(eyec), 1)
            line(d, (ex - 1, ey + 1), (ex + 1, ey - 1), col(eyec), 1)
        # brow
        if g.get("fierce") or face == "angry":
            line(d, (ex - 2, ey - 2), (ex + 3, ey - 1), col(pal.get("brow_c", eyec)), 1)
        # mouth
        mc = pal.get("mouth", "#7a3b42")
        mx = H[0] + hperp[0] * (rx * 0.42) + hup[0] * (-ry * 0.55)
        my = H[1] + hperp[1] * (rx * 0.42) + hup[1] * (-ry * 0.55)
        if face == "hurt":
            rect(d, mx - 1, my - 1, mx + 1, my + 1, mc)
        elif face == "angry":
            line(d, (mx - 1, my + 1), (mx + 2, my + 1), col(mc), 1)
        elif face != "dead":
            line(d, (mx - 1, my), (mx + 1, my), col(mc), 1)
        # nose hint
        dot(d, H[0] + hperp[0] * (rx * 0.86) + 0.5, H[1] + hperp[1] * (rx * 0.86) + 1, shade(pal.get("skin", "#e8b98f"), -0.18), 1)


def draw_scarf_basic(d, ctx, spec, color_key="scarf"):
    pal = spec["pal"]
    pose = ctx["pose"]
    P0 = ctx["P"]
    # anchor at back of neck
    start = add(add(ctx["N"], ctx["perp"], -3.5), ctx["up"], -1.0)
    phase = ctx["phase"]
    wind = pose.get("wind", 0.0)
    amp = spec.get("scarf_amp", 5.0) * pose.get("cloth_amp", 1.0)
    n = spec.get("scarf_n", 5)
    seg = spec.get("scarf_seg", 4.4)
    # main longer tail
    base_a = -103.0 + wind
    pts = ribbon_pts(start, base_a, seg, n, phase, amp, 1.05, curve=0.05 * wind)
    widths = spec.get("scarf_w", [5.0, 5.2, 4.8, 4.2, 3.4, 2.0])
    c0 = pal.get(color_key, "#d92f45")
    draw_ribbon(d, pts, widths, [c0, shade(c0, -0.16), c0, shade(c0, -0.28), c0, shade(c0, 0.15)])
    # inner highlight stripe
    for i in range(1, min(3, len(pts) - 1)):
        a = add(pts[i], (0.0, -1.2))
        b = add(pts[i + 1], (0.0, -1.2))
        line(d, a, b, shade(c0, 0.28), 1)
    # second shorter tail
    pts2 = ribbon_pts(add(start, (0.0, 2.0)), base_a + 6.0, seg * 0.84, max(3, n - 1), phase + 1.5, amp * 0.8, 1.0, curve=0.05 * wind)
    c1 = shade(c0, -0.20)
    draw_ribbon(d, pts2, widths[:max(3, n)], [c1, shade(c1, -0.16), c1, shade(c0, 0.1)])
    # knot at neck
    ell(d, start[0], start[1], 2.6, 2.4, c0)
    dot(d, start[0] - 1, start[1] - 1, shade(c0, 0.25), 1)


def draw_cape(d, ctx, spec, start_off=3.0, n=6, seg=6.5, widths=(12, 13, 12, 11, 9, 6, 3),
              color_key="cape", base_extra=0.0, taper_y=0.0):
    pal = spec["pal"]
    pose = ctx["pose"]
    c0 = pal.get(color_key, "#26243d")
    start = add(add(ctx["S"], ctx["perp"], -start_off), ctx["up"], 3.0)
    phase = ctx["phase"]
    wind = pose.get("wind", 0.0) * 0.7
    amp = spec.get("cape_amp", 4.0) * pose.get("cloth_amp", 1.0)
    pts = ribbon_pts(start, -101.0 + wind + base_extra, seg, n, phase * 0.8, amp, 0.8, curve=-0.10)
    # outside
    draw_ribbon(d, pts, list(widths), [c0, shade(c0, -0.14), c0, shade(c0, -0.22), c0, shade(c0, -0.10), c0])
    # inner lining stripe near torso
    c_in = pal.get("cape_inner", shade(c0, 0.16))
    for i in range(0, min(3, n)):
        p0 = add(pts[i], (0, widths[min(i, len(widths) - 1)] * 0.18))
        p1 = add(pts[i + 1], (0, widths[min(i + 1, len(widths) - 1)] * 0.18))
        capsule(d, p0, p1, widths[min(i, len(widths) - 1)] * 0.34, widths[min(i + 1, len(widths) - 1)] * 0.32, c_in)
    return pts


SHADE19 = (20, 22, 38)


def render_character(spec, pose, phase=0.0, frame=None):
    """Render one frame RGBA image for a character spec + pose."""
    W = H = spec["frame"]
    ctx = solve_skeleton(spec, pose)
    ctx["phase"] = phase
    ctx["spec"] = spec
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))

    # back FX (auras / speed lines behind body)
    back_fx = [f for f in pose.get("fx", []) if f.get("z", "front") == "back"]
    if back_fx:
        fl, fd = new_layer(W, H)
        draw_fx(fd, back_fx, ctx)
        img = comp(img, fl)

    body, bd = new_layer(W, H)
    spec["back"](bd, ctx)
    if spec.get("legs", True):
        draw_leg(bd, ctx["hipF"], ctx["kneeF"], ctx["ankleF"], spec, far=True)
        draw_leg(bd, ctx["hipN"], ctx["kneeN"], ctx["ankleN"], spec, far=False)
    draw_arm(bd, ctx["shF"], ctx["elF"], ctx["handF"], spec, far=True)
    draw_torso(bd, ctx, spec)
    spec["outfit"](bd, ctx)
    draw_head_base(bd, ctx, spec)
    spec["head"](bd, ctx)
    draw_arm(bd, ctx["shN"], ctx["elN"], ctx["handN"], spec, far=False)
    spec["front"](bd, ctx)
    # subtle silhouette separating line at the front (adds volume)
    img = comp(img, dilate_outline(body, spec.get("outline", OUTLINE)))

    if not pose.get("hide_weapon", False):
        wl, wd = new_layer(W, H)
        spec["weapon"](wd, ctx)
        img = comp(img, dilate_outline(wl, spec.get("woutline", OUTLINE)))

    front_fx = [f for f in pose.get("fx", []) if f.get("z", "front") != "back"]
    if front_fx:
        fl, fd = new_layer(W, H)
        draw_fx(fd, front_fx, ctx)
        img = comp(img, fl)
    return img


# ---------------------------------------------------------------------------
# Weapons
# ---------------------------------------------------------------------------


def draw_katana(d, grip, wdir, length, pal, curve=3.0, wide=3.0, glow=False, handle_len=8.0,
                blade_key="blade", edge_key="edge", guard_key="gold", wrap_key="handle",
                glow_key="spirit", glint=False, extra_blade=0.0):
    """Curved katana pointing along wdir from grip. Curve bows toward wperp."""
    wperp = (wdir[1], -wdir[0])  # 90deg rotated (forward side of blade)
    # handle
    p0 = add(grip, wdir, -handle_len)
    capsule(d, p0, grip, 3.0, 3.2, pal.get(wrap_key, "#2b2440"))
    # wrap diamonds
    for k in range(3):
        t = 0.2 + 0.22 * k
        q = add(p0, wdir, handle_len * t)
        dot(d, q[0] - 0.5, q[1] - 0.5, pal.get(guard_key, "#f2d28a"), 1)
        dot(d, q[0] + 1.0, q[1] + 0.5, shade(pal.get("scarf", "#d92f45"), -0.15), 1)
    # guard (tsuba)
    g0 = add(add(grip, wdir, 0.5), wperp, 2.6)
    g1 = add(add(grip, wdir, 0.5), wperp, -2.6)
    capsule(d, g0, g1, 2.2, 2.2, pal.get(guard_key, "#f2d28a"))
    dot(d, grip[0] + wdir[0] * 0.5, grip[1] + wdir[1] * 0.5, shade(pal.get(guard_key, "#f2d28a"), -0.35), 1)
    # blade: two edge curves with bow
    nb = 7
    left, right, mid = [], [], []
    for i in range(nb + 1):
        t = i / nb
        bow = math.sin(math.pi * t) * curve
        center = add(add(grip, wdir, 1.5 + (length + extra_blade) * t), wperp, bow)
        w = wide * (1.0 - 0.25 * t) * (1.0 if i < nb else 0.35)
        left.append(add(center, wperp, -w * 0.5))
        right.append(add(center, wperp, w * 0.5))
        mid.append(center)
    blade_c = pal.get(blade_key, "#e6f2ff")
    edge_c = pal.get(edge_key, "#ffffff")
    shade_c = pal.get("blade_sh", "#9db8d2")
    poly(d, left + right[::-1], shade_c)
    # bright upper/back portion and sharp edge on forward side
    poly(d, mid + right[::-1], blade_c)
    line(d, mid[0], mid[-1], col(shade_c), 1) if False else None
    # edge highlight
    for i in range(nb):
        line(d, right[i], right[i + 1], col(edge_c), 1)
    # tip
    poly(d, [left[-1], mid[-1], right[-1]], col(edge_c))
    if glow:
        gg = pal.get(glow_key, "#8fe7ff")
        for i in range(2, nb + 1):
            line(d, add(left[i], wperp, -1), add(right[i], wperp, 2), col(mix(gg, (255, 255, 255), 0.3), 150), 1)
    if glint:
        gc = pal.get(glow_key, "#8fe7ff")
        p = add(add(grip, wdir, 1.5 + length * 0.78), wperp, math.sin(math.pi * 0.78) * curve)
        _glint_shape(d, p[0], p[1], 5, edge_c, gc)
    return (grip[0] + wdir[0] * (1.5 + length + extra_blade) + wperp[0] * 0,
            grip[1] + wdir[1] * (1.5 + length + extra_blade))


def _glint_shape(d, cx, cy, s, c="#ffffff", c2="#8fe7ff"):
    poly(d, [(cx, cy - s), (cx + 1, cy - 1), (cx + s, cy), (cx + 1, cy + 1),
             (cx, cy + s), (cx - 1, cy + 1), (cx - s, cy), (cx - 1, cy - 1)], c)
    ell(d, cx, cy, max(1, s // 3), max(1, s // 3), c2)
    ell(d, cx, cy, 1, 1, "#ffffff")


def draw_staff(d, grip, wdir, length, pal, top="ring", shaft_key="shaft", back_len=14.0):
    wperp = (wdir[1], -wdir[0])
    shaft = pal.get(shaft_key, "#6b4a35")
    shaft_hi = shade(shaft, 0.25)
    p0 = add(grip, wdir, -back_len)
    p1 = add(grip, wdir, length)
    capsule(d, p0, grip, 3.0, 3.2, shaft)
    capsule(d, grip, p1, 3.2, 2.8, shaft)
    # highlight line
    line(d, add(p0, wperp, 0.6), add(p1, wperp, 0.6), col(shaft_hi), 1)
    # bindings
    for t in (-0.55, -0.2, 0.25):
        q = add(grip, wdir, (length + back_len) * t if t > 0 else back_len * t * 1.4)
        capsule(d, add(q, wperp, 2.0), add(q, wperp, -2.0), 1.8, 1.8, pal.get("gold", "#f2d28a"))
    if top == "ring":
        c = pal.get("gold", "#d9b56a")
        cx, cy = add(p1, wdir, 4.5)
        # main ring (outline only so it stays hollow), finial and two small jingle rings
        bbox = (int(round(cx - 5.5)), int(round(cy - 5.5)), int(round(cx + 5.5)), int(round(cy + 5.5)))
        d.ellipse(bbox, outline=col(c), width=2)
        d.arc((bbox[0] + 1, bbox[1] + 1, bbox[2] - 1, bbox[3] - 1), 200, 320, fill=col(shade(c, 0.4)), width=1)
        for sgn in (-1, 1):
            sx, sy = add((cx, cy), wperp, sgn * 2.8)
            sy = sy + 4.0
            sb = (int(round(sx - 2.2)), int(round(sy - 2.2)), int(round(sx + 2.2)), int(round(sy + 2.2)))
            d.ellipse(sb, outline=col(shade(c, -0.15) if sgn < 0 else c), width=1)
            line(d, (sx, sy - 2), (sx, cy + 3.5), col(shade(c, -0.2)), 1)
        ell(d, cx, add(p1, wdir, 1.0)[1], 2.2, 2.2, c)
        return
    elif top == "blade":
        # spear / naginata tip
        tip = add(p1, wdir, 13.0)
        b0 = add(add(p1, wdir, 1.0), wperp, 2.8)
        b1 = add(add(p1, wdir, 1.0), wperp, -2.8)
        steel = pal.get("blade", "#dbe8f4")
        poly(d, [b0, tip, b1, add(p1, wdir, 5.0)], steel)
        line(d, add(p1, wdir, 2.0), add(tip, wdir, -2.0), col(pal.get("edge", "#ffffff")), 1)
        # tassel
        tc = pal.get("scarf", "#d92f45")
        t0 = add(p1, wdir, -1.0)
        for k, off in enumerate((-2, 0, 2)):
            t1 = (t0[0] - 4 + off * 0.4, t0[1] + 5 + abs(off) * 0.4)
            capsule(d, t0, t1, 2.0, 1.2, tc if k != 1 else shade(tc, -0.2))
    elif top == "kanabo":
        # iron club head with studs
        c0 = add(p1, wdir, -length * 0.45)
        c1 = add(p1, wdir, 1.0)
        capsule(d, c0, c1, 7.0, 9.0, pal.get("club", "#3a3a4a"))
        # studs
        steel = pal.get("stud", "#98a2b8")
        for i in range(4):
            q = add(c0, wdir, (length * 0.45 + 2) * (i + 0.5) / 4)
            for sgn in (-1, 1):
                p = add(q, wperp, sgn * (3.2 + 0.45 * i))
                dot(d, p[0] - 0.5, p[1] - 0.5, steel, 2)
                dot(d, p[0], p[1], shade(steel, 0.35) if i % 2 == 0 else pal.get("ember", "#ff8a4c"), 1)


def draw_bow(d, grip, pal, draw_amt=0.0, arrow=True, angle=0.0, arrow_glow=None, length=24.0):
    """Vertical-ish yew bow in screen space, rotated by `angle` around grip."""
    wood = pal.get("bow", "#8a5a3c")
    wood_d = shade(wood, -0.25)
    gripc = pal.get("bow_grip", "#3a2a30")
    pts = []
    n = 10
    for i in range(n + 1):
        t = i / n
        # bow curves right (away from archer facing right) at tips, belly left of grip
        yy = lerp(-length, length, t)
        xx = math.sin(math.pi * t) * 3.0 - 5.5 + draw_amt * 2.0
        pts.append(rot_pt((grip[0] + xx, grip[1] + yy), grip, angle))
    for i in range(n):
        w0 = 3.2 if 2 <= i <= n - 2 else 2.2
        capsule(d, pts[i], pts[i + 1], w0, w0, wood)
    # grip wrap
    mid = pts[n // 2]
    capsule(d, add(mid, (0, -3)), add(mid, (0, 3)), 3.6, 3.6, gripc)
    # string
    top, bot = pts[0], pts[-1]
    pull = rot_pt((grip[0] - 4.0 + draw_amt * 11.0, grip[1]), grip, angle)
    sc = pal.get("string", "#e8e2d4")
    line(d, top, pull, col(sc), 1)
    line(d, pull, bot, col(sc), 1)
    # highlight on bow belly
    for i in range(2, n - 2, 2):
        line(d, add(pts[i], (0.6, -0.5)), add(pts[i + 1], (0.6, -0.5)), col(shade(wood, 0.28)), 1)
    if arrow:
        tip_pt = rot_pt((grip[0] + 4.5, grip[1]), grip, angle)
        tail_pt = pull
        shaftc = pal.get("arrow", "#d9c7a3")
        line(d, tail_pt, tip_pt, col(shaftc), 2)
        # head
        hp = add(tip_pt, (4.0, 0))
        poly(d, [add(tip_pt, (0, -2.2)), hp, add(tip_pt, (0, 2.2))], pal.get("arrow_head", "#c9d4e2"))
        # fletching
        line(d, add(tail_pt, (2, -2)), add(tail_pt, (0, -3)), col(arrow_glow or "#e23b4e"), 1)
        line(d, add(tail_pt, (2, 2)), add(tail_pt, (0, 3)), col(arrow_glow or "#e23b4e"), 1)


def draw_kanabo(d, grip, wdir, length, pal, back_len=8.0, head_start=0.42, studs=5, glow=None):
    wperp = (wdir[1], -wdir[0])
    wood = pal.get("club", "#3b3442")
    wood_hi = shade(wood, 0.22)
    p0 = add(grip, wdir, -back_len)
    p1 = add(grip, wdir, length)
    hs = add(grip, wdir, length * head_start)
    # shaft + taper into massive head
    capsule(d, p0, hs, 4.2, 9.0, wood)
    # iron bands on handle
    for t in (-0.4, 0.1, 0.55):
        q = add(grip, wdir, lerp(-back_len, length * head_start, (t + 0.4) / 0.95))
        capsule(d, add(q, wperp, 5.2), add(q, wperp, -5.2), 2.4, 2.4, pal.get("iron", "#5a5f72"))
    # head body
    head_w = 15.0
    capsule(d, hs, p1, 11.0, head_w, wood)
    # top cap plate
    cap0 = add(p1, wdir, -2.0)
    capsule(d, add(cap0, wperp, 6.5), add(cap0, wperp, -6.5), 3.2, 3.2, pal.get("iron", "#6b7085"))
    # stud rows
    stud_c = pal.get("stud", "#c8d0e0")
    for i in range(studs):
        t = (i + 0.5) / studs
        q = add(hs, wdir, (length - length * head_start) * t)
        ww = lerp(5.5, 7.6, t)
        for sgn in (-1, 1):
            p = add(q, wperp, sgn * (ww + 1.2))
            rect(d, p[0] - 1, p[1] - 1, p[0] + 1, p[1] + 1, stud_c if sgn > 0 else shade(stud_c, -0.3))
            dot(d, p[0] + (sgn > 0) * 0.5, p[1] - 1, stud_c, 1)
        # center ridge
        p = add(q, wperp, 0)
        dot(d, p[0], p[1], wood_hi, 1)
    if glow:
        for i in range(studs):
            t = (i + 0.5) / studs
            q = add(hs, wdir, (length - length * head_start) * t)
            for sgn in (-1, 1):
                p = add(q, wperp, sgn * (lerp(5.5, 7.6, t) + 1.2))
                dot(d, p[0], p[1], glow, 1)
    # highlight streak along head
    line(d, add(hs, wperp, 3.5), add(p1, wperp, 5.5), col(wood_hi), 1)
    return p1


# ---------------------------------------------------------------------------
# CHARACTER SPECS
# ---------------------------------------------------------------------------

SPECS = {}


def register(spec):
    SPECS[spec["key"]] = spec
    return spec


def base_geom(**kw):
    g = dict(
        thigh=11.0, shin=11.0, sole=2.0, torso=19.0, neck=2.0,
        arm_l1=8.0, arm_l2=8.0, arm_w=(5.0, 4.4, 4.4, 3.4), hand_r=2.3,
        hip_split=1.4, sh_w=13.0, sh_near=0.14, sh_far=0.30, sh_y=2.0,
        torso_w_bot=11.0, torso_w_top=15.0, torso_bulge=0.0,
        thigh_w=6.0, shin_w=5.0, head_rx=7.0, head_ry=7.0, head_off=1.5,
        foot_len=5.0, foot_h=3.0, neck_w=4.6,
    )
    g.update(kw)
    return g


# ============================ PLAYER 「朔」 ================================

PLAYER_PAL = dict(
    skin="#f2c9a0", skin_hi="#ffe2c0", hair="#1b1c2e", hair_hi="#3d4266",
    torso="#f2ead7", torso_hi="#fffaf0", haori_sh="#c7beae", haori_deep="#8e8993",
    pants="#252d55", arm="#f2ead7", hand="#f2c9a0", bracer="#2c335e",
    boot="#1c1f36", scarf="#e0334a", handle="#2b2440", gold="#f2d28a",
    blade="#e9f4ff", edge="#ffffff", blade_sh="#a9c2dc", spirit="#8fe7ff",
    eye="#1a1b2e", mouth="#7a3b42",
)


def player_outfit(d, ctx):
    pal = PLAYER_PAL
    tp = ctx["torso_pt"]
    perp = ctx["perp"]
    # ivory haori with dark indigo inner kimono visible as a V-lapel
    # crossing collar bands (ivory outer lapels) from shoulders to waist
    for sgn, c in ((1, "#ffffff"), (-1, "#d8cfbd")):
        a = tp(0.92, -4.2 * sgn - 1.0)
        b = tp(0.56, -0.4 * sgn)
        c2 = tp(0.10, 1.0 * sgn)
        capsule(d, a, b, 3.2, 2.8, c)
        capsule(d, b, c2, 2.8, 2.4, c)
    # indigo V-neck showing under lapels
    poly(d, [tp(0.95, 0.2), tp(0.80, 3.0), tp(0.55, 0.0), tp(0.80, -1.2)], pal["pants"])
    # gold obi sash
    capsule(d, tp(0.24, -5.6), tp(0.24, 5.6), 3.4, 3.4, pal["gold"])
    capsule(d, tp(0.30, -5.4), tp(0.30, 5.4), 1.2, 1.2, shade(pal["gold"], 0.32))
    # crimson cord over sash
    capsule(d, tp(0.19, -5.2), tp(0.19, 5.2), 1.4, 1.4, pal["scarf"])
    # dark hem trim
    capsule(d, tp(0.05, -5.4), tp(0.05, 5.4), 2.0, 2.0, pal["haori_sh"])
    # haori skirt tail flowing behind the hip
    pose = ctx["pose"]
    ph = ctx["phase"]
    base_a = -140.0 + pose.get("wind", 0.0) * 0.8
    pts = ribbon_pts(ctx["torso_pt"](0.16, -4.5), base_a, 4.2, 3, ph * 0.8 + 0.6, 2.2, 0.9, curve=0.04)
    draw_ribbon(d, pts, [7.0, 6.5, 5.5, 4.0], [pal["haori_sh"], pal["torso"], pal["haori_deep"]])
    # gold shoulder crest (small diamond on upper sleeve area)
    q = tp(0.82, 3.0)
    dot(d, q[0], q[1], pal["gold"], 2)


def player_back(d, ctx):
    draw_scarf_basic(d, ctx, SPECS["player"])
    # short black hair tail
    H, hup = ctx["H"], ctx["hup"]
    phase = ctx["phase"]
    pose = ctx["pose"]
    pal = PLAYER_PAL
    start = (H[0] - 5.0, H[1] - 2.0)
    pts = ribbon_pts(start, -120.0 + pose.get("wind", 0.0) * 0.5 + pose.get("htilt", 0), 3.4, 3, phase + 0.8, 3.0, 1.0, curve=0.1)
    draw_ribbon(d, pts, [4.6, 4.4, 3.6, 1.8], [pal["hair"], pal["hair"], shade(pal["hair"], 0.12)])
    # tiny hair tie
    ell(d, start[0], start[1], 2.2, 2.2, pal["scarf"])


def player_head(d, ctx):
    pal = PLAYER_PAL
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    rx, ry = ctx["g"]["head_rx"], ctx["g"]["head_ry"]

    def hp(u, v):
        return (H[0] + hperp[0] * u + hup[0] * v, H[1] + hperp[1] * u + hup[1] * v)

    # hair mass: top and back of head
    ell(d, *hp(-1.2, 1.6), rx * 0.98, ry * 0.92, pal["hair"])
    ell(d, *hp(-3.8, 0.2), rx * 0.55, ry * 0.85, pal["hair"])
    # face cutout (so hair frames forehead)
    ell(d, *hp(1.4, -0.8), rx * 0.80, ry * 0.74, pal["skin"])
    ell(d, *hp(3.0, -1.2), rx * 0.50, ry * 0.42, pal["skin_hi"])
    # bangs
    poly(d, [hp(-4.2, 4.8), hp(3.6, 6.4), hp(4.8, 3.6), hp(2.2, 2.8), hp(1.0, 4.2), hp(-0.6, 2.2), hp(-2.2, 3.2), hp(-4.6, 1.0)], pal["hair"])
    # hair highlight
    line(d, hp(-2.6, 5.8), hp(1.8, 6.4), col(pal["hair_hi"]), 1)
    dot(d, *hp(-3.4, 4.2), pal["hair_hi"], 1)
    # sideburn
    poly(d, [hp(-1.0, 1.8), hp(0.6, 2.4), hp(0.2, -1.8), hp(-1.6, -0.6)], pal["hair"])
    # eye (re-drawn after face cutout): determined look
    face = ctx["pose"].get("face", "normal")
    ex, ey = hp(3.4, -0.2)
    if face == "closed":
        line(d, (ex - 1, ey + 1), (ex + 2, ey + 1), col(pal["eye"]), 1)
    elif face == "hurt":
        line(d, (ex - 1, ey - 1), (ex + 1, ey + 1), col(pal["eye"]), 1)
        line(d, (ex - 1, ey + 1), (ex + 1, ey - 1), col(pal["eye"]), 1)
    elif face == "dead":
        line(d, (ex - 1, ey - 1), (ex + 2, ey + 1), col(pal["eye"]), 1)
        line(d, (ex - 1, ey + 1), (ex + 1, ey - 1), col(pal["eye"]), 1)
    else:
        rect(d, ex - 1, ey, ex + 1, ey + 2, pal["eye"])
        dot(d, ex, ey, "#dfe9ff", 1)
        dot(d, ex + 1, ey + 1, pal["spirit"], 1)
        # brow
        line(d, (ex - 2, ey - 2), (ex + 2, ey - 2), col(pal["hair"]), 1)
        line(d, (ex + 2, ey - 2), (ex + 3, ey - 1), col(pal["hair"]), 1)
        # mouth
        mx, my = hp(4.4, -3.4)
        if face == "angry":
            line(d, (mx - 1, my + 1), (mx + 1, my + 1), col(pal["mouth"]), 1)
        else:
            line(d, (mx - 1, my), (mx + 1, my), col(pal["mouth"]), 1)
    # small hair tie ribbon sticking out
    ell(d, *hp(-5.6, 1.6), 2.0, 2.0, pal["scarf"])


def player_front(d, ctx):
    pose = ctx["pose"]
    pal = PLAYER_PAL
    # gourd for heal animation
    if pose.get("gourd"):
        h = ctx["handF"]
        ell(d, h[0], h[1] - 1, 3.2, 2.8, "#c98a4a")
        ell(d, h[0] + 0.4, h[1] - 2, 2.0, 1.6, "#e3ae6c")
        rect(d, h[0] - 1, h[1] - 5, h[0] + 1, h[1] - 3, "#7a4a30")
        dot(d, h[0] - 1, h[1] - 1, "#7fcf78", 1)
        dot(d, h[0] + 1, h[1] - 1, "#7fcf78", 1)
    # scabbard across the back at the hip (dark lacquer with gold tip)
    P0, perp, up = ctx["P"], ctx["perp"], ctx["up"]
    s0 = add(add(P0, perp, -3.0), up, 4.0)
    s1 = add(add(P0, perp, -30.0), up, 8.0 + 1.0 * pose.get("wind", 0.0) * 0.1)
    if not pose.get("dead_drop"):
        capsule(d, s0, s1, 3.2, 2.4, "#2a2440")
        line(d, add(s0, up, 0.8), add(s1, up, 0.6), col("#5a4f86"), 1)
        capsule(d, add(s1, perp, 1.2), add(s1, perp, -1.2), 2.8, 2.8, pal["gold"])
        capsule(d, add(s0, perp, 1.2), add(s0, perp, -1.2), 2.8, 2.8, pal["gold"])


def player_weapon(d, ctx):
    pose = ctx["pose"]
    draw_katana(d, ctx["grip"], ctx["wdir"], 29.0, PLAYER_PAL, curve=2.4, wide=3.2,
                glow=pose.get("sword_glow", 0) >= 1, glint=pose.get("sword_glow", 0) >= 2)


# --- Player animation poses -------------------------------------------------

def player_anims():
    S = "player"
    A = {}

    # ---- idle (6 frames, sway) ----
    base = P(lean=4, leg_n=(24, 8), leg_f=(-18, -10), arm_n=(16, 52), arm_f=(-22, 2), weapon=58)
    frames = []
    for i in range(6):
        s = math.sin(2 * math.pi * i / 6)
        s2 = math.sin(2 * math.pi * i / 6 - 0.8)
        frames.append(dp(base, bob=round(s * 0.8),
                         lean=4 + 0.9 * s, arm_n=(16 + 1.5 * s, 52 + 2.5 * s),
                         arm_f=(-22 - 1.5 * s, 2 + 2 * s), weapon=58 + 2.0 * s,
                         hdy=round(0.4 * s2), wind=1.5 * s2, htilt=-1 + 0.8 * s))
    A["idle"] = dict(frames=frames, fps=7, loop=True)

    # ---- run (8 frames) ----
    n_th = [42, 22, -8, -30, -38, -5, 30, 48]
    n_bd = [20, 10, 12, 25, 78, 82, 62, 32]
    f_th = [n_th[(i + 4) % 8] for i in range(8)]
    f_bd = [n_bd[(i + 4) % 8] for i in range(8)]
    frames = []
    for i in range(8):
        s = math.sin(2 * math.pi * i / 8)
        arm_sw = 48 * math.sin(2 * math.pi * (i + 2) / 8)
        frames.append(P(
            dx=2 + round(1.2 * s), lean=16 + 1.5 * s, leg_n=knee(n_th[i], n_bd[i]), leg_f=knee(f_th[i], f_bd[i]),
            arm_n=(-26 - 8 * s, -46 - 8 * s), arm_f=(arm_sw, arm_sw + 38),
            weapon=-36 - 6 * s, wind=26 + 5 * s, htilt=-4, two_hand=False,
            fx=[dict(kind="streak", z="back", x=-12 - 5 * (i % 3), y=22 + (i * 5) % 14, len=13 + (i % 4) * 3,
                     c="#9fb7d8", alpha=120, w=1)] if i in (1, 3, 5, 7) else [],
            cloth_amp=1.5,
        ))
    A["run"] = dict(frames=frames, fps=13, loop=True)

    # ---- jump (2) ----
    A["jump"] = dict(frames=[
        P(air=True, dy=-13, dx=-7, lean=8, leg_n=knee(46, 72), leg_f=knee(-8, 62), arm_n=(72, 108), arm_f=(-40, -10),
          weapon=88, wind=18, htilt=-4, face="normal",
          fx=[dict(kind="streak", z="back", x=-8, y=34, len=14, c="#a9c8e8", alpha=150), dict(kind="streak", z="back", x=-12, y=44, len=10, c="#a9c8e8", alpha=110)]),
        P(air=True, dy=-18, dx=-7, lean=10, leg_n=knee(36, 80), leg_f=knee(4, 86), arm_n=(76, 110), arm_f=(-30, 4),
          weapon=90, wind=22, htilt=-4,
          fx=[dict(kind="streak", z="back", x=-10, y=38, len=16, c="#bfe0ff", alpha=130)]),
    ], fps=8, loop=False)

    # ---- fall (2) ----
    A["fall"] = dict(frames=[
        P(air=True, dy=-11, dx=-1, lean=2, leg_n=knee(34, 30), leg_f=knee(-24, 28), arm_n=(48, 82), arm_f=(-64, -56),
          weapon=62, wind=32, htilt=2, cloth_amp=1.4,
          fx=[dict(kind="streak", z="back", x=2, y=22, len=16, c="#bfe0ff", alpha=120)]),
        P(air=True, dy=-7, dx=-3, lean=6, leg_n=knee(42, 38), leg_f=knee(-30, 22), arm_n=(52, 80), arm_f=(-50, -40),
          weapon=62, wind=36, htilt=-2, cloth_amp=1.5),
    ], fps=8, loop=False)

    # ---- dash (4) ----
    A["dash"] = dict(frames=[
        P(dx=-5, lean=26, bob=-2, leg_n=knee(48, 44), leg_f=knee(-40, 62), arm_n=(-38, -62), arm_f=(55, 80),
          weapon=-42, wind=34, htilt=-8, cloth_amp=1.6,
          fx=[dict(kind="streak", z="back", x=-8, y=20, len=20, c="#cfe6ff", alpha=170), dict(kind="streak", z="back", x=-10, y=32, len=26, c="#8fe7ff", alpha=140, w=2), dict(kind="dust", z="back", puffs=[(-34, -2, 4, "#b7c4d8"), (-42, -5, 3, "#8c9ab5")])]),
        P(dx=0, lean=30, bob=-3, leg_n=knee(58, 34), leg_f=knee(-52, 30), arm_n=(-44, -68), arm_f=(68, 96),
          weapon=-48, wind=40, htilt=-10, cloth_amp=1.8,
          fx=[dict(kind="streak", z="back", x=-6, y=18, len=28, c="#e6f3ff", alpha=190), dict(kind="streak", z="back", x=-8, y=30, len=32, c="#8fe7ff", alpha=170, w=2), dict(kind="streak", z="back", x=-4, y=42, len=18, c="#bfe0ff", alpha=130), dict(kind="dust", z="back", puffs=[(-44, -2, 5, "#c6d0e0"), (-52, -6, 3, "#8c9ab5")])]),
        P(dx=3, lean=28, bob=-2, leg_n=knee(54, 38), leg_f=knee(-48, 44), arm_n=(-40, -64), arm_f=(62, 90),
          weapon=-44, wind=38, htilt=-8, cloth_amp=1.7,
          fx=[dict(kind="streak", z="back", x=-8, y=20, len=26, c="#dceeff", alpha=170), dict(kind="streak", z="back", x=-10, y=34, len=30, c="#8fe7ff", alpha=150, w=2), dict(kind="dust", z="back", puffs=[(-38, -2, 4, "#b7c4d8")])]),
        P(dx=1, lean=18, bob=0, leg_n=knee(40, 34), leg_f=knee(-26, 28), arm_n=(-30, -40), arm_f=(28, 50),
          weapon=-30, wind=22, htilt=-4,
          fx=[dict(kind="streak", z="back", x=-8, y=26, len=18, c="#bfe0ff", alpha=120)]),
    ], fps=14, loop=False)

    # ---- light1 (4): diagonal downward slash ----
    A["light1"] = dict(frames=[
        P(dx=-3, lean=-5, leg_n=knee(14, 20), leg_f=knee(-30, 12), arm_n=(150, 192), two_hand=True, weapon=198,
          ik_bend=-1, htilt=-2, wind=4, face="angry", sword_glow=0),
        P(dx=0, lean=12, leg_n=knee(34, 34), leg_f=knee(-32, 8), arm_n=(68, 62), two_hand=True, weapon=44,
          ik_bend=-1, htilt=2, wind=14, face="angry", sword_glow=1,
          fx=[dict(kind="arc", cx=4, cy=-39, r=31, a0=-142, a1=52, w=10, c=["#ffffff", "#e6f4ff", "#8fe7ff"], alpha=235),
              dict(kind="arc", cx=4, cy=-39, r=25, a0=-125, a1=20, w=6, c=["#ffe9b0", "#ffc978"], alpha=150)]),
        P(dx=1, lean=20, leg_n=knee(44, 48), leg_f=knee(-36, 6), arm_n=(52, 36), two_hand=True, weapon=22,
          ik_bend=-1, htilt=4, wind=10, face="angry",
          fx=[dict(kind="arc", cx=2, cy=-34, r=32, a0=-80, a1=72, w=8, c=["#eaf6ff", "#8fe7ff", "#4a7fa8"], alpha=160),
              dict(kind="spark", cx=34, cy=-4, s=4, c="#fff6dc", c2="#ffc978")]),
        P(dx=0, lean=8, leg_n=knee(28, 22), leg_f=knee(-22, 10), arm_n=(22, 46), two_hand=False, weapon=46,
          htilt=0, wind=4, face="normal"),
    ], fps=18, loop=False)

    # ---- light2 (4): reverse rising slash ----
    A["light2"] = dict(frames=[
        P(dx=-4, lean=10, leg_n=knee(26, 38), leg_f=knee(-24, 14), arm_n=(-34, -64), two_hand=True, weapon=-56,
          ik_bend=1, htilt=2, wind=-2, face="angry"),
        P(dx=-7, lean=8, leg_n=knee(36, 30), leg_f=knee(-30, 8), arm_n=(58, 74), two_hand=True, weapon=78,
          ik_bend=1, htilt=-3, wind=16, face="angry", sword_glow=1,
          fx=[dict(kind="arc", cx=8, cy=-37, r=32, a0=44, a1=-148, w=10, c=["#ffffff", "#e6f4ff", "#8fe7ff"], alpha=235),
              dict(kind="arc", cx=8, cy=-37, r=26, a0=20, a1=-120, w=6, c=["#ffe9b0", "#ffc978"], alpha=150)]),
        P(dx=-1, lean=0, leg_n=knee(26, 20), leg_f=knee(-20, 12), arm_n=(112, 134), two_hand=True, weapon=134,
          ik_bend=1, htilt=-5, wind=12, face="angry",
          fx=[dict(kind="arc", cx=3, cy=-44, r=31, a0=8, a1=-170, w=8, c=["#eaf6ff", "#8fe7ff", "#4a7fa8"], alpha=165)]),
        P(dx=-2, lean=5, leg_n=knee(26, 16), leg_f=knee(-20, 8), arm_n=(46, 72), two_hand=True, weapon=68,
          ik_bend=1, htilt=-1, wind=4, face="normal"),
    ], fps=18, loop=False)

    # ---- light3 (6): spinning overhead finisher ----
    A["light3"] = dict(frames=[
        P(dx=-4, lean=16, leg_n=knee(38, 54), leg_f=knee(-30, 30), arm_n=(-42, -78), two_hand=True, weapon=-66,
          ik_bend=1, htilt=4, wind=-2, face="angry", sword_glow=1),
        P(air=True, dy=-7, dx=-1, lean=8, leg_n=knee(52, 74), leg_f=knee(-18, 66), arm_n=(120, 146), two_hand=True, weapon=116,
          ik_bend=-1, htilt=-4, wind=20, face="angry", sword_glow=1,
          fx=[dict(kind="arc", z="back", cx=-2, cy=-34, r=30, a0=120, a1=-30, w=9, c=["#ffffff", "#d8f1ff", "#8fe7ff"], alpha=200)]),
        P(air=True, dy=-12, dx=1, lean=0, leg_n=knee(44, 50), leg_f=knee(-34, 40), arm_n=(95, 125), two_hand=True, weapon=150,
          ik_bend=-1, htilt=-6, wind=28, face="angry", sword_glow=1,
          fx=[dict(kind="arc", z="back", cx=2, cy=-40, r=33, a0=20, a1=-210, w=10, c=["#ffffff", "#e6f4ff", "#8fe7ff"], alpha=220),
              dict(kind="arc", z="back", cx=2, cy=-40, r=26, a0=-10, a1=-180, w=6, c=["#ffe9b0", "#ffc978"], alpha=140)]),
        P(air=True, dy=-3, dx=0, lean=18, leg_n=knee(52, 42), leg_f=knee(-34, 22), arm_n=(58, 46), two_hand=True, weapon=38,
          ik_bend=-1, htilt=3, wind=16, face="angry", sword_glow=1,
          fx=[dict(kind="arc", cx=5, cy=-38, r=36, a0=-158, a1=56, w=12, c=["#ffffff", "#eaf6ff", "#8fe7ff"], alpha=245),
              dict(kind="arc", cx=5, cy=-38, r=28, a0=-135, a1=30, w=7, c=["#ffe9b0", "#ffc978"], alpha=170),
              dict(kind="spark", cx=36, cy=-3, s=6, c="#fff6dc", c2="#8fe7ff")]),
        P(dx=1, lean=24, leg_n=knee(48, 62), leg_f=knee(-38, 20), arm_n=(56, 46), two_hand=True, weapon=26,
          ik_bend=-1, htilt=5, wind=8, face="angry",
          fx=[dict(kind="arc", cx=2, cy=-32, r=36, a0=-72, a1=86, w=9, c=["#eaf6ff", "#8fe7ff", "#4a7fa8"], alpha=170),
              dict(kind="dust", cx=22, cy=-3, puffs=[(0, 0, 5, "#c7d2e4"), (10, -2, 4, "#8c9ab5"), (-10, -1, 4, "#aab6cc")]),
              dict(kind="spark", cx=32, cy=-4, s=4, c="#ffffff", c2="#8fe7ff")]),
        P(dx=0, lean=9, leg_n=knee(28, 18), leg_f=knee(-22, 10), arm_n=(20, 44), two_hand=False, weapon=48,
          htilt=0, wind=4, face="normal"),
    ], fps=16, loop=False)

    # ---- heavy (5) ----
    A["heavy"] = dict(frames=[
        P(dx=-4, lean=-9, leg_n=knee(18, 34), leg_f=knee(-30, 24), arm_n=(152, 192), two_hand=True, weapon=200,
          ik_bend=-1, htilt=-4, wind=0, face="angry", sword_glow=1,
          fx=[dict(kind="glint", cx=-6, cy=-50, s=3, c="#dff4ff", c2="#8fe7ff")]),
        P(dx=-5, lean=-14, leg_n=knee(14, 42), leg_f=knee(-30, 30), arm_n=(168, 204), two_hand=True, weapon=214,
          ik_bend=-1, htilt=-6, wind=-4, face="angry", sword_glow=2,
          fx=[dict(kind="glint", cx=-10, cy=-54, s=6, c="#ffffff", c2="#8fe7ff"),
              dict(kind="glint", cx=-14, cy=-48, s=3, c="#ffe9b0", c2="#ffc978")]),
        P(dx=-2, lean=14, leg_n=knee(42, 46), leg_f=knee(-34, 12), arm_n=(66, 54), two_hand=True, weapon=44,
          ik_bend=-1, htilt=3, wind=14, face="angry", sword_glow=1,
          fx=[dict(kind="arc", cx=4, cy=-40, r=38, a0=-156, a1=58, w=13, c=["#ffffff", "#eaf6ff", "#8fe7ff"], alpha=250),
              dict(kind="arc", cx=4, cy=-40, r=30, a0=-135, a1=30, w=8, c=["#ffe9b0", "#ffc978"], alpha=185),
              dict(kind="streak", cx=40, cy=-28, x=0, y=0, len=16, c="#ffffff", alpha=200, w=2)]),
        P(dx=1, lean=26, leg_n=knee(50, 68), leg_f=knee(-40, 16), arm_n=(56, 48), two_hand=True, weapon=28,
          ik_bend=-1, htilt=6, wind=8, face="angry",
          fx=[dict(kind="arc", cx=2, cy=-30, r=39, a0=-78, a1=92, w=10, c=["#eaf6ff", "#8fe7ff", "#4a7fa8"], alpha=185),
              dict(kind="dust", cx=30, cy=-3, puffs=[(0, 0, 6, "#d2dcec"), (12, -3, 5, "#8c9ab5"), (-8, -2, 5, "#aab6cc"), (22, -1, 4, "#c7d2e4")]),
              dict(kind="spark", cx=38, cy=-5, s=6, c="#fff6dc", c2="#8fe7ff"),
              dict(kind="spark", cx=28, cy=-2, s=3, c="#ffffff", c2="#8fe7ff")]),
        P(dx=1, lean=12, leg_n=knee(34, 32), leg_f=knee(-28, 14), arm_n=(24, 44), two_hand=False, weapon=40,
          htilt=1, wind=4, face="normal",
          fx=[dict(kind="dust", cx=24, cy=-3, puffs=[(0, -1, 3, "#9aa8c0")])]),
    ], fps=14, loop=False)

    # ---- parry (3) ----
    guard = P(dx=-1, lean=1, leg_n=knee(26, 24), leg_f=knee(-24, 14), arm_n=(72, 126), two_hand=True, weapon=152,
              grip_back=6, ik_bend=1, htilt=-2, wind=2, face="angry")
    A["parry"] = dict(frames=[
        dp(guard),
        dp(guard, dx=0, lean=-2, weapon=156, sword_glow=2, bob=-1,
           fx=[dict(kind="glint", cx=13, cy=-46, s=8, c="#ffffff", c2="#8fe7ff"),
               dict(kind="glint", cx=10, cy=-40, s=4, c="#ffe9b0", c2="#ffc978"),
               dict(kind="ring", cx=8, cy=-40, r0=9, r1=13, n=10, c=["#8fe7ff", "#ffffff"]),
               dict(kind="streak", cx=22, cy=-36, x=0, y=0, len=10, c="#eaf6ff", alpha=210, w=2)]),
        dp(guard, dx=-2, lean=3, weapon=148, bob=0, htilt=0, face="normal"),
    ], fps=16, loop=False)

    # ---- hurt (2) ----
    A["hurt"] = dict(frames=[
        P(dx=-4, lean=-18, leg_n=knee(30, 26), leg_f=knee(-24, 12), arm_n=(54, 100), arm_f=(-62, -30),
          weapon=112, htilt=-14, wind=-14, face="hurt", hdx=-1,
          fx=[dict(kind="spark", cx=8, cy=-40, s=5, c="#ffffff", c2="#ff8a8a"), dict(kind="streak", z="back", x=-2, y=24, len=14, c="#ff9a9a", alpha=200, w=2)]),
        P(dx=-7, lean=-25, leg_n=knee(34, 40), leg_f=knee(-26, 14), arm_n=(32, 72), arm_f=(-70, -44),
          weapon=138, htilt=-18, wind=-22, face="hurt", hdx=-1, hdy=-1,
          fx=[dict(kind="spark", cx=2, cy=-38, s=3, c="#ffd0d0", c2="#ff8a8a")]),
    ], fps=12, loop=False)

    # ---- heal (4) ----
    heal_base = P(lean=2, leg_n=knee(20, 14), leg_f=knee(-18, 10), arm_n=(4, 28), weapon=22, htilt=-2, face="closed", gourd=False)
    A["heal"] = dict(frames=[
        dp(heal_base, arm_f=(-6, 42), htilt=2, face="normal"),
        dp(heal_base, arm_f=(108, 168), htilt=-4, gourd=True, wind=2,
           fx=[dict(kind="spark", cx=-2, cy=-44, s=3, c="#c8ffe0", c2="#7fe0a0")]),
        dp(heal_base, arm_f=(128, 196), htilt=-8, gourd=True, bob=-1, wind=4,
           fx=[dict(kind="spark", cx=0, cy=-46, s=5, c="#e6fff0", c2="#7fe0a0"),
               dict(kind="spark", cx=-12, cy=-30, s=3, c="#b8f5ff", c2="#8fe7ff"),
               dict(kind="spark", cx=14, cy=-22, s=2, c="#c8ffe0", c2="#7fe0a0"),
               dict(kind="ring", cx=0, cy=-30, r0=13, r1=17, n=10, c=["#7fe0a0", "#8fe7ff"], alpha=190)]),
        dp(heal_base, arm_f=(48, 92), htilt=-2, gourd=True, wind=0,
           fx=[dict(kind="spark", cx=8, cy=-30, s=3, c="#d8ffe8", c2="#7fe0a0"),
               dict(kind="spark", cx=-10, cy=-44, s=2, c="#c8f5ff", c2="#8fe7ff")]),
    ], fps=8, loop=False)

    # ---- ultimate (6) ----
    A["ultimate"] = dict(frames=[
        P(dx=-2, lean=14, leg_n=knee(34, 62), leg_f=knee(-32, 34), arm_n=(-34, -62), two_hand=True, weapon=-48,
          ik_bend=1, htilt=6, wind=0, face="angry", sword_glow=2, cloth_amp=1.4,
          fx=[dict(kind="ring", z="back", cx=0, cy=-26, r0=12, r1=22, n=14, c=["#8fe7ff", "#ffffff"], alpha=200),
              dict(kind="streak", z="back", x=-14, y=8, len=22, c="#8fe7ff", alpha=160),
              dict(kind="streak", z="back", x=14, y=14, len=18, c="#cfe6ff", alpha=140),
              dict(kind="glint", z="back", cx=-8, cy=-42, s=4, c="#ffffff", c2="#8fe7ff")]),
        P(dx=-1, lean=18, leg_n=knee(44, 44), leg_f=knee(-38, 16), arm_n=(60, 50), two_hand=True, weapon=42,
          ik_bend=-1, htilt=2, wind=24, face="angry", sword_glow=1, cloth_amp=1.7,
          fx=[dict(kind="arc", cx=4, cy=-38, r=38, a0=-160, a1=48, w=12, c=["#ffffff", "#eaf6ff", "#8fe7ff"], alpha=245),
              dict(kind="arc", cx=4, cy=-38, r=30, a0=-140, a1=24, w=7, c=["#ffe9b0", "#ffc978"], alpha=180),
              dict(kind="streak", z="back", x=-6, y=18, len=30, c="#eaf6ff", alpha=200, w=2),
              dict(kind="streak", z="back", x=-8, y=34, len=24, c="#8fe7ff", alpha=170)]),
        P(dx=-5, lean=4, leg_n=knee(28, 24), leg_f=knee(-24, 12), arm_n=(64, 80), two_hand=True, weapon=84,
          ik_bend=1, htilt=-4, wind=26, face="angry", sword_glow=1, cloth_amp=1.7,
          fx=[dict(kind="arc", cx=8, cy=-38, r=36, a0=42, a1=-154, w=11, c=["#ffffff", "#dff4ff", "#8fe7ff"], alpha=240),
              dict(kind="arc", cx=8, cy=-38, r=29, a0=20, a1=-130, w=7, c=["#ffe9b0", "#ffc978"], alpha=165),
              dict(kind="streak", z="back", x=-4, y=22, len=26, c="#bfe6ff", alpha=180)]),
        P(air=True, dy=-13, dx=-2, lean=2, leg_n=knee(48, 56), leg_f=knee(-30, 50), arm_n=(74, 98), two_hand=True, weapon=112,
          ik_bend=-1, htilt=-6, wind=32, face="angry", sword_glow=1, cloth_amp=1.8,
          fx=[dict(kind="arc", z="back", cx=0, cy=-44, r=35, a0=30, a1=-200, w=11, c=["#ffffff", "#eaf6ff", "#8fe7ff"], alpha=230)]),
        P(air=True, dy=-3, dx=2, lean=22, leg_n=knee(52, 44), leg_f=knee(-36, 20), arm_n=(58, 42), two_hand=True, weapon=30,
          ik_bend=-1, htilt=5, wind=18, face="angry", sword_glow=1, cloth_amp=1.6,
          fx=[dict(kind="arc", cx=4, cy=-38, r=40, a0=-154, a1=58, w=12, c=["#ffffff", "#eaf6ff", "#8fe7ff"], alpha=250),
              dict(kind="arc", cx=4, cy=-38, r=41, a0=122, a1=-48, w=10, c=["#ffffff", "#ffecb8", "#ffc978"], alpha=215),
              dict(kind="burst", cx=20, cy=-36, r=20, n=10, c=["#ffffff", "#8fe7ff"], alpha=245),
              dict(kind="spark", cx=36, cy=-2, s=7, c="#fff6dc", c2="#8fe7ff"),
              dict(kind="streak", z="back", x=-2, y=16, len=32, c="#ffffff", alpha=220, w=2),
              dict(kind="streak", z="back", x=-4, y=32, len=26, c="#8fe7ff", alpha=190, w=2)]),
        P(dx=0, lean=14, leg_n=knee(42, 40), leg_f=knee(-32, 14), arm_n=(48, 34), two_hand=True, weapon=22,
          ik_bend=-1, htilt=3, wind=8, face="angry", sword_glow=1,
          fx=[dict(kind="arc", cx=2, cy=-32, r=37, a0=-86, a1=94, w=8, c=["#eaf6ff", "#8fe7ff", "#4a7fa8"], alpha=145),
              dict(kind="spark", cx=24, cy=-44, s=3, c="#ffffff", c2="#8fe7ff"),
              dict(kind="spark", cx=-16, cy=-30, s=3, c="#ffe9b0", c2="#ffc978"),
              dict(kind="dust", cx=26, cy=-3, puffs=[(0, 0, 4, "#c7d2e4"), (8, -2, 3, "#8c9ab5")])]),
    ], fps=13, loop=False)

    # ---- death (6) ----
    A["death"] = dict(frames=[
        P(dx=-3, lean=-16, leg_n=knee(28, 24), leg_f=knee(-22, 10), arm_n=(48, 92), arm_f=(-58, -28),
          weapon=110, htilt=-12, wind=-12, face="hurt",
          fx=[dict(kind="spark", cx=8, cy=-40, s=4, c="#ffffff", c2="#ff8a8a")]),
        P(dx=-5, lean=-10, leg_n=knee(34, 44), leg_f=knee(-22, 22), arm_n=(28, 62), arm_f=(-40, -14),
          weapon=76, htilt=-8, wind=-8, face="hurt"),
        P(dx=-3, lean=18, leg_n=knee(58, 104), leg_f=knee(30, 100), arm_n=(16, 38), arm_f=(4, 30),
          weapon=42, htilt=10, wind=-4, face="hurt", dead_drop=True, hide_weapon=True,
          fx=[dict(kind="dust", cx=22, cy=-3, puffs=[(0, 0, 5, "#b7c4d8"), (8, -2, 3, "#8c9ab5")])]),
        P(py=-17, dx=0, lean=46, leg_n=knee(72, 118), leg_f=knee(44, 110), arm_n=(56, 82), arm_f=(28, 58),
          weapon=68, htilt=16, wind=0, face="dead", dead_drop=True, hide_weapon=True),
        P(py=-8, dx=2, lean=80, leg_n=(-70, -92), leg_f=(-84, -102), arm_n=(116, 96), arm_f=(72, 82),
          weapon=90, htilt=12, wind=-12, face="dead", dead_drop=True, hide_weapon=True,
          fx=[dict(kind="dust", cx=22, cy=-3, puffs=[(0, 0, 5, "#9aa8c0"), (12, -2, 4, "#7c8aa4"), (-12, -1, 4, "#b7c4d8")]),
              dict(kind="glint", cx=30, cy=-2, s=3, c="#eaf6ff", c2="#8fe7ff")]),
        P(py=-7, dx=2, lean=82, leg_n=(-72, -94), leg_f=(-86, -104), arm_n=(112, 94), arm_f=(70, 80),
          weapon=90, htilt=10, wind=-14, face="dead", dead_drop=True, hide_weapon=True,
          fx=[dict(kind="petal", items=[(-26, -8, "#e0334a", 2), (-14, -14, "#e0334a", 1), (8, -10, "#ffc978", 1)])]),
    ], fps=8, loop=False)

    return A


def make_player():
    return register(dict(
        key="player", frame=96, origin=(0.5, 0.92), anchor=(48, 88),
        pal=PLAYER_PAL,
        geom=base_geom(),
        back=player_back, outfit=player_outfit, head=player_head, front=player_front,
        weapon=player_weapon, anims=player_anims(), scarfy=True,
        label="朔 (Player)",
    ))


make_player()


# ============================ SHARED ENEMY ANIM HELPERS =====================

def human_hurt(weapon, arm_n=(54, 100), arm_f=(-62, -30), dx=-4, lean=-18, wind=-14, spark_c="#ff8a8a", s=1.0):
    f0 = P(dx=dx, lean=lean, leg_n=knee(30, 26), leg_f=knee(-24, 12), arm_n=arm_n, arm_f=arm_f,
           weapon=weapon, htilt=-14, wind=wind, face="hurt", hdx=-1,
           fx=[dict(kind="spark", cx=8 * s, cy=-40 * s, s=int(round(5 * s)), c="#ffffff", c2=spark_c),
               dict(kind="streak", z="back", x=-2, y=24 * s, len=14 * s, c=spark_c, alpha=200, w=2 if s > 1.2 else 1)])
    f1 = dp(f0, dx=dx - 3 * s, lean=lean - 7, leg_n=knee(34, 40), leg_f=knee(-26, 14),
            arm_n=(arm_n[0] - 22, arm_n[1] - 28), arm_f=(arm_f[0] - 8, arm_f[1] - 14),
            weapon=weapon + 24, htilt=-18, wind=wind - 8, hdy=-1,
            fx=[dict(kind="spark", cx=2 * s, cy=-38 * s, s=int(round(3 * s)), c="#ffd0d0", c2=spark_c)])
    return [f0, f1]


def human_stagger(weapon, arm_n=(8, 100), arm_f=(-70, -40), dx=-5, lean=-22, wind=-18, spark_c="#ffe066", s=1.0):
    f0 = P(dx=dx + 2, lean=lean + 10, leg_n=knee(30, 30), leg_f=knee(-26, 16), arm_n=(arm_n[0] + 20, arm_n[1] + 10),
           arm_f=(arm_f[0] + 10, arm_f[1]), weapon=weapon + 12, htilt=-12, wind=wind + 6, face="hurt",
           fx=[dict(kind="spark", cx=0, cy=-46 * s, s=int(round(5 * s)), c="#ffffff", c2=spark_c)])
    f1 = P(dx=dx, lean=lean, leg_n=knee(36, 48), leg_f=knee(-30, 14), arm_n=arm_n, arm_f=arm_f, weapon=weapon,
           htilt=-20, wind=wind, face="hurt", hdx=-1, hdy=1,
           fx=[dict(kind="spark", cx=-4 * s, cy=-48 * s, s=int(round(7 * s)), c="#ffffff", c2=spark_c),
               dict(kind="spark", cx=6 * s, cy=-34 * s, s=int(round(3 * s)), c="#ffe9b0", c2=spark_c),
               dict(kind="ring", cx=-2 * s, cy=-44 * s, r0=8 * s, r1=12 * s, n=8, c=[spark_c, "#ffffff"], alpha=220)])
    f2 = P(dx=dx + 1, lean=lean + 14, leg_n=knee(34, 38), leg_f=knee(-28, 14), arm_n=(arm_n[0] + 26, arm_n[1] + 24),
           arm_f=(arm_f[0] + 20, arm_f[1] + 10), weapon=weapon + 26, htilt=-8, wind=wind + 8, face="hurt",
           fx=[dict(kind="spark", cx=-6 * s, cy=-42 * s, s=int(round(3 * s)), c="#ffffff", c2=spark_c)])
    return [f0, f1, f2]


def human_death(weapon, scale=1.0, arm_hang=(48, 92), arm_f=(-58, -28), wind=-12, dust_c="#b7c4d8",
                drop_weapon=True, final_fx=None, leg_lying=(-70, -92), leg_lying_f=(-84, -102),
                arm_lying=(116, 96), arm_f_lying=(72, 82), spark_c="#ff8a8a", lean_land=80.0):
    s = scale
    f0 = P(dx=-3 * s, lean=-16, leg_n=knee(28, 24), leg_f=knee(-22, 10), arm_n=arm_hang, arm_f=arm_f,
           weapon=weapon, htilt=-12, wind=wind, face="hurt",
           fx=[dict(kind="spark", cx=8 * s, cy=-40 * s, s=int(4 * s), c="#ffffff", c2=spark_c)])
    f1 = P(dx=-5 * s, lean=-10, leg_n=knee(34, 44), leg_f=knee(-22, 22), arm_n=(arm_hang[0] - 20, arm_hang[1] - 30),
           arm_f=(arm_f[0] + 18, arm_f[1] + 14), weapon=weapon - 34, htilt=-8, wind=wind + 4, face="hurt")
    f2 = P(dx=-3 * s, lean=18, leg_n=knee(58, 104), leg_f=knee(30, 100), arm_n=(16, 38), arm_f=(4, 30),
           weapon=weapon - 68, htilt=10, wind=wind + 8, face="hurt",
           fx=[dict(kind="dust", cx=20 * s, cy=-4 - 2 * s, puffs=[(0, -1, 4.2 * s, dust_c), (8 * s, -2, 3.0 * s, shade(dust_c, -0.25))])])
    f3 = P(py=-17 * s, dx=0, lean=46, leg_n=knee(72, 118), leg_f=knee(44, 110), arm_n=(56, 82), arm_f=(28, 58),
           weapon=weapon - 42, htilt=16, wind=wind + 12, face="dead")
    f4 = P(py=-7 * s, dx=2 * s, lean=lean_land, leg_n=leg_lying, leg_f=leg_lying_f, arm_n=arm_lying, arm_f=arm_f_lying,
           weapon=weapon, htilt=12, wind=wind - 4, face="dead", dead_drop=drop_weapon, hide_weapon=drop_weapon,
           fx=[dict(kind="dust", cx=20 * s, cy=-4 - 2 * s, puffs=[(0, -1, 4.8 * s, dust_c), (11 * s, -3, 3.8 * s, shade(dust_c, -0.22)),
                                                                    (-11 * s, -1, 3.4 * s, shade(dust_c, 0.1))])] + list(final_fx or []))
    f5 = dp(f4, py=-6 * s, dx=2 * s, wind=wind - 6)
    return [f0, f1, f2, f3, f4, f5]


def tune_boss_death(dfr, s, dx=-10.0, py=-16.0, leg_lying=(75, 90), leg_lying_f=(60, 115)):
    """Adapt the generic collapse to tall 128px bosses: tuck arms, settle body low."""
    for f in dfr[2:4]:
        f["hide_weapon"] = True
    dfr[3]["arm_n"] = (150, 190)
    dfr[3]["arm_f"] = (130, 170)
    f = dfr[4]
    f["py"] = py * s
    f["dx"] = dx
    f["leg_n"] = knee(*leg_lying)
    f["leg_f"] = knee(*leg_lying_f)
    f["arm_n"] = (165, 155)
    f["arm_f"] = (145, 150)
    f["hide_weapon"] = True
    f5 = dp(f, py=(py + 1.0) * s, wind=f.get("wind", 0.0) - 2.0)
    dfr[5] = f5
    return dfr


def arm_cycle_legs(n_th, n_bd, n=6, shift=None, scale=1.0):
    """Return list of (near leg pair, far leg pair) for a looping cycle."""
    half = shift if shift is not None else n // 2
    out = []
    for i in range(n):
        j = (i + half) % n
        out.append((knee(n_th[i] * scale, n_bd[i] * scale), knee(n_th[j] * scale, n_bd[j] * scale)))
    return out


# ============================ ASHIGARU (足軽) ==============================

ASHI_PAL = dict(
    skin="#e8b98a", skin_hi="#f7d2a8", hair="#26202e", eye="#1a1b2e", mouth="#7a3b42",
    torso="#31435f", torso_hi="#48608a", pants="#3a3a58", arm="#31435f", hand="#e8b98a",
    bracer="#232c44", boot="#2a2638", scarf="#d8494a", gold="#e2b85c",
    armor="#2f4160", armor_hi="#4c6694", armor_lo="#1f2c48", sash="#d8494a",
    hat="#d9b36a", hat_lo="#9b7546", hat_hi="#f5dc9f", hat_band="#5c3f34",
    shaft="#7b5836", blade="#dfeaf4", edge="#ffffff", blade_sh="#9fb6cf", spirit="#8fe7ff",
)


def ashi_back(d, ctx):
    # crimson sash tail at hip
    pal = ASHI_PAL
    pose = ctx["pose"]
    start = add(ctx["torso_pt"](0.22, -4.8), (0, 0))
    pts = ribbon_pts(start, -118.0 + pose.get("wind", 0.0), 4.2, 3, ctx["phase"], 3.0, 1.0, curve=0.05)
    draw_ribbon(d, pts, [4.2, 4.0, 3.4, 2.0], [pal["scarf"], shade(pal["scarf"], -0.18), pal["scarf"]])


def ashi_outfit(d, ctx):
    pal = ASHI_PAL
    tp = ctx["torso_pt"]
    perp = ctx["perp"]
    # lamellar chest plates (horizontal dark seams + highlight edges)
    for k, u in enumerate((0.86, 0.72, 0.58, 0.45)):
        w = 6.2 - 0.45 * k
        c = pal["armor"] if k % 2 == 0 else pal["armor_hi"]
        capsule(d, tp(u, -w), tp(u, w), 2.4, 2.4, pal["armor_lo"])
        capsule(d, tp(u + 0.035, -w + 0.6), tp(u + 0.035, w - 0.6), 2.2, 2.2, c)
    # center lacing
    line(d, tp(0.9, 0.0), tp(0.42, 0.2), col(pal["gold"]), 1)
    # crimson sash
    capsule(d, tp(0.26, -5.6), tp(0.26, 5.6), 3.4, 3.4, pal["sash"])
    capsule(d, tp(0.30, -5.2), tp(0.30, 5.2), 1.2, 1.2, shade(pal["sash"], 0.3))
    # tasset skirt plates hanging from the belt
    for sgn, c in ((-1, pal["armor"]), (1, pal["armor_hi"])):
        a = tp(0.20, 4.6 * sgn)
        b = (a[0] + 1.0 * sgn, a[1] + 8.5)
        capsule(d, a, b, 5.6, 4.8, c)
        line(d, add(a, (-1.5, 4)), add(a, (1.5, 4)) if False else (a[0] + 1.0 * sgn, a[1] + 6.0), col(pal["armor_lo"]), 1)
    # shoulder plate on the near side (sode)
    q = ctx["shN"]
    ell(d, q[0] - 0.5, q[1] + 1.5, 4.8, 3.6, pal["armor_hi"])
    line(d, (q[0] - 4, q[1] + 2), (q[0] + 3, q[1] + 2), col(pal["armor_lo"]), 1)
    dot(d, q[0] - 1, q[1] + 0.5, pal["gold"], 1)
    # small crest on chest
    ell(d, *tp(0.70, 2.2), 1.8, 1.8, pal["gold"])


def ashi_head(d, ctx):
    pal = ASHI_PAL
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    rx, ry = ctx["g"]["head_rx"], ctx["g"]["head_ry"]
    # hair under the hat
    ell(d, H[0] - 2.0, H[1] - 0.5, rx * 0.9, ry * 0.86, pal["hair"])
    ell(d, H[0] + 1.4, H[1] + 0.6, rx * 0.78, ry * 0.82, pal["skin"])
    # jaw / cheek
    ell(d, H[0] + 2.6, H[1] + 2.2, rx * 0.46, ry * 0.36, pal["skin_hi"])
    # eye
    ex, ey = H[0] + 3.4, H[1] + 0.6
    rect(d, ex - 1, ey, ex + 1, ey + 1, pal["eye"])
    dot(d, ex + 1, ey, "#e8f0ff", 1)
    line(d, (ex - 2, ey - 2), (ex + 2, ey - 1), col(pal["hair"]), 1)
    line(d, (H[0] + 3, H[1] + 4), (H[0] + 6, H[1] + 4), col(pal["mouth"]), 1)
    # conical straw hat (kasa): wide brim, slightly tilted
    apex = (H[0] - 2.0, H[1] - 13.5)
    l_rim = (H[0] - 16.5, H[1] - 1.5)
    r_rim = (H[0] + 15.0, H[1] - 0.5)
    back_mid = (H[0] - 3.0, H[1] - 5.5)
    front_mid = (H[0] + 3.0, H[1] - 5.0)
    # underside shadow
    poly(d, [l_rim, back_mid, front_mid, r_rim, (H[0] + 5.0, H[1] + 1.5), (H[0] - 6.0, H[1] + 0.5)], pal["hat_lo"])
    # cone
    poly(d, [apex, back_mid, l_rim, (H[0] - 8.0, H[1] - 1.0)], pal["hat_lo"])
    poly(d, [apex, front_mid, r_rim, (H[0] + 15.0, H[1] - 2.0)], pal["hat"])
    poly(d, [apex, (H[0] + 3.0, H[1] - 8.0), (H[0] + 9.0, H[1] - 3.0), front_mid], pal["hat_hi"])
    # straw weave lines
    line(d, (H[0] - 11.0, H[1] - 3.5), back_mid, col(pal["hat_band"]), 1)
    line(d, back_mid, apex, col(shade(pal["hat"], -0.14)), 1)
    line(d, (H[0] - 1.0, H[1] - 9.5), (H[0] + 7.0, H[1] - 3.5), col(shade(pal["hat"], -0.12)), 1)
    line(d, (H[0] + 1, H[1] - 5.5), (H[0] + 13, H[1] - 1.8), col(pal["hat_band"]), 1)
    # chin cord
    line(d, (H[0] - 5.5, H[1] - 0.5), (H[0] + 2.5, H[1] + 6.0), col(pal["hat_band"]), 1)
    dot(d, apex[0] + 1, apex[1], pal["hat_hi"], 2)
    # small crimson cord knot under the chin
    ell(d, H[0] + 2.8, H[1] + 6.2, 1.6, 1.6, pal["scarf"])


def ashi_weapon(d, ctx):
    pose = ctx["pose"]
    draw_staff(d, ctx["grip"], ctx["wdir"], 25.5, ASHI_PAL, top="blade", shaft_key="shaft", back_len=11.0)


def ashi_anims():
    A = {}
    # idle 4: spear upright, breathing
    base = P(lean=5, leg_n=knee(22, 12), leg_f=knee(-18, 8), arm_n=(34, 62), arm_f=(52, 42), two_hand=True,
             grip_back=8, weapon=177, ik_bend=-1)
    fr = []
    for i in range(4):
        s = math.sin(2 * math.pi * i / 4)
        fr.append(dp(base, bob=round(s * 0.8), lean=5 + 1.0 * s, weapon=177 + 1.6 * s, arm_n=(34 + s, 62 + 1.5 * s),
                     wind=1.5 * s, htilt=-1 + 0.8 * s))
    A["idle"] = dict(frames=fr, fps=6, loop=True)

    # walk 6: marching with spear
    n_th = [24, 12, -10, -22, -4, 14]
    n_bd = [14, 10, 12, 22, 34, 26]
    legs = arm_cycle_legs(n_th, n_bd, 6)
    fr = []
    for i in range(6):
        s = math.sin(2 * math.pi * i / 6)
        fr.append(P(lean=5 + 1.2 * s, leg_n=legs[i][0], leg_f=legs[i][1], arm_n=(34, 62), arm_f=(52, 42),
                    two_hand=True, grip_back=8, weapon=176 - 2 * s, ik_bend=-1, wind=3 * s, bob=0,
                    fx=[dict(kind="dust", z="back", cx=8, cy=-2, puffs=[(-6, -1, 2, "#9aa8c0")], alpha=120)] if i in (2, 5) else []))
    A["walk"] = dict(frames=fr, fps=8, loop=True)

    # windup 4: level spear pulled back
    A["windup"] = dict(frames=[
        P(dx=-2, lean=-3, leg_n=knee(18, 16), leg_f=knee(-24, 16), arm_n=(10, 44), arm_f=(50, 70), two_hand=True, grip_back=9, weapon=176, ik_bend=-1, htilt=-2, face="angry", wind=0),
        P(dx=-5, lean=-7, leg_n=knee(14, 24), leg_f=knee(-28, 20), arm_n=(-8, 24), arm_f=(34, 52), two_hand=True, grip_back=9, weapon=92, ik_bend=-1, htilt=-3, face="angry", wind=-4,
          fx=[dict(kind="glint", cx=22, cy=-26, s=3, c="#ffffff", c2="#e2b85c")]),
        P(dx=-7, lean=-10, leg_n=knee(12, 30), leg_f=knee(-30, 22), arm_n=(-18, 12), arm_f=(20, 36), two_hand=True, grip_back=9, weapon=90, ik_bend=-1, htilt=-4, face="angry", wind=-8,
          fx=[dict(kind="glint", cx=18, cy=-30, s=4, c="#ffffff", c2="#e2b85c"), dict(kind="streak", z="back", x=-8, y=30, len=12, c="#ffe9b0", alpha=170)]),
        P(dx=-6, lean=-8, leg_n=knee(12, 28), leg_f=knee(-30, 20), arm_n=(-14, 16), arm_f=(24, 40), two_hand=True, grip_back=9, weapon=91, ik_bend=-1, htilt=-3, face="angry", wind=-6,
          fx=[dict(kind="glint", cx=20, cy=-28, s=3, c="#ffffff", c2="#e2b85c")]),
    ], fps=11, loop=False)

    # attack 4: thrust
    A["attack"] = dict(frames=[
        P(dx=-4, lean=4, leg_n=knee(26, 22), leg_f=knee(-30, 10), arm_n=(-8, 22), arm_f=(44, 62), two_hand=True, grip_back=9, weapon=88, ik_bend=-1, htilt=0, face="angry", wind=4,
          fx=[dict(kind="streak", z="back", x=-6, y=34, len=10, c="#ffe9b0", alpha=160)]),
        P(dx=-1, lean=18, leg_n=knee(40, 34), leg_f=knee(-34, 8), arm_n=(-16, 6), arm_f=(30, 48), two_hand=True, grip_back=9, weapon=87, ik_bend=-1, htilt=2, face="angry", wind=14,
          fx=[dict(kind="streak", z="back", x=28, y=-26, len=22, c="#ffffff", alpha=220, w=2),
              dict(kind="streak", z="back", x=26, y=-20, len=16, c="#ffe9b0", alpha=180),
              dict(kind="glint", cx=34, cy=-34, s=5, c="#ffffff", c2="#8fe7ff")]),
        P(dx=0, lean=20, leg_n=knee(42, 36), leg_f=knee(-34, 8), arm_n=(-18, 2), arm_f=(28, 46), two_hand=True, grip_back=9, weapon=86, ik_bend=-1, htilt=3, face="angry", wind=16,
          fx=[dict(kind="streak", z="back", x=34, y=-30, len=16, c="#ffffff", alpha=190, w=2),
              dict(kind="spark", cx=36, cy=-32, s=4, c="#ffffff", c2="#ffe9b0")]),
        P(dx=-2, lean=10, leg_n=knee(32, 26), leg_f=knee(-28, 12), arm_n=(-4, 26), arm_f=(42, 56), two_hand=True, grip_back=9, weapon=80, ik_bend=-1, htilt=1, face="normal", wind=6),
    ], fps=14, loop=False)

    A["recover"] = dict(frames=[
        P(dx=-3, lean=8, leg_n=knee(26, 22), leg_f=knee(-24, 12), arm_n=(10, 40), arm_f=(46, 56), two_hand=True, grip_back=8, weapon=112, ik_bend=-1, htilt=1, wind=2),
        P(dx=-1, lean=6, leg_n=knee(24, 16), leg_f=knee(-20, 10), arm_n=(24, 52), arm_f=(50, 48), two_hand=True, grip_back=8, weapon=148, ik_bend=-1, htilt=0, wind=0),
        dp(base, dx=0),
    ], fps=10, loop=False)

    # cast 4: rally (raise spear with a shout)
    A["cast"] = dict(frames=[
        P(dx=-1, lean=-2, leg_n=knee(22, 24), leg_f=knee(-22, 14), arm_n=(52, 82), arm_f=(70, 62), two_hand=True, grip_back=8, weapon=164, ik_bend=-1, htilt=-3, face="angry", wind=-2,
          fx=[dict(kind="ring", z="back", cx=4, cy=-30, r0=16, r1=20, n=10, c=["#ffe066", "#ffffff"], alpha=130)]),
        P(dx=0, lean=-5, leg_n=knee(24, 28), leg_f=knee(-24, 16), arm_n=(74, 102), arm_f=(88, 86), two_hand=True, grip_back=8, weapon=170, ik_bend=-1, htilt=-5, face="angry", wind=2,
          fx=[dict(kind="ring", z="back", cx=4, cy=-34, r0=18, r1=25, n=12, c=["#ff8a5c", "#ffe066"], alpha=170),
              dict(kind="spark", z="back", cx=-14, cy=-38, s=4, c="#ffe9b0", c2="#ff8a5c")]),
        P(dx=0, lean=-6, bob=-1, leg_n=knee(24, 28), leg_f=knee(-24, 16), arm_n=(78, 106), arm_f=(90, 92), two_hand=True, grip_back=8, weapon=173, ik_bend=-1, htilt=-6, face="angry", wind=4,
          fx=[dict(kind="ring", z="back", cx=4, cy=-36, r0=20, r1=29, n=14, c=["#ff8a5c", "#ffe066", "#ffffff"], alpha=210),
              dict(kind="spark", z="back", cx=-18, cy=-40, s=6, c="#ffffff", c2="#ff8a5c"),
              dict(kind="spark", z="back", cx=18, cy=-42, s=4, c="#ffe9b0", c2="#ff8a5c")]),
        P(dx=0, lean=-2, leg_n=knee(22, 20), leg_f=knee(-22, 14), arm_n=(56, 86), arm_f=(74, 66), two_hand=True, grip_back=8, weapon=176, ik_bend=-1, htilt=-2, wind=2),
    ], fps=10, loop=False)

    # dash 3: charging lunge
    A["dash"] = dict(frames=[
        P(dx=-5, lean=16, leg_n=knee(40, 42), leg_f=knee(-34, 20), arm_n=(-14, 12), arm_f=(32, 50), two_hand=True, grip_back=9, weapon=72, ik_bend=-1, htilt=-4, face="angry", wind=16,
          fx=[dict(kind="streak", z="back", x=-8, y=26, len=18, c="#ffe9b0", alpha=160)]),
        P(dx=0, lean=28, leg_n=knee(52, 40), leg_f=knee(-46, 22), arm_n=(-18, 2), arm_f=(26, 44), two_hand=True, grip_back=9, weapon=70, ik_bend=-1, htilt=-8, face="angry", wind=26,
          fx=[dict(kind="streak", z="back", x=-6, y=22, len=26, c="#ffffff", alpha=190, w=2),
              dict(kind="streak", z="back", x=-8, y=34, len=22, c="#ffe066", alpha=160),
              dict(kind="dust", z="back", puffs=[(-38, -2, 4, "#b7c4d8"), (-46, -5, 3, "#8c9ab5")])]),
        P(dx=-3, lean=22, leg_n=knee(44, 36), leg_f=knee(-34, 22), arm_n=(-16, 0), arm_f=(36, 54), two_hand=True, grip_back=9, weapon=70, ik_bend=-1, htilt=-4, face="angry", wind=14,
          fx=[dict(kind="streak", z="back", x=-8, y=28, len=18, c="#ffe9b0", alpha=130)]),
    ], fps=14, loop=False)

    A["hurt"] = dict(frames=human_hurt(178, arm_n=(22, 66), arm_f=(44, 54), dx=-3, lean=-12, wind=-10), fps=12, loop=False)
    A["stagger"] = dict(frames=human_stagger(176, arm_n=(6, 74), arm_f=(20, 40), dx=-4, lean=-18, wind=-12, spark_c="#ffe066"), fps=10, loop=False)
    dfr = human_death(174, scale=1.0, arm_hang=(26, 70), arm_f=(44, 50), wind=-10,
                      final_fx=[dict(kind="glint", cx=-26, cy=-6, s=3, c="#e2b85c", c2="#f2d28a")])
    for f in dfr[2:4]:
        f["hide_weapon"] = True
    for f in dfr[4:6]:
        f["py"] = -10.5
    A["death"] = dict(frames=dfr, fps=8, loop=False)
    return A


def make_ashigaru():
    return register(dict(
        key="ashigaru", frame=96, origin=(0.5, 0.92), anchor=(48, 88), pal=ASHI_PAL,
        geom=base_geom(torso=19.0, leg_w=True, thigh=11.0, shin=11.0, head_rx=7.0, head_ry=7.0,
                       torso_w_top=15.5, torso_w_bot=11.5, arm_w=(5.4, 4.8, 4.8, 3.8), sh_w=14.0),
        back=ashi_back, outfit=ashi_outfit, head=ashi_head, front=lambda d, c: None, weapon=ashi_weapon,
        anims=ashi_anims(), label="Ashigaru",
    ))


make_ashigaru()


# ============================ RONIN (浪人) =================================

RONIN_PAL = dict(
    skin="#d9a87c", skin_hi="#f0c69c", hair="#26202a", hair_hi="#5a4650", eye="#1a1826", mouth="#6e3538",
    torso="#7a6656", torso_hi="#9c8670", kimono_lo="#4b3f42", kimono_mid="#66544e", inner="#332d3e",
    pants="#3e343e", arm="#71604f", hand="#d9a87c", bracer="#3a3038", boot="#2a232c",
    scarf="#b84836", headband="#ddd0ba", gold="#b99a6a", rope="#c8b088",
    blade="#e6f0fa", edge="#ffffff", blade_sh="#9eb2c9", handle="#3a2a30", spirit="#ffb06a",
)


def ronin_back(d, ctx):
    pal = RONIN_PAL
    pose = ctx["pose"]
    wind = pose.get("wind", 0.0)
    # tattered haori/kimono tails from the hip (two ragged strips)
    a0 = add(ctx["torso_pt"](0.16, -4.5), (0, 0))
    ph = ctx["phase"]
    pts = ribbon_pts(a0, -128.0 + wind * 0.9, 4.6, 4, ph * 0.9, 3.2, 0.95, curve=0.04)
    draw_ribbon(d, pts, [7.5, 7.0, 6.0, 5.0, 3.2], [pal["kimono_mid"], pal["torso"], pal["kimono_lo"], pal["kimono_mid"], pal["kimono_lo"]])
    pts2 = ribbon_pts(add(a0, (1.0, 2.0)), -115.0 + wind * 0.9, 3.8, 3, ph * 0.9 + 1.2, 2.6, 0.9, curve=0.05)
    draw_ribbon(d, pts2, [5.5, 5.0, 4.0, 2.4], [pal["kimono_lo"], pal["kimono_mid"], pal["kimono_lo"]])
    # ragged hem cuts (light stripes)
    for i in range(1, 3):
        line(d, add(pts[i], (0.5, -1.5)), add(pts[i + 1], (0.5, -1.0)), col(pal["torso_hi"]), 1)
    # rust scarf
    draw_scarf_basic(d, ctx, SPECS["ronin"])
    # wild hair spikes behind head
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    hair = pal["hair"]
    for ang, ln, w in ((150, 9.0, 3.4), (172, 11.0, 3.2), (196, 9.0, 3.0), (130, 7.0, 2.8), (215, 6.5, 2.6)):
        p = add(add(H, hperp, -3.5), hup, 2.0)
        tip = add(p, vec(ang + pose.get("wind", 0.0) * 0.25, ln))
        nx, ny = vec(ang - 90, w * 0.5)
        poly(d, [(p[0] + nx, p[1] + ny), tip, (p[0] - nx, p[1] - ny), add(p, vec(ang, -1.5))], hair)
    # headband trailing tails
    start = (H[0] - 5.5, H[1] - 3.5)
    for k, (off, ln) in enumerate(((0.0, 4.0), (1.6, 3.3))):
        pts = ribbon_pts(add(start, (0, off)), -112.0 + pose.get("wind", 0.0) + k * 8, ln, 3, ctx["phase"] + 0.7 + k * 1.3, 4.0, 1.15, curve=0.08)
        draw_ribbon(d, pts, [3.2, 3.0, 2.4, 1.4], [pal["headband"], shade(pal["headband"], -0.14), pal["headband"]])


def ronin_outfit(d, ctx):
    pal = RONIN_PAL
    tp = ctx["torso_pt"]
    perp = ctx["perp"]
    # worn kimono: dark inner collar and crossed lapels
    for sgn, c in ((1, pal["torso_hi"]), (-1, pal["torso"])):
        a = tp(0.92, -4.4 * sgn - 0.8)
        b = tp(0.54, -0.2 * sgn)
        c2 = tp(0.12, 1.4 * sgn)
        capsule(d, a, b, 3.0, 2.6, c)
        capsule(d, b, c2, 2.6, 2.2, c)
    poly(d, [tp(0.96, 0.0), tp(0.80, 2.8), tp(0.52, 0.0), tp(0.80, -1.4)], pal["inner"])
    # frayed shoulder / chest highlight
    line(d, tp(0.80, 3.0), tp(0.46, 4.0), col(pal["torso_hi"]), 1)
    # rope belt with knot
    capsule(d, tp(0.26, -5.6), tp(0.26, 5.6), 3.2, 3.2, pal["rope"])
    capsule(d, tp(0.30, -5.2), tp(0.30, 5.2), 1.1, 1.1, shade(pal["rope"], 0.28))
    ell(d, *tp(0.25, 2.8), 2.6, 2.6, pal["rope"])
    dot(d, *tp(0.25, 2.8), pal["kimono_lo"], 2)
    # patch on sleeve / chest
    q = tp(0.60, 3.2)
    rect(d, q[0] - 1, q[1] - 1, q[0] + 2, q[1] + 2, pal["kimono_lo"])
    line(d, (q[0], q[1] - 1), (q[0] + 1, q[1] + 1), col(pal["rope"]), 1)


def ronin_head(d, ctx):
    pal = RONIN_PAL
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    rx, ry = ctx["g"]["head_rx"], ctx["g"]["head_ry"]

    def hp(u, v):
        return (H[0] + hperp[0] * u + hup[0] * v, H[1] + hperp[1] * u + hup[1] * v)

    # hair top and wild fringe
    ell(d, *hp(-1.4, 1.8), rx * 1.0, ry * 0.9, pal["hair"])
    ell(d, *hp(1.4, -0.8), rx * 0.8, ry * 0.74, pal["skin"])
    ell(d, *hp(3.0, -1.2), rx * 0.5, ry * 0.4, pal["skin_hi"])
    # jagged bangs
    poly(d, [hp(-4.8, 4.6), hp(4.0, 6.6), hp(5.0, 3.4), hp(3.0, 2.4), hp(2.6, 4.6), hp(1.2, 2.0),
             hp(0.2, 4.4), hp(-1.6, 2.2), hp(-2.6, 4.8), hp(-4.6, 1.0)], pal["hair"])
    # headband across forehead
    capsule(d, hp(-5.0, 4.4), hp(4.4, 4.2), 2.6, 2.4, pal["headband"])
    ell(d, *hp(2.8, 3.6), 2.0, 2.0, pal["gold"])
    dot(d, *hp(2.8, 3.6), pal["headband"], 1)
    # hair spikes on top
    for ang, ln in ((150, 5.0), (175, 6.0), (200, 5.0)):
        p = add(hp(-1.0, 4.6), ctx["hup"], 1.0)
        tip = add(p, vec(ang, ln))
        nx, ny = vec(ang - 90, 1.6)
        poly(d, [(p[0] + nx, p[1] + ny), tip, (p[0] - nx, p[1] - ny)], pal["hair"])
    # highlight
    line(d, hp(-2.6, 6.2), hp(0.6, 6.8), col(pal["hair_hi"]), 1)
    # stubble / jaw scuff
    line(d, hp(2.6, -5.6), hp(4.8, -5.2), col(shade(pal["skin"], -0.22)), 1)
    # eye
    face = ctx["pose"].get("face", "normal")
    ex, ey = hp(3.4, -0.2)
    if face in ("hurt", "dead"):
        line(d, (ex - 1, ey - 1), (ex + 1, ey + 1), col(pal["eye"]), 1)
        line(d, (ex - 1, ey + 1), (ex + 1, ey - 1), col(pal["eye"]), 1)
        line(d, (H[0] + 3, H[1] + 4), (H[0] + 5, H[1] + 5), col(pal["mouth"]), 1)
    else:
        rect(d, ex - 1, ey, ex + 1, ey + 1, pal["eye"])
        dot(d, ex + 1, ey, "#ffd9a0", 1)
        line(d, (ex - 2, ey - 2), (ex + 2, ey - 1), col(pal["hair"]), 1)
        line(d, (H[0] + 3, H[1] + 4), (H[0] + 6, H[1] + 3 + (1 if face == "angry" else 0)), col(pal["mouth"]), 1)


def ronin_weapon(d, ctx):
    pose = ctx["pose"]
    draw_katana(d, ctx["grip"], ctx["wdir"], 28.0, RONIN_PAL, curve=2.9, wide=3.1,
                glow=pose.get("sword_glow", 0) >= 1, glint=pose.get("sword_glow", 0) >= 2)


def ronin_anims():
    A = {}
    ARC = ["#ffffff", "#ffe2cf", "#ff9a6a"]
    ARC2 = ["#ffd9c0", "#ff8a5c", "#7a3a48"]
    # idle
    base = P(lean=9, leg_n=knee(26, 18), leg_f=knee(-22, 10), arm_n=(24, 58), two_hand=True, grip_back=6, weapon=52, ik_bend=-1, face="angry")
    fr = []
    for i in range(4):
        s = math.sin(2 * math.pi * i / 4)
        fr.append(dp(base, bob=round(s * 0.8), lean=9 + 1.3 * s, weapon=52 + 2.5 * s, arm_n=(24 + 1.5 * s, 58 + 2 * s),
                     wind=2.5 * s, htilt=1 + 1.0 * s))
    A["idle"] = dict(frames=fr, fps=6, loop=True)

    # walk: prowling
    n_th = [26, 10, -12, -24, -6, 14]
    n_bd = [22, 12, 14, 26, 44, 38]
    legs = arm_cycle_legs(n_th, n_bd, 6)
    fr = []
    for i in range(6):
        s = math.sin(2 * math.pi * i / 6)
        fr.append(P(lean=11 + 1.5 * s, leg_n=legs[i][0], leg_f=legs[i][1], arm_n=(26 + 2 * s, 58 + 3 * s),
                    two_hand=True, grip_back=6, weapon=48 + 5 * s, ik_bend=-1, wind=4 * s, face="angry"))
    A["walk"] = dict(frames=fr, fps=9, loop=True)

    A["windup"] = dict(frames=[
        P(dx=-2, lean=0, leg_n=knee(20, 22), leg_f=knee(-26, 14), arm_n=(110, 160), two_hand=True, grip_back=6, weapon=168, ik_bend=-1, htilt=-3, face="angry", wind=0),
        P(dx=-4, lean=-8, leg_n=knee(14, 30), leg_f=knee(-30, 20), arm_n=(140, 184), two_hand=True, grip_back=6, weapon=192, ik_bend=-1, htilt=-4, face="angry", wind=-4,
          fx=[dict(kind="glint", cx=-8, cy=-46, s=3, c="#ffe2cf", c2="#ff8a5c")]),
        P(dx=-5, lean=-11, leg_n=knee(12, 36), leg_f=knee(-32, 24), arm_n=(152, 194), two_hand=True, grip_back=6, weapon=202, ik_bend=-1, htilt=-5, face="angry", wind=-7,
          fx=[dict(kind="glint", cx=-10, cy=-50, s=5, c="#ffffff", c2="#ff8a5c")]),
        P(dx=-4, lean=-9, leg_n=knee(14, 34), leg_f=knee(-32, 24), arm_n=(150, 192), two_hand=True, grip_back=6, weapon=200, ik_bend=-1, htilt=-4, face="angry", wind=-5),
    ], fps=10, loop=False)

    A["attack"] = dict(frames=[
        P(dx=-4, lean=4, leg_n=knee(30, 26), leg_f=knee(-32, 12), arm_n=(88, 98), two_hand=True, grip_back=6, weapon=76, ik_bend=-1, htilt=0, face="angry", wind=6),
        P(dx=0, lean=14, leg_n=knee(40, 36), leg_f=knee(-34, 10), arm_n=(66, 60), two_hand=True, grip_back=6, weapon=44, ik_bend=-1, htilt=3, face="angry", wind=16,
          fx=[dict(kind="arc", cx=4, cy=-38, r=31, a0=-138, a1=56, w=10, c=ARC, alpha=235),
              dict(kind="arc", cx=4, cy=-38, r=25, a0=-120, a1=24, w=6, c=ARC2, alpha=160)]),
        P(dx=1, lean=20, leg_n=knee(44, 46), leg_f=knee(-36, 8), arm_n=(48, 34), two_hand=True, grip_back=6, weapon=24, ik_bend=-1, htilt=5, face="angry", wind=10,
          fx=[dict(kind="arc", cx=2, cy=-34, r=32, a0=-82, a1=74, w=8, c=ARC2, alpha=160),
              dict(kind="spark", cx=34, cy=-4, s=4, c="#fff0dc", c2="#ff8a5c")]),
        P(dx=0, lean=16, leg_n=knee(42, 40), leg_f=knee(-32, 10), arm_n=(38, 26), two_hand=True, grip_back=6, weapon=18, ik_bend=-1, htilt=3, face="angry", wind=4,
          fx=[dict(kind="dust", cx=14, cy=-3, puffs=[(0, 0, 4, "#b7c4d8"), (8, -2, 3, "#8c9ab5")])]),
    ], fps=13, loop=False)

    A["recover"] = dict(frames=[
        P(dx=0, lean=12, leg_n=knee(34, 30), leg_f=knee(-28, 12), arm_n=(30, 42), two_hand=True, grip_back=6, weapon=32, ik_bend=-1, htilt=2, wind=2),
        P(dx=-1, lean=10, leg_n=knee(28, 24), leg_f=knee(-24, 10), arm_n=(26, 54), two_hand=True, grip_back=6, weapon=48, ik_bend=-1, htilt=1, wind=0),
        dp(base),
    ], fps=10, loop=False)

    # cast: focus / killing intent
    A["cast"] = dict(frames=[
        P(dx=-2, lean=4, leg_n=knee(24, 28), leg_f=knee(-26, 14), arm_n=(80, 128), two_hand=True, grip_back=6, weapon=132, ik_bend=-1, htilt=-2, face="angry", wind=0,
          fx=[dict(kind="ring", z="back", cx=4, cy=-34, r0=15, r1=18, n=9, c=["#ff8a5c", "#ffe2cf"], alpha=120)]),
        P(dx=-3, lean=0, leg_n=knee(24, 34), leg_f=knee(-28, 16), arm_n=(96, 140), two_hand=True, grip_back=6, weapon=148, ik_bend=-1, htilt=-4, face="angry", wind=-2,
          fx=[dict(kind="ring", z="back", cx=2, cy=-38, r0=16, r1=23, n=11, c=["#ff8a5c", "#ffe2cf"], alpha=170),
              dict(kind="glint", cx=-2, cy=-48, s=4, c="#ffe2cf", c2="#ff8a5c")]),
        P(dx=-3, lean=-3, bob=-1, leg_n=knee(24, 34), leg_f=knee(-28, 16), arm_n=(104, 148), two_hand=True, grip_back=6, weapon=156, ik_bend=-1, htilt=-6, face="angry", wind=-4,
          fx=[dict(kind="ring", z="back", cx=2, cy=-40, r0=18, r1=28, n=13, c=["#ff8a5c", "#ffe2cf", "#ffffff"], alpha=210),
              dict(kind="glint", cx=-4, cy=-52, s=6, c="#ffffff", c2="#ff8a5c"),
              dict(kind="spark", z="back", cx=-18, cy=-30, s=4, c="#ffe2cf", c2="#ff8a5c")]),
        P(dx=-3, lean=3, leg_n=knee(24, 26), leg_f=knee(-26, 14), arm_n=(44, 74), two_hand=True, grip_back=6, weapon=82, ik_bend=-1, htilt=-1, wind=2),
    ], fps=10, loop=False)

    A["dash"] = dict(frames=[
        P(dx=-5, lean=22, leg_n=knee(44, 42), leg_f=knee(-38, 30), arm_n=(-30, -56), two_hand=True, grip_back=6, weapon=-30, ik_bend=1, htilt=-6, face="angry", wind=22,
          fx=[dict(kind="streak", z="back", x=-8, y=26, len=18, c="#ffb08a", alpha=160)]),
        P(dx=0, lean=32, leg_n=knee(56, 36), leg_f=knee(-52, 30), arm_n=(-38, -62), two_hand=True, grip_back=6, weapon=-38, ik_bend=1, htilt=-10, face="angry", wind=32, cloth_amp=1.5,
          fx=[dict(kind="streak", z="back", x=-6, y=20, len=28, c="#ffe2cf", alpha=190, w=2),
              dict(kind="streak", z="back", x=-8, y=32, len=24, c="#ff8a5c", alpha=170),
              dict(kind="dust", z="back", puffs=[(-40, -2, 4, "#b7c4d8"), (-48, -5, 3, "#8c9ab5")])]),
        P(dx=2, lean=24, leg_n=knee(46, 34), leg_f=knee(-38, 26), arm_n=(-30, -50), two_hand=True, grip_back=6, weapon=-28, ik_bend=1, htilt=-5, face="angry", wind=18,
          fx=[dict(kind="streak", z="back", x=-8, y=26, len=18, c="#ffb08a", alpha=140)]),
    ], fps=14, loop=False)

    A["hurt"] = dict(frames=human_hurt(70, arm_n=(44, 92), arm_f=(-58, -30), spark_c="#ff9a7a"), fps=12, loop=False)
    A["stagger"] = dict(frames=human_stagger(74, arm_n=(10, 92), arm_f=(-66, -36), spark_c="#ffe066"), fps=10, loop=False)
    dfr = human_death(70, scale=1.0, arm_hang=(44, 92), arm_f=(-58, -28), wind=-12)
    for f in dfr[2:4]:
        f["hide_weapon"] = True
    A["death"] = dict(frames=dfr, fps=8, loop=False)
    return A


def make_ronin():
    return register(dict(
        key="ronin", frame=96, origin=(0.5, 0.92), anchor=(48, 88), pal=RONIN_PAL,
        geom=base_geom(torso=19.0, thigh=11.0, shin=11.0, torso_w_top=15.0, torso_w_bot=11.0,
                       arm_w=(5.6, 5.0, 5.2, 4.2), sh_w=13.5, head_rx=7.0, head_ry=7.0),
        back=ronin_back, outfit=ronin_outfit, head=ronin_head, front=lambda d, c: None, weapon=ronin_weapon,
        anims=ronin_anims(), label="Ronin",
    ))


make_ronin()


# ============================ ARCHER (弓兵) ================================

ARCHER_PAL = dict(
    skin="#e2b48a", skin_hi="#f5d0a6", hair="#2e2a26", eye="#1a1b2e", mouth="#6e3538",
    torso="#2b4d3d", torso_hi="#3f6b55", cloak="#284a3a", cloak_dark="#17332b", cloak_hi="#3f6b52",
    pants="#3a3a30", arm="#2b4d3d", hand="#e2b48a", bracer="#6b4a32", boot="#2c2620",
    leather="#7a5236", leather_hi="#a57348", gold="#d9b45c", feather="#d9484a",
    bow="#9a6b3f", bow_grip="#3a2a24", string="#ece4d2", arrow="#d9c7a3", arrow_head="#cfd9e6",
    blade="#dbe8f4", edge="#ffffff", spirit="#ffe066",
)


def archer_back(d, ctx):
    pal = ARCHER_PAL
    # quiver on the back with fletchings peeking above the far shoulder
    S = ctx["S"]
    sh_up = ctx["up"]
    sh_f = ctx["perp"]
    q0 = add(add(S, sh_f, -5.0), sh_up, 4.0)
    q1 = add(add(ctx["P"], sh_f, -7.0), sh_up, 9.0)
    capsule(d, q0, q1, 6.4, 5.6, pal["leather"])
    capsule(d, add(q0, sh_up, 0.8), add(q1, sh_up, 0.8), 1.6, 1.4, pal["leather_hi"])
    # two cross straps
    mid = ((q0[0] + q1[0]) / 2, (q0[1] + q1[1]) / 2)
    capsule(d, add(mid, sh_f, 3.2), add(mid, sh_f, -3.2), 1.8, 1.8, pal["gold"])
    # arrows with fletching cluster above the quiver mouth
    top = add(q0, sh_up, 2.5)
    for k, off in enumerate((-2.2, 0.6, 2.8)):
        base = add(top, sh_f, off)
        tip = add(base, sh_up, 6.0 + (k % 2) * 1.5)
        line(d, base, tip, col(pal["arrow"]), 2)
        c = pal["feather"] if k != 1 else pal["gold"]
        poly(d, [add(tip, (0, -2)), add(tip, sh_f, 2.4 + (0.6 if k == 1 else 0)), add(tip, sh_up, -3.2)], c)
    # ragged green cloak billowing behind
    draw_cape(d, ctx, SPECS["archer"], start_off=2.0, n=4, seg=5.2, widths=(12, 12, 10, 8, 4),
              color_key="cloak", base_extra=-2.0)
    # hood drape shape behind the head (pointed hood)
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    tip = add(add(H, hperp, -7.5), hup, 5.0 + ctx["pose"].get("wind", 0.0) * 0.15)
    poly(d, [add(H, hperp, -9.0), tip, add(add(H, hperp, -2.0), hup, 8.0), add(H, hperp, 2.0), add(add(H, hperp, -6.0), hup, -3.5)], pal["cloak_dark"])


def archer_outfit(d, ctx):
    pal = ARCHER_PAL
    tp = ctx["torso_pt"]
    perp = ctx["perp"]
    # short hooded mantle over the shoulders
    for k, (u, w) in enumerate(((0.92, 6.6), (0.80, 6.8), (0.68, 6.2))):
        c = pal["cloak"] if k != 1 else pal["cloak_hi"]
        capsule(d, tp(u, -w), tp(u, w), 3.2, 3.2, shade(c, -0.2) if k == 2 else c)
    # indigo inner tunic V
    poly(d, [tp(0.97, 0.2), tp(0.80, 3.0), tp(0.66, 0.0), tp(0.80, -1.4)], "#26324c")
    # leather strap across chest + buckle
    capsule(d, tp(0.86, -5.2), tp(0.46, 4.6), 2.2, 2.0, pal["leather"])
    capsule(d, tp(0.88, -5.0), tp(0.48, 4.4), 0.8, 0.8, pal["leather_hi"])
    dot(d, *tp(0.68, -0.2), pal["gold"], 2)
    # belt with pouch
    capsule(d, tp(0.30, -5.4), tp(0.30, 5.4), 3.0, 3.0, pal["leather"])
    capsule(d, tp(0.34, -5.0), tp(0.34, 5.0), 1.0, 1.0, pal["leather_hi"])
    ell(d, *tp(0.22, -3.6), 2.6, 2.8, pal["leather_hi"])
    dot(d, *tp(0.22, -3.6), pal["gold"], 1)
    # cloak shoulder clasp
    q = tp(0.86, 2.8)
    ell(d, q[0], q[1], 2.0, 2.0, pal["gold"])
    # ragged leaf notch on lower torso
    poly(d, [tp(0.10, -4.0), tp(0.0, -2.0), tp(0.12, -0.4), tp(0.08, -4.5)], pal["cloak_dark"])


def archer_head(d, ctx):
    pal = ARCHER_PAL
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    rx, ry = ctx["g"]["head_rx"], ctx["g"]["head_ry"]

    def hp(u, v):
        return (H[0] + hperp[0] * u + hup[0] * v, H[1] + hperp[1] * u + hup[1] * v)

    # hood shell around the head (leaves face opening at front-right)
    ell(d, *hp(-1.2, 1.6), rx * 1.12, ry * 1.08, pal["cloak"])
    ell(d, *hp(-2.8, 2.8), rx * 0.75, ry * 0.62, pal["cloak_hi"])
    poly(d, [hp(-7.0, 6.0), hp(-3.0, 10.5), hp(2.0, 8.0), hp(-2.0, 4.0)], pal["cloak"])
    ell(d, *hp(-4.6, -1.6), rx * 0.66, ry * 0.88, pal["cloak_dark"])
    # shadowed face inside the hood
    ell(d, *hp(1.8, -0.8), rx * 0.72, ry * 0.76, "#3a2e30")
    ell(d, *hp(2.8, -1.2), rx * 0.58, ry * 0.62, pal["skin"])
    ell(d, *hp(3.8, -1.6), rx * 0.36, ry * 0.30, pal["skin_hi"])
    # hair fringe peeking out
    poly(d, [hp(0.0, 4.4), hp(4.8, 5.0), hp(4.2, 3.0), hp(2.6, 2.0), hp(1.0, 4.0), hp(-1.2, 2.4)], pal["hair"])
    # hood rim highlight
    line(d, hp(-5.5, 7.0), hp(-3.0, 9.4), col(pal["cloak_hi"]), 1)
    line(d, hp(-3.0, 9.4), hp(1.2, 7.6), col(pal["cloak_hi"]), 1)
    # feather pinned to the hood
    f0 = hp(-5.8, 6.0)
    f1 = add(f0, vec(212 + ctx["pose"].get("wind", 0.0) * 0.2, 8.5))
    nx, ny = vec(212 - 90, 1.8)
    poly(d, [(f0[0] + nx, f0[1] + ny), f1, (f0[0] - nx, f0[1] - ny)], pal["feather"])
    line(d, f0, f1, col(shade(pal["feather"], 0.35)), 1)
    # eye with sharp brow
    face = ctx["pose"].get("face", "normal")
    ex, ey = hp(3.4, -0.2)
    if face in ("hurt", "dead"):
        line(d, (ex - 1, ey - 1), (ex + 1, ey + 1), col(pal["eye"]), 1)
        line(d, (ex - 1, ey + 1), (ex + 1, ey - 1), col(pal["eye"]), 1)
    elif face == "closed":
        line(d, (ex - 1, ey + 1), (ex + 2, ey + 1), col(pal["eye"]), 1)
    else:
        rect(d, ex - 1, ey, ex + 1, ey + 1, pal["eye"])
        dot(d, ex + 1, ey, "#ffe9a0", 1)
        line(d, (ex - 2, ey - 2), (ex + 2, ey - 1), col(pal["hair"]), 1)
        line(d, (H[0] + 3, H[1] + 4), (H[0] + 5, H[1] + 4), col(pal["mouth"]), 1)
    # hood lower drape at chin
    poly(d, [hp(-2.0, -6.0), hp(1.5, -5.8), hp(4.0, -8.0), hp(0.0, -9.0)], pal["cloak_dark"])


def archer_front(d, ctx):
    # forearm guard (archer's bracer) on the bow arm
    pass


def archer_weapon(d, ctx):
    pose = ctx["pose"]
    if pose.get("hide_weapon", False):
        return
    g = ctx["grip"]
    draw_bow(d, g, ARCHER_PAL, draw_amt=pose.get("bow_draw", 0.0), arrow=pose.get("bow_arrow", False),
             angle=pose.get("bow_angle", -8.0), arrow_glow=pose.get("arrow_glow"), length=22.0)


def archer_anims():
    A = {}
    ARC = ["#ffffff", "#ffe9c8", "#ffb86a"]
    # idle 4: bow held low in front, alert
    base = P(lean=7, leg_n=knee(22, 16), leg_f=knee(-20, 10), arm_n=(34, 66), arm_f=(-4, 30), weapon=0,
             bow_angle=-10, bow_draw=0.0, bow_arrow=False)
    fr = []
    for i in range(4):
        s = math.sin(2 * math.pi * i / 4)
        fr.append(dp(base, bob=round(s * 0.8), lean=7 + 1.2 * s, arm_n=(34 + s, 66 + 1.5 * s),
                     bow_angle=-10 + 2.0 * s, wind=2.0 * s, htilt=-1 + 0.8 * s))
    A["idle"] = dict(frames=fr, fps=6, loop=True)

    # walk 6
    n_th = [24, 12, -8, -22, -6, 12]
    n_bd = [16, 10, 12, 22, 34, 28]
    legs = arm_cycle_legs(n_th, n_bd, 6)
    fr = []
    for i in range(6):
        s = math.sin(2 * math.pi * i / 6)
        fr.append(P(lean=8 + 1.2 * s, leg_n=legs[i][0], leg_f=legs[i][1], arm_n=(34, 64 + 1.5 * s), arm_f=(-2 + 12 * s, 26 + 16 * s),
                    bow_angle=-8 + 3 * s, bow_draw=0.0, bow_arrow=False, wind=4 * s))
    A["walk"] = dict(frames=fr, fps=8, loop=True)

    # windup 4: nock, draw, aim
    A["windup"] = dict(frames=[
        P(dx=-1, lean=4, leg_n=knee(22, 20), leg_f=knee(-22, 12), arm_n=(64, 78), arm_f=(42, 110), bow_angle=-6, bow_draw=0.25, bow_arrow=True, htilt=-2, face="angry"),
        P(dx=-2, lean=1, leg_n=knee(20, 26), leg_f=knee(-24, 14), arm_n=(74, 86), arm_f=(72, 148), bow_angle=-4, bow_draw=0.55, bow_arrow=True, htilt=-3, face="angry",
          fx=[dict(kind="glint", cx=24, cy=-34, s=3, c="#ffe9c8", c2="#ffb86a")]),
        P(dx=-3, lean=-2, leg_n=knee(20, 30), leg_f=knee(-26, 16), arm_n=(78, 88), arm_f=(84, 164), bow_angle=-2, bow_draw=0.9, bow_arrow=True, htilt=-4, face="angry", wind=-2,
          fx=[dict(kind="glint", cx=30, cy=-34, s=4, c="#ffffff", c2="#ffb86a"),
              dict(kind="ring", z="back", cx=10, cy=-34, r0=13, r1=16, n=8, c=["#ffb86a", "#ffe9c8"], alpha=120)]),
        P(dx=-3, lean=-2, leg_n=knee(20, 30), leg_f=knee(-26, 16), arm_n=(78, 88), arm_f=(86, 168), bow_angle=-2, bow_draw=1.0, bow_arrow=True, htilt=-4, face="angry", wind=-2,
          fx=[dict(kind="glint", cx=31, cy=-34, s=5, c="#ffffff", c2="#ffb86a"),
              dict(kind="ring", z="back", cx=10, cy=-34, r0=14, r1=19, n=8, c=["#ffb86a", "#ffe9c8"], alpha=160)]),
    ], fps=10, loop=False)

    # attack 4: release
    A["attack"] = dict(frames=[
        P(dx=-2, lean=0, leg_n=knee(20, 24), leg_f=knee(-24, 14), arm_n=(78, 88), arm_f=(70, 140), bow_angle=-2, bow_draw=0.25, bow_arrow=False, htilt=-2, face="angry", wind=2,
          fx=[dict(kind="streak", z="back", x=36, y=-34, len=24, c="#fff0d8", alpha=230, w=2),
              dict(kind="streak", z="back", x=34, y=-32, len=18, c="#ffb86a", alpha=190),
              dict(kind="spark", cx=28, cy=-34, s=5, c="#ffffff", c2="#ffb86a")]),
        P(dx=-1, lean=2, leg_n=knee(22, 20), leg_f=knee(-22, 12), arm_n=(76, 86), arm_f=(62, 122), bow_angle=-4, bow_draw=0.1, bow_arrow=False, htilt=-1, face="angry", wind=0,
          fx=[dict(kind="ring", z="back", cx=22, cy=-34, r0=4, r1=9, n=8, c=["#ffe9c8", "#ffffff"], alpha=160)]),
        P(dx=0, lean=5, leg_n=knee(22, 16), leg_f=knee(-20, 10), arm_n=(56, 76), arm_f=(36, 88), bow_angle=-6, bow_draw=0.0, bow_arrow=False, htilt=0),
        P(dx=0, lean=6, leg_n=knee(22, 16), leg_f=knee(-20, 10), arm_n=(40, 68), arm_f=(6, 40), bow_angle=-9, bow_draw=0.0, bow_arrow=False, htilt=0),
    ], fps=14, loop=False)

    A["recover"] = dict(frames=[
        P(dx=0, lean=7, leg_n=knee(22, 18), leg_f=knee(-20, 10), arm_n=(38, 66), arm_f=(0, 34), bow_angle=-9, bow_draw=0.0, bow_arrow=False, htilt=-1),
        dp(base),
        dp(base, bob=1),
    ], fps=10, loop=False)

    # cast 4: volley shot aimed high
    A["cast"] = dict(frames=[
        P(dx=-2, lean=-2, leg_n=knee(20, 24), leg_f=knee(-24, 14), arm_n=(86, 104), arm_f=(70, 146), bow_angle=-28, bow_draw=0.55, bow_arrow=True, htilt=-4, face="angry", wind=-2,
          fx=[dict(kind="ring", z="back", cx=10, cy=-38, r0=14, r1=18, n=10, c=["#ffe066", "#ffb86a"], alpha=140)]),
        P(dx=-2, lean=-5, leg_n=knee(20, 28), leg_f=knee(-24, 16), arm_n=(92, 110), arm_f=(78, 158), bow_angle=-36, bow_draw=0.85, bow_arrow=True, arrow_glow="#ffe066", htilt=-5, face="angry", wind=0,
          fx=[dict(kind="ring", z="back", cx=8, cy=-42, r0=16, r1=24, n=12, c=["#ffe066", "#ffb86a", "#ffffff"], alpha=190),
              dict(kind="glint", cx=20, cy=-52, s=5, c="#ffffff", c2="#ffe066")]),
        P(dx=-1, lean=-4, leg_n=knee(20, 26), leg_f=knee(-24, 14), arm_n=(90, 108), arm_f=(70, 142), bow_angle=-36, bow_draw=0.2, bow_arrow=False, htilt=-4, face="angry", wind=2,
          fx=[dict(kind="streak", z="back", x=26, y=-58, len=30, c="#fff8d8", alpha=230, w=2),
              dict(kind="streak", z="back", x=22, y=-52, len=22, c="#ffe066", alpha=200),
              dict(kind="spark", cx=22, cy=-50, s=6, c="#ffffff", c2="#ffe066"),
              dict(kind="ring", z="back", cx=22, cy=-50, r0=5, r1=11, n=10, c=["#ffe066", "#ffffff"], alpha=180)]),
        P(dx=-1, lean=0, leg_n=knee(22, 20), leg_f=knee(-22, 12), arm_n=(72, 86), arm_f=(48, 98), bow_angle=-20, bow_draw=0.0, bow_arrow=False, htilt=-2),
    ], fps=11, loop=False)

    # dash 3: low evasive hop with bow tucked
    A["dash"] = dict(frames=[
        P(dx=-4, lean=20, leg_n=knee(44, 44), leg_f=knee(-34, 30), arm_n=(14, 44), arm_f=(-34, -12), bow_angle=18, bow_draw=0.0, bow_arrow=False, htilt=-6, wind=20,
          fx=[dict(kind="streak", z="back", x=-8, y=28, len=16, c="#bfe6c8", alpha=150)]),
        P(air=True, dy=-8, dx=0, lean=28, leg_n=knee(52, 70), leg_f=knee(-30, 60), arm_n=(6, 40), arm_f=(-44, -26), bow_angle=26, bow_draw=0.0, bow_arrow=False, htilt=-8, wind=28, cloth_amp=1.5,
          fx=[dict(kind="streak", z="back", x=-8, y=22, len=24, c="#d8f5e0", alpha=180, w=2),
              dict(kind="streak", z="back", x=-10, y=34, len=20, c="#7fcfa6", alpha=150),
              dict(kind="leaf", items=[(-28, 4, "#7fcfa6", 3, 20), (-22, 12, "#3f8a6a", 2, 60)], alpha=220)]),
        P(dx=2, lean=18, leg_n=knee(40, 36), leg_f=knee(-30, 22), arm_n=(20, 50), arm_f=(-18, 8), bow_angle=8, bow_draw=0.0, bow_arrow=False, htilt=-4, wind=14,
          fx=[dict(kind="streak", z="back", x=-8, y=28, len=16, c="#bfe6c8", alpha=120)]),
    ], fps=14, loop=False)

    A["hurt"] = dict(frames=human_hurt(60, arm_n=(30, 74), arm_f=(-38, -10), dx=-4, lean=-16, wind=-12, spark_c="#ff9a7a"), fps=12, loop=False)
    A["stagger"] = dict(frames=human_stagger(40, arm_n=(14, 82), arm_f=(-56, -30), dx=-5, lean=-20, wind=-16, spark_c="#ffe066"), fps=10, loop=False)
    death = human_death(50, scale=1.0, arm_hang=(34, 78), arm_f=(-50, -22), wind=-12, drop_weapon=True,
                        final_fx=[dict(kind="leaf", items=[(-30, -4, "#7fcfa6", 3, 30), (-22, -8, "#d9484a", 2, -20)], alpha=230)])
    # hide bow for the first collapsing frames too (drops from hand)
    death[2]["hide_weapon"] = True
    death[3]["hide_weapon"] = True
    A["death"] = dict(frames=death, fps=8, loop=False)
    return A


def make_archer():
    return register(dict(
        key="archer", frame=96, origin=(0.5, 0.92), anchor=(48, 88), pal=ARCHER_PAL,
        geom=base_geom(torso=18.0, thigh=10.6, shin=10.6, sole=2.0, torso_w_top=14.2, torso_w_bot=10.6,
                       arm_w=(5.2, 4.8, 5.0, 4.2), sh_w=13.0, head_rx=6.8, head_ry=6.8),
        back=archer_back, outfit=archer_outfit, head=archer_head, front=archer_front, weapon=archer_weapon,
        anims=archer_anims(), label="Archer",
    ))


make_archer()


# ============================ SHINOBI (忍) =================================

SHINOBI_PAL = dict(
    skin="#d9b08c", skin_hi="#f0cba6", hair="#121826", eye="#ff4254", mouth="#6e3538",
    torso="#1d2538", torso_hi="#34425f", suit="#1b2233", suit_hi="#303c59", suit_lo="#10141f",
    teal="#2bb5b0", teal_hi="#8ff5ea", teal_lo="#156a70", pants="#171d2c", arm="#1b2233",
    hand="#d9b08c", bracer="#2bb5b0", boot="#10141f", scarf="#269aa0",
    blade="#dff5fb", edge="#ffffff", blade_sh="#86b6c8", handle="#134148", gold="#d9c27a",
    spirit="#7fe7ff", wrap="#1f8c92",
)


def draw_kunai(d, grip, wdir, length, pal, wide=3.6, handle_len=4.2, ring=True, glow=None):
    wperp = (wdir[1], -wdir[0])
    p0 = add(grip, wdir, -handle_len)
    capsule(d, p0, grip, 2.8, 3.0, pal.get("handle", "#134148"))
    # grip wrap bands
    for t in (0.3, 0.65):
        q = add(p0, wdir, handle_len * t)
        capsule(d, add(q, wperp, 1.4), add(q, wperp, -1.4), 1.0, 1.0, pal.get("teal", "#2bb5b0"))
    if ring:
        rp = add(p0, wdir, -1.4)
        d.ellipse((int(round(rp[0] - 1.8)), int(round(rp[1] - 1.8)), int(round(rp[0] + 1.8)), int(round(rp[1] + 1.8))),
                  outline=col(pal.get("gold", "#d9c27a")), width=1)
    # guard
    capsule(d, add(add(grip, wdir, 0.4), wperp, 2.0), add(add(grip, wdir, 0.4), wperp, -2.0), 1.8, 1.8, pal.get("gold", "#d9c27a"))
    # blade: asymmetrical leaf/dagger shape
    b0 = add(grip, wdir, 1.0)
    tip = add(grip, wdir, length)
    pts = [add(b0, wperp, wide * 0.5), add(add(b0, wdir, length * 0.42), wperp, wide * 0.62),
           tip, add(add(b0, wdir, length * 0.5), wperp, -wide * 0.36), add(b0, wperp, -wide * 0.5)]
    poly(d, pts, pal.get("blade", "#dff5fb"))
    # darker back half + bright cutting edge
    poly(d, [add(b0, wperp, -wide * 0.5), tip, add(add(b0, wdir, length * 0.5), wperp, -wide * 0.36)], pal.get("blade_sh", "#86b6c8"))
    line(d, add(add(b0, wdir, length * 0.1), wperp, wide * 0.45), add(tip, wdir, -1.0), col(pal.get("edge", "#ffffff")), 1)
    if glow:
        line(d, add(add(b0, wdir, length * 0.3), wperp, -wide * 0.2), add(add(b0, wdir, length * 0.8), wperp, 0.0), col(glow), 1)


def shinobi_back(d, ctx):
    # long teal scarf wrap
    draw_scarf_basic(d, ctx, SPECS["shinobi"])
    pal = SHINOBI_PAL
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    # headband tail
    start = (H[0] - 5.2, H[1] - 2.5)
    pts = ribbon_pts(start, -108.0 + ctx["pose"].get("wind", 0.0), 3.8, 3, ctx["phase"] + 0.8, 3.8, 1.1, curve=0.08)
    draw_ribbon(d, pts, [2.8, 2.6, 2.0, 1.2], [pal["teal_hi"], pal["teal"], pal["teal_lo"]])


def shinobi_outfit(d, ctx):
    pal = SHINOBI_PAL
    tp = ctx["torso_pt"]
    # crossed chest wrap (teal diagonal band)
    capsule(d, tp(0.92, -4.2), tp(0.42, 4.8), 2.8, 2.6, pal["teal"])
    capsule(d, tp(0.94, -3.8), tp(0.44, 5.0), 1.0, 1.0, pal["teal_hi"])
    capsule(d, tp(0.86, 4.4), tp(0.46, -4.6), 2.4, 2.2, pal["teal_lo"])
    # chest harness highlight
    line(d, tp(0.78, -4.0), tp(0.66, -1.0), col(pal["teal_hi"]), 1)
    # belt with buckle and pouches
    capsule(d, tp(0.26, -5.2), tp(0.26, 5.2), 3.0, 3.0, pal["suit_lo"])
    capsule(d, tp(0.30, -4.8), tp(0.30, 4.8), 1.0, 1.0, pal["teal"])
    rect(d, *[tp(0.26, 1.4)[0] - 1, tp(0.26, 1.4)[1] - 2], tp(0.26, 1.4)[0] + 2, tp(0.26, 1.4)[1] + 2, pal["gold"])
    ell(d, *tp(0.18, -3.4), 2.5, 2.8, pal["suit_hi"])
    ell(d, *tp(0.18, 3.8), 2.0, 2.4, pal["suit_hi"])
    # light shoulder pad (near)
    q = ctx["shN"]
    ell(d, q[0] - 0.4, q[1] + 1.2, 4.0, 3.0, pal["suit_hi"])
    line(d, (q[0] - 3.0, q[1] + 1.5), (q[0] + 2.6, q[1] + 1.5), col(pal["teal"]), 1)
    dot(d, q[0] - 0.4, q[1] + 0.2, pal["teal_hi"], 1)
    # hip cloth tab
    poly(d, [tp(0.20, -3.2), tp(0.02, -1.2), tp(0.12, 1.0), tp(0.22, -1.0)], pal["suit_lo"])


def shinobi_head(d, ctx):
    pal = SHINOBI_PAL
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    rx, ry = ctx["g"]["head_rx"], ctx["g"]["head_ry"]

    def hp(u, v):
        return (H[0] + hperp[0] * u + hup[0] * v, H[1] + hperp[1] * u + hup[1] * v)

    # hood / head wrap
    ell(d, *hp(-0.8, 1.2), rx * 1.06, ry * 1.08, pal["suit_hi"])
    ell(d, *hp(-2.6, 2.6), rx * 0.72, ry * 0.62, pal["suit"])
    # face opening: narrow skin band around the eyes
    poly(d, [hp(-1.6, 2.4), hp(5.6, 2.2), hp(6.0, -1.2), hp(1.0, -2.0), hp(-1.8, -0.8)], pal["skin"])
    # lower face mask (teal/dark)
    poly(d, [hp(-1.8, -0.8), hp(1.0, -2.0), hp(6.0, -1.2), hp(5.4, -5.2), hp(2.4, -6.8), hp(-1.0, -5.6), hp(-2.4, -3.4)], pal["wrap"])
    line(d, hp(1.4, -2.6), hp(5.2, -2.2), col(pal["teal_hi"]), 1)
    line(d, hp(0.8, -4.8), hp(4.8, -4.4), col(pal["teal_lo"]), 1)
    # forehead protector plate
    capsule(d, hp(0.0, 2.8), hp(4.8, 2.6), 2.6, 2.4, pal["suit_lo"])
    rect(d, *[hp(2.2, 2.4)[0] - 1, hp(2.2, 2.4)[1] - 1], hp(2.2, 2.4)[0] + 2, hp(2.2, 2.4)[1] + 1, pal["gold"])
    # red eye glint
    ex, ey = hp(3.6, 0.2)
    face = ctx["pose"].get("face", "normal")
    if face in ("hurt", "dead"):
        line(d, (ex - 1, ey - 1), (ex + 1, ey + 1), col(pal["eye"]), 1)
        line(d, (ex - 1, ey + 1), (ex + 1, ey - 1), col(pal["eye"]), 1)
    elif face == "closed":
        line(d, (ex - 1, ey + 1), (ex + 2, ey + 1), col("#1a1b2e"), 1)
    else:
        rect(d, ex - 1, ey - 1, ex + 1, ey + 1, "#6e1a2a")
        rect(d, ex, ey - 1, ex + 2, ey, pal["eye"])
        dot(d, ex + 1, ey - 1, "#ffd0d4", 1)
        line(d, (ex - 2, ey - 3), (ex + 2, ey - 2), col(pal["suit_lo"]), 1)
        # tiny glow pixel
        if face == "angry":
            dot(d, ex + 2, ey, pal["eye"], 1)
    # loose head wrap fold
    line(d, hp(-4.0, 4.4), hp(0.2, 5.0), col(pal["teal"]), 1)


def shinobi_front(d, ctx):
    pose = ctx["pose"]
    if pose.get("offhand", True) and not pose.get("two_hand", False) and not pose.get("hide_weapon", False):
        wdir2 = vec(pose.get("offhand_angle", 150.0))
        draw_kunai(d, add(ctx["handF"], wdir2, 0.5), wdir2, 15.0, SHINOBI_PAL, wide=3.0, handle_len=3.4, ring=False,
                   glow=SHINOBI_PAL["teal_hi"] if pose.get("sword_glow", 0) >= 1 else None)


def shinobi_weapon(d, ctx):
    pose = ctx["pose"]
    draw_kunai(d, ctx["grip"], ctx["wdir"], 19.0, SHINOBI_PAL, wide=3.6, handle_len=4.2, ring=True,
               glow=pose.get("blade_glow", "#8ff5ea") if pose.get("sword_glow", 0) >= 1 else None)


def shinobi_anims():
    A = {}
    ARC = ["#ffffff", "#c8fff8", "#38d6cc"]
    ARC2 = ["#c8fff8", "#38d6cc", "#176a7a"]
    # idle 4: low crouch, twin blades, scarf sway
    base = P(lean=17, leg_n=knee(38, 52), leg_f=knee(-26, 46), arm_n=(8, 46), arm_f=(-28, 8), weapon=42,
             offhand_angle=-36, htilt=-8, face="angry")
    fr = []
    for i in range(4):
        s = math.sin(2 * math.pi * i / 4)
        fr.append(dp(base, bob=round(s * 0.9), lean=17 + 1.2 * s, weapon=42 + 2.4 * s, arm_n=(8 + 1.5 * s, 46 + 2 * s),
                     offhand_angle=-36 - 2.5 * s, wind=2.5 * s, htilt=-8 + 1.0 * s))
    A["idle"] = dict(frames=fr, fps=7, loop=True)

    # walk 6: sneaking stride
    n_th = [36, 20, -4, -24, -10, 16]
    n_bd = [46, 40, 42, 54, 68, 58]
    legs = arm_cycle_legs(n_th, n_bd, 6)
    fr = []
    for i in range(6):
        s = math.sin(2 * math.pi * i / 6)
        fr.append(P(lean=24 + 1.5 * s, leg_n=legs[i][0], leg_f=legs[i][1], arm_n=(4 + 3 * s, 42 + 3 * s),
                    arm_f=(-30 - 4 * s, 4 - 3 * s), weapon=36 + 5 * s, offhand_angle=-40 - 4 * s, htilt=-10,
                    wind=4 * s, face="angry"))
    A["walk"] = dict(frames=fr, fps=9, loop=True)

    # windup 3: coil with blades drawn back
    A["windup"] = dict(frames=[
        P(dx=-2, lean=8, leg_n=knee(32, 58), leg_f=knee(-24, 40), arm_n=(80, 112), arm_f=(60, 88), weapon=112, offhand_angle=100, htilt=-6, face="angry", wind=0),
        P(dx=-4, lean=-2, leg_n=knee(26, 66), leg_f=knee(-26, 36), arm_n=(128, 176), arm_f=(98, 140), weapon=176, offhand_angle=162, htilt=-8, face="angry", wind=-4,
          fx=[dict(kind="glint", cx=-8, cy=-46, s=3, c="#c8fff8", c2="#2bb5b0")]),
        P(dx=-5, lean=-6, leg_n=knee(24, 72), leg_f=knee(-28, 34), arm_n=(144, 190), arm_f=(112, 156), weapon=192, offhand_angle=178, htilt=-8, face="angry", wind=-6,
          fx=[dict(kind="glint", cx=-10, cy=-48, s=4, c="#ffffff", c2="#2bb5b0"),
              dict(kind="glint", cx=-14, cy=-40, s=2, c="#c8fff8", c2="#2bb5b0")]),
    ], fps=12, loop=False)

    # attack 4: twin cross slash
    A["attack"] = dict(frames=[
        P(dx=-1, lean=20, leg_n=knee(42, 50), leg_f=knee(-36, 24), arm_n=(58, 50), arm_f=(-30, 0), weapon=46, offhand_angle=-34, htilt=-2, face="angry", wind=10,
          fx=[dict(kind="glint", cx=22, cy=-30, s=3, c="#ffffff", c2="#38d6cc")]),
        P(dx=1, lean=24, leg_n=knee(48, 42), leg_f=knee(-40, 16), arm_n=(66, 58), arm_f=(-42, -14), weapon=48, offhand_angle=-44, htilt=0, face="angry", wind=18, cloth_amp=1.5,
          fx=[dict(kind="arc", cx=4, cy=-36, r=28, a0=-136, a1=50, w=8, c=ARC, alpha=240),
              dict(kind="arc", cx=4, cy=-36, r=22, a0=-118, a1=22, w=5, c=ARC2, alpha=160),
              dict(kind="streak", z="back", x=-8, y=24, len=16, c="#8ff5ea", alpha=170)]),
        P(dx=-2, lean=12, leg_n=knee(36, 40), leg_f=knee(-26, 22), arm_n=(96, 128), arm_f=(32, 62), weapon=110, offhand_angle=70, htilt=-6, face="angry", wind=14, cloth_amp=1.5,
          fx=[dict(kind="arc", cx=6, cy=-34, r=29, a0=40, a1=-142, w=8, c=ARC, alpha=235),
              dict(kind="arc", cx=6, cy=-34, r=22, a0=18, a1=-110, w=5, c=ARC2, alpha=160),
              dict(kind="spark", cx=26, cy=-36, s=4, c="#ffffff", c2="#38d6cc")]),
        P(dx=0, lean=18, leg_n=knee(40, 48), leg_f=knee(-28, 34), arm_n=(24, 52), arm_f=(-26, 12), weapon=46, offhand_angle=-30, htilt=-4, face="normal", wind=6,
          fx=[dict(kind="spark", cx=14, cy=-42, s=3, c="#c8fff8", c2="#38d6cc")]),
    ], fps=17, loop=False)

    A["recover"] = dict(frames=[
        P(dx=0, lean=20, leg_n=knee(38, 50), leg_f=knee(-26, 40), arm_n=(14, 48), arm_f=(-28, 10), weapon=46, offhand_angle=-34, htilt=-6, face="angry", wind=4),
        P(dx=0, lean=18, leg_n=knee(38, 52), leg_f=knee(-26, 44), arm_n=(10, 46), arm_f=(-28, 8), weapon=42, offhand_angle=-36, htilt=-8, face="angry", wind=2),
        dp(base),
    ], fps=10, loop=False)

    # cast: charge stance (kuji-in / coiled spring)
    A["cast"] = dict(frames=[
        P(dx=-1, lean=14, leg_n=knee(36, 62), leg_f=knee(-28, 44), arm_n=(70, 112), arm_f=(48, 86), weapon=118, offhand_angle=94, htilt=-6, face="angry", wind=0, sword_glow=1,
          fx=[dict(kind="ring", z="back", cx=4, cy=-32, r0=14, r1=19, n=10, c=["#38d6cc", "#c8fff8"], alpha=130)]),
        P(dx=-2, lean=10, leg_n=knee(34, 68), leg_f=knee(-28, 42), arm_n=(82, 124), arm_f=(58, 96), weapon=130, offhand_angle=108, htilt=-7, face="angry", wind=2, sword_glow=1,
          fx=[dict(kind="ring", z="back", cx=4, cy=-34, r0=15, r1=23, n=12, c=["#38d6cc", "#c8fff8"], alpha=170),
              dict(kind="glint", cx=8, cy=-42, s=4, c="#ffffff", c2="#38d6cc")]),
        P(dx=1, lean=8, bob=-2, leg_n=knee(36, 58), leg_f=knee(-26, 40), arm_n=(92, 136), arm_f=(66, 104), weapon=140, offhand_angle=118, htilt=-8, face="angry", wind=8, sword_glow=2,
          fx=[dict(kind="ring", z="back", cx=4, cy=-36, r0=16, r1=28, n=14, c=["#38d6cc", "#c8fff8", "#ffffff"], alpha=215),
              dict(kind="glint", cx=6, cy=-48, s=6, c="#ffffff", c2="#38d6cc"),
              dict(kind="glint", cx=-10, cy=-38, s=4, c="#c8fff8", c2="#38d6cc")]),
        P(dx=0, lean=16, leg_n=knee(38, 54), leg_f=knee(-26, 44), arm_n=(30, 66), arm_f=(-18, 16), weapon=62, offhand_angle=-24, htilt=-6, face="angry", wind=4),
    ], fps=11, loop=False)

    # dash 3: stretched low run
    A["dash"] = dict(frames=[
        P(dx=-5, lean=42, leg_n=knee(62, 52), leg_f=knee(-58, 74), arm_n=(-42, -66), arm_f=(-62, -84), weapon=-46, offhand_angle=-70, htilt=-18, face="angry", wind=34, cloth_amp=1.6,
          fx=[dict(kind="streak", z="back", x=-4, y=30, len=18, c="#38d6cc", alpha=160), dict(kind="dust", z="back", puffs=[(-34, -2, 4, "#a8c0c8"), (-42, -5, 3, "#6c8a98")])]),
        P(dx=0, lean=54, leg_n=knee(72, 34), leg_f=knee(-66, 40), arm_n=(-52, -76), arm_f=(-74, -94), weapon=-54, offhand_angle=-82, htilt=-22, face="angry", wind=44, cloth_amp=1.8,
          fx=[dict(kind="streak", z="back", x=-2, y=24, len=28, c="#c8fff8", alpha=200, w=2),
              dict(kind="streak", z="back", x=-4, y=36, len=32, c="#38d6cc", alpha=180, w=2),
              dict(kind="streak", z="back", x=-6, y=46, len=18, c="#8ff5ea", alpha=140),
              dict(kind="dust", z="back", puffs=[(-42, -2, 5, "#a8c0c8"), (-52, -6, 3, "#6c8a98")])]),
        P(dx=2, lean=34, leg_n=knee(54, 44), leg_f=knee(-44, 46), arm_n=(-32, -56), arm_f=(-50, -70), weapon=-36, offhand_angle=-58, htilt=-12, face="angry", wind=28, cloth_amp=1.5,
          fx=[dict(kind="streak", z="back", x=-4, y=30, len=20, c="#38d6cc", alpha=140)]),
    ], fps=15, loop=False)

    A["hurt"] = dict(frames=human_hurt(70, arm_n=(30, 84), arm_f=(-52, -12), dx=-4, lean=-18, wind=-14, spark_c="#ff7a8a"), fps=12, loop=False)
    A["stagger"] = dict(frames=human_stagger(76, arm_n=(4, 92), arm_f=(-64, -24), dx=-5, lean=-22, wind=-18, spark_c="#ffe066"), fps=10, loop=False)
    death = human_death(70, scale=0.95, arm_hang=(30, 84), arm_f=(-52, -12), wind=-12, dust_c="#a8bcc8",
                        final_fx=[dict(kind="glint", cx=-26, cy=-6, s=2, c="#8ff5ea", c2="#2bb5b0")])
    for f in death:
        f["offhand"] = False
    A["death"] = dict(frames=death, fps=8, loop=False)
    return A


def make_shinobi():
    return register(dict(
        key="shinobi", frame=96, origin=(0.5, 0.92), anchor=(48, 88), pal=SHINOBI_PAL,
        geom=base_geom(torso=17.5, thigh=10.5, shin=10.5, sole=2.0, torso_w_top=13.6, torso_w_bot=10.2,
                       arm_l1=7.8, arm_l2=7.8, arm_w=(4.8, 4.2, 4.2, 3.4), hand_r=2.2, sh_w=12.5,
                       thigh_w=5.6, shin_w=4.6, head_rx=6.5, head_ry=6.5, foot_len=5.6, foot_h=3.0, leg_hi=False),
        back=shinobi_back, outfit=shinobi_outfit, head=shinobi_head, front=shinobi_front, weapon=shinobi_weapon,
        anims=shinobi_anims(), label="Shinobi",
    ))


make_shinobi()


# ============================ BRUTE (剛力 / 鬼) ============================

BRUTE_PAL = dict(
    skin="#c64a32", skin_hi="#ea7a4c", skin_lo="#8a2b2a", hair="#251b29", hair_hi="#4b3342", eye="#ffd24a", mouth="#3a1518",
    torso="#2c2c3e", torso_hi="#4c4f66", armor="#2c2c3e", armor_hi="#4c4f66", armor_lo="#181927",
    pants="#3a3044", arm="#c64a32", hand="#ea7a4c", bracer="#3a3c52", boot="#26202c", knee="#5a5e76",
    mask="#efe2c4", mask_lo="#b8a78c", mask_red="#b8362e", horn="#f0dcb4", horn_lo="#a8906e",
    club="#40343a", iron="#5a5e76", iron_hi="#8a90a8", stud="#d0d6e6", ember="#ff8a3c",
    belt="#8a5634", gold="#d2a050", sash="#a83a38", spirit="#ffb24a", blade="#e8eef6", edge="#ffffff", blade_sh="#9fb2c8",
)


def brute_back(d, ctx):
    pal = BRUTE_PAL
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    pose = ctx["pose"]
    # wild dark mane streaming from the head and shoulders
    wind = pose.get("wind", 0.0)
    for k, (ang, ln, w, base_off) in enumerate(((155, 13, 6, (-2, 4)), (178, 16, 6.5, (-3, 1)), (200, 13, 6, (-2, -3)),
                                               (140, 10, 5, (0, 0)), (220, 10, 5, (-3, -5)))):
        b = add(add(H, hperp, -4.0 + base_off[0]), hup, base_off[1])
        a = ang + wind * 0.3
        tip = add(b, vec(a, ln))
        nx, ny = vec(a - 90, w * 0.5)
        mid = add(add(b, vec(a, ln * 0.55)), vec(a - 90, w * 0.25))
        c = pal["hair"] if k % 2 == 0 else pal["hair_hi"] if k == 1 else shade(pal["hair"], -0.2)
        poly(d, [(b[0] + nx, b[1] + ny), (mid[0] + nx, mid[1] + ny), tip, (b[0] - nx, b[1] - ny)], c)
    # second horn (far side), darker and shorter
    h0 = add(add(H, hperp, -2.0), hup, 6.5)
    h1 = add(h0, vec(148, 6.0))
    h2 = add(h1, vec(170, 6.0))
    capsule(d, h0, h1, 4.2, 3.0, pal["horn_lo"])
    capsule(d, h1, h2, 3.0, 1.2, pal["horn_lo"])
    # ragged crimson sash tail
    a0 = add(ctx["torso_pt"](0.22, -8.0), (0, 0))
    pts = ribbon_pts(a0, -118.0 + wind, 5.0, 3, ctx["phase"], 3.4, 1.0, curve=0.05)
    draw_ribbon(d, pts, [6.5, 6.0, 5.0, 2.5], [pal["sash"], shade(pal["sash"], -0.2), pal["sash"]])


def brute_outfit(d, ctx):
    pal = BRUTE_PAL
    tp = ctx["torso_pt"]
    perp = ctx["perp"]
    # bare red belly showing under the breastplate
    poly(d, [tp(0.44, -8.5), tp(0.40, 8.0), tp(0.02, 10.5), tp(0.0, -10.0)], pal["skin"])
    ell(d, *tp(0.20, 1.5), 6.6, 5.4, pal["skin_hi"])
    line(d, tp(0.26, -3.0), tp(0.24, 4.0), col(pal["skin_lo"]), 1)
    # dark iron breastplate covering chest
    for k, (u, w, c) in enumerate(((0.93, 8.8, pal["armor_lo"]), (0.86, 9.2, pal["armor"]), (0.72, 9.0, pal["armor_hi"]),
                                   (0.58, 8.2, pal["armor"]), (0.46, 7.4, pal["armor_hi"]))):
        capsule(d, tp(u, -w), tp(u, w), 4.0, 4.0, c)
    # centre ridge and rivets
    line(d, tp(0.92, 0.0), tp(0.46, 0.4), col(pal["gold"]), 1)
    for u, w in ((0.86, 5.0), (0.72, 5.0), (0.58, 4.6)):
        dot(d, *tp(u, w), pal["gold"], 2)
    dot(d, *tp(0.72, -4.2), pal["gold"], 2)
    # thick rope belt with huge knot and hanging tassets
    capsule(d, tp(0.36, -10.4), tp(0.36, 10.4), 4.6, 4.6, pal["belt"])
    capsule(d, tp(0.41, -9.6), tp(0.41, 9.6), 1.4, 1.4, shade(pal["belt"], 0.3))
    ell(d, *tp(0.36, 2.0), 4.2, 4.0, shade(pal["belt"], 0.12))
    dot(d, *tp(0.36, 2.0), pal["belt"], 2)
    for sgn, c in ((-1, pal["armor"]), (1, pal["armor_hi"])):
        a = tp(0.30, 7.6 * sgn)
        b = (a[0] + 1.5, a[1] + 11.5)
        capsule(d, a, b, 8.6, 7.4, c)
        line(d, (a[0] - 2.4, a[1] + 4.5), (a[0] + 2.6, a[1] + 4.5), col(pal["armor_lo"]), 1)
        line(d, (a[0] - 2.0, b[1] - 3.0), (a[0] + 2.4, b[1] - 3.0), col(pal["armor_lo"]), 1)
        dot(d, a[0] + 0.6, a[1] + 2.0, pal["gold"], 2)
    # huge spiked shoulder pauldron on the near shoulder
    q = ctx["shN"]
    ell(d, q[0] - 1.5, q[1] + 2.2, 9.8, 7.6, pal["armor"])
    ell(d, q[0] - 2.0, q[1] + 0.6, 8.6, 5.2, pal["armor_hi"])
    ell(d, q[0] - 3.2, q[1] - 0.6, 4.8, 2.2, pal["iron_hi"])
    # pauldron spikes
    for off, ang, ln in ((-8.5, 220, 6.0), (-5.0, 200, 7.5), (0.5, 186, 6.2)):
        b = add(q, (off, 0.5))
        tip = add(b, vec(ang, ln))
        nx, ny = vec(ang - 90, 2.2)
        poly(d, [(b[0] + nx, b[1] + ny + 2.0), tip, (b[0] - nx, b[1] - ny + 2.0)], pal["iron"])
    # pauldron rim + gold studs
    line(d, (q[0] - 9.5, q[1] + 5.5), (q[0] + 6.0, q[1] + 5.2), col(pal["armor_lo"]), 2)
    for ox in (-6.0, -1.5, 3.0):
        dot(d, q[0] + ox, q[1] + 4.0, pal["gold"], 2)


def brute_head(d, ctx):
    pal = BRUTE_PAL
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    rx, ry = ctx["g"]["head_rx"], ctx["g"]["head_ry"]

    def hp(u, v):
        return (H[0] + hperp[0] * u + hup[0] * v, H[1] + hperp[1] * u + hup[1] * v)

    # red skin head base re-drawn under the mask (so mane frames it)
    ell(d, *hp(-2.0, 0.4), rx * 0.86, ry * 0.90, pal["skin"])
    ell(d, *hp(-3.2, 1.8), rx * 0.5, ry * 0.5, pal["skin_hi"])
    # ivory oni mask covering the face
    ell(d, *hp(1.6, -0.2), rx * 0.74, ry * 0.86, pal["mask"])
    ell(d, *hp(0.2, -2.6), rx * 0.66, ry * 0.5, pal["mask_lo"])
    ell(d, *hp(3.4, 1.0), rx * 0.42, ry * 0.42, pal["mask"])
    # red mask markings (brow / cheek)
    line(d, hp(0.4, 4.6), hp(4.4, 3.6), col(pal["mask_red"]), 2)
    line(d, hp(3.0, -1.0), hp(5.6, -2.0), col(pal["mask_red"]), 1)
    line(d, hp(-1.4, 1.0), hp(0.4, 2.6), col(pal["mask_red"]), 1)
    # eye: deep socket + glowing yellow iris
    if ctx["pose"].get("face", "normal") in ("hurt", "dead"):
        ex, ey = hp(3.0, 1.4)
        line(d, (ex - 2, ey - 2), (ex + 2, ey + 1), col(pal["eye"]), 2)
        line(d, (ex - 2, ey + 1), (ex + 2, ey - 2), col(pal["eye"]), 2)
    else:
        ex, ey = hp(3.0, 1.4)
        poly(d, [(ex - 2.6, ey - 1.4), (ex + 2.6, ey - 2.4), (ex + 2.2, ey + 1.2), (ex - 2.0, ey + 1.6)], "#2a1018")
        rect(d, ex - 1, ey - 1, ex + 2, ey + 1, pal["eye"])
        dot(d, ex + 1, ey - 1, "#fff3b0", 2)
        dot(d, ex, ey + 1, pal["ember"], 1)
        line(d, (ex - 3, ey - 4), (ex + 3, ey - 3), col(pal["mask_red"]), 1)
    # roaring mouth with fangs
    mx, my = hp(3.2, -4.0)
    rect(d, mx - 3, my - 1, mx + 3, my + 1, pal["mouth"])
    poly(d, [(mx - 3, my - 1), (mx - 2, my - 3.4), (mx - 1, my - 1)], "#fff4dc")
    poly(d, [(mx + 1, my - 1), (mx + 2.4, my - 3.2), (mx + 3, my - 1)], "#fff4dc")
    poly(d, [(mx - 2, my + 1), (mx - 1, my + 3.0), (mx + 0.4, my + 1)], "#fff4dc")
    # near horn: thick bone horn sweeping up and back from the mask brow
    h0 = hp(0.4, 4.6)
    h1 = add(h0, vec(150, 4.4))
    h2 = add(h1, vec(170, 3.8))
    h3 = add(h2, vec(188, 2.8))
    capsule(d, h0, h1, 5.2, 4.2, pal["horn"])
    capsule(d, h1, h2, 4.2, 3.0, pal["horn"])
    capsule(d, h2, h3, 3.0, 1.2, pal["horn"])
    line(d, add(h0, (1.2, -1.2)), add(h1, (1.0, -1.2)), col(shade(pal["horn"], -0.2)), 1)
    # horn base ring
    capsule(d, add(h0, (0.5, -2.4)), add(h0, (0.5, 2.4)), 1.8, 1.8, pal["mask_red"])


def brute_weapon(d, ctx):
    pose = ctx["pose"]
    glow = BRUTE_PAL["ember"] if pose.get("club_glow", 0) else None
    draw_kanabo(d, ctx["grip"], ctx["wdir"], 33.0, BRUTE_PAL, back_len=6.0, head_start=0.40, studs=5, glow=glow)


def brute_anims():
    A = {}
    ARC = ["#ffffff", "#ffe2b8", "#ff9a4c"]
    ARC2 = ["#ffd9a8", "#ff7a36", "#8a3a34"]
    # idle 4: club resting on the ground in front, heavy breathing
    base = P(dx=-5, lean=13, leg_n=knee(30, 30), leg_f=knee(-28, 24), arm_n=(26, 46), two_hand=True, grip_back=8,
             weapon=26, ik_bend=-1, htilt=2, face="angry")
    fr = []
    for i in range(4):
        s = math.sin(2 * math.pi * i / 4)
        fr.append(dp(base, bob=round(s * 1.2), lean=13 + 1.6 * s, arm_n=(26 + 1.5 * s, 46 + 2 * s), weapon=26 + 1.5 * s,
                     wind=2.5 * s, htilt=2 + 1.0 * s, club_glow=0))
    A["idle"] = dict(frames=fr, fps=5, loop=True)

    # walk 6: lumbering stomp
    n_th = [24, 12, -6, -20, -6, 12]
    n_bd = [22, 16, 18, 30, 44, 36]
    legs = arm_cycle_legs(n_th, n_bd, 6, scale=1.0)
    fr = []
    for i in range(6):
        s = math.sin(2 * math.pi * i / 6)
        fr.append(P(dx=-5, lean=13 + 1.5 * s, leg_n=legs[i][0], leg_f=legs[i][1], arm_n=(26, 46), two_hand=True,
                    grip_back=8, weapon=25 + 2 * s, ik_bend=-1, htilt=2, wind=3 * s, face="angry",
                    fx=[dict(kind="dust", z="back", cx=6, cy=-2, puffs=[(0, 0, 4, "#9aa8c0"), (8, -2, 3, "#76849c")], alpha=170)] if i in (0, 3) else []))
    A["walk"] = dict(frames=fr, fps=6, loop=True)

    # windup 4: heave club back and around
    A["windup"] = dict(frames=[
        P(dx=-8, lean=8, leg_n=knee(28, 34), leg_f=knee(-30, 22), arm_n=(40, 68), two_hand=True, grip_back=8, weapon=150, ik_bend=1, htilt=0, face="angry", wind=0),
        P(dx=-4, lean=0, leg_n=knee(24, 40), leg_f=knee(-32, 26), arm_n=(76, 108), two_hand=True, grip_back=8, weapon=-40, ik_bend=1, htilt=-2, face="angry", wind=-4,
          fx=[dict(kind="glint", cx=-10, cy=-40, s=3, c="#ffe2b8", c2="#ff9a4c")]),
        P(dx=-5, lean=-7, leg_n=knee(20, 46), leg_f=knee(-34, 30), arm_n=(86, 112), two_hand=True, grip_back=8, weapon=-88, ik_bend=1, htilt=-4, face="angry", wind=-8,
          fx=[dict(kind="glint", cx=-18, cy=-32, s=5, c="#ffffff", c2="#ff9a4c"),
              dict(kind="ring", z="back", cx=-16, cy=-28, r0=8, r1=13, n=8, c=["#ff9a4c", "#ffe2b8"], alpha=150)]),
        P(dx=-5, lean=-8, leg_n=knee(20, 48), leg_f=knee(-34, 30), arm_n=(88, 114), two_hand=True, grip_back=8, weapon=-92, ik_bend=1, htilt=-5, face="angry", wind=-6,
          fx=[dict(kind="glint", cx=-20, cy=-30, s=4, c="#ffe2b8", c2="#ff9a4c")]),
    ], fps=9, loop=False)

    # attack 4: crushing horizontal/overhead cleave
    A["attack"] = dict(frames=[
        P(dx=-5, lean=2, leg_n=knee(26, 38), leg_f=knee(-32, 22), arm_n=(72, 86), two_hand=True, grip_back=8, weapon=-36, ik_bend=1, htilt=-2, face="angry", wind=4,
          fx=[dict(kind="arc", z="back", cx=0, cy=-30, r=34, a0=-120, a1=-170, w=8, c=ARC2, alpha=150)]),
        P(dx=-10, lean=14, leg_n=knee(36, 40), leg_f=knee(-34, 14), arm_n=(38, 26), two_hand=True, grip_back=8, weapon=38, ik_bend=-1, htilt=3, face="angry", wind=16, club_glow=1, cloth_amp=1.4,
          fx=[dict(kind="arc", cx=2, cy=-32, r=37, a0=-166, a1=54, w=13, c=ARC, alpha=245),
              dict(kind="arc", cx=2, cy=-32, r=29, a0=-140, a1=26, w=8, c=ARC2, alpha=180),
              dict(kind="streak", z="back", x=-6, y=26, len=20, c="#ffb06a", alpha=170, w=2),
              dict(kind="spark", cx=30, cy=-12, s=5, c="#fff6dc", c2="#ff9a4c")]),
        P(dx=-14, lean=24, leg_n=knee(42, 54), leg_f=knee(-38, 16), arm_n=(34, 24), two_hand=True, grip_back=8, weapon=46, ik_bend=-1, htilt=7, face="angry", wind=10, club_glow=1,
          fx=[dict(kind="arc", cx=0, cy=-26, r=37, a0=-30, a1=92, w=10, c=ARC, alpha=170),
              dict(kind="dust", cx=12, cy=-4, puffs=[(0, 0, 6, "#c8d2e4"), (9, -3, 4, "#8c9ab5"), (15, 0, 3, "#aab6cc"), (-8, -2, 4, "#b7c4d8")]),
              dict(kind="spark", cx=28, cy=-4, s=6, c="#fff6dc", c2="#ff9a4c"),
              dict(kind="spark", cx=18, cy=-2, s=3, c="#ffe2b8", c2="#ff9a4c")]),
        P(dx=-9, lean=18, leg_n=knee(34, 40), leg_f=knee(-32, 20), arm_n=(26, 46), two_hand=True, grip_back=8, weapon=26, ik_bend=-1, htilt=3, face="angry", wind=4,
          fx=[dict(kind="dust", cx=10, cy=-4, puffs=[(0, 0, 4, "#9aa8c0"), (6, -2, 3, "#76849c")])]),
    ], fps=11, loop=False)

    A["recover"] = dict(frames=[
        P(dx=-11, lean=16, leg_n=knee(32, 34), leg_f=knee(-30, 22), arm_n=(30, 54), two_hand=True, grip_back=8, weapon=28, ik_bend=-1, htilt=2, face="angry", wind=2),
        dp(base, dx=-5, lean=14, weapon=28),
        dp(base),
    ], fps=8, loop=False)

    # cast 4: war roar + burning aura
    A["cast"] = dict(frames=[
        P(dx=-4, lean=10, leg_n=knee(32, 40), leg_f=knee(-32, 24), arm_n=(58, 92), two_hand=True, grip_back=8, weapon=-128, ik_bend=1, htilt=-2, face="angry", wind=0, club_glow=1,
          fx=[dict(kind="flame", z="back", cx=0, cy=-28, items=[(0, 0, [BRUTE_PAL["ember"], "#ffd24a"], 9, 18)], alpha=200)]),
        P(dx=-4, lean=4, leg_n=knee(32, 44), leg_f=knee(-34, 26), arm_n=(66, 100), two_hand=True, grip_back=8, weapon=-134, ik_bend=1, htilt=-4, face="angry", wind=2, club_glow=2,
          fx=[dict(kind="flame", z="back", cx=0, cy=-30, items=[(-10, 0, [BRUTE_PAL["ember"], "#ffd24a"], 10, 22), (10, 2, [BRUTE_PAL["ember"], "#ffd24a"], 8, 16)], alpha=230),
              dict(kind="ring", z="back", cx=2, cy=-30, r0=20, r1=27, n=14, c=["#ff9a4c", "#ffe2b8"], alpha=190)]),
        P(dx=-3, lean=0, bob=-1, leg_n=knee(32, 46), leg_f=knee(-34, 26), arm_n=(70, 104), two_hand=True, grip_back=8, weapon=-138, ik_bend=1, htilt=-6, face="angry", wind=4, club_glow=2,
          fx=[dict(kind="flame", z="back", cx=0, cy=-34, items=[(-14, 0, [BRUTE_PAL["ember"], "#ffd24a"], 11, 26), (0, -2, ["#ffd24a", "#fff3b0"], 10, 20), (14, 2, [BRUTE_PAL["ember"], "#ffd24a"], 9, 20)], alpha=240),
              dict(kind="ring", z="back", cx=2, cy=-34, r0=22, r1=34, n=16, c=["#ff9a4c", "#ffe2b8", "#ffffff"], alpha=220),
              dict(kind="burst", z="back", cx=2, cy=-36, r=16, n=8, c=["#ffe2b8", "#ff9a4c"], alpha=210)]),
        P(dx=-4, lean=9, leg_n=knee(32, 38), leg_f=knee(-32, 24), arm_n=(52, 84), two_hand=True, grip_back=8, weapon=-40, ik_bend=1, htilt=-1, face="angry", wind=2, club_glow=1),
    ], fps=9, loop=False)

    # dash 3: bull rush
    A["dash"] = dict(frames=[
        P(dx=-10, lean=26, leg_n=knee(40, 44), leg_f=knee(-38, 26), arm_n=(4, 176), two_hand=True, grip_back=8, weapon=62, ik_bend=-1, htilt=0, face="angry", wind=18, cloth_amp=1.5,
          fx=[dict(kind="dust", z="back", cx=-12, cy=-2, puffs=[(-28, 0, 5, "#b7c4d8"), (-36, -4, 4, "#8c9ab5")])]),
        P(dx=-13, lean=36, leg_n=knee(52, 40), leg_f=knee(-48, 28), arm_n=(-4, 178), two_hand=True, grip_back=8, weapon=58, ik_bend=-1, htilt=4, face="angry", wind=28, cloth_amp=1.7,
          fx=[dict(kind="streak", z="back", x=-8, y=20, len=26, c="#ffe2b8", alpha=190, w=2),
              dict(kind="streak", z="back", x=-10, y=32, len=22, c="#ff9a4c", alpha=170),
              dict(kind="dust", z="back", cx=-10, cy=-2, puffs=[(-32, 0, 6, "#c8d2e4"), (-42, -4, 4, "#8c9ab5"), (-26, -6, 3, "#aab6cc")])]),
        P(dx=-11, lean=24, leg_n=knee(42, 38), leg_f=knee(-36, 24), arm_n=(6, 172), two_hand=True, grip_back=8, weapon=58, ik_bend=-1, htilt=2, face="angry", wind=16, cloth_amp=1.4,
          fx=[dict(kind="dust", z="back", cx=-10, cy=-2, puffs=[(-28, 0, 4, "#b7c4d8")])]),
    ], fps=11, loop=False)

    A["hurt"] = dict(frames=human_hurt(150, arm_n=(28, 74), arm_f=(40, 64), dx=-2, lean=-10, wind=-8, spark_c="#ffb06a"), fps=10, loop=False)
    stg = human_stagger(100, arm_n=(2, 44), arm_f=(20, 40), dx=-5, lean=-14, wind=-10, spark_c="#ffe066")
    stg[0]["arm_n"] = (-10, -30)
    stg[0]["weapon"] = 80
    stg[2]["arm_n"] = (-14, -36)
    stg[2]["weapon"] = 95
    stg[2]["dx"] = -6
    A["stagger"] = dict(frames=stg, fps=8, loop=False)
    dfr = human_death(152, scale=1.28, arm_hang=(28, 74), arm_f=(40, 58), wind=-10, dust_c="#b7c4d8",
                      arm_lying=(160, 150), arm_f_lying=(140, 145), spark_c="#ffb06a",
                      final_fx=[dict(kind="glint", cx=-28, cy=-10, s=4, c="#ffe2b8", c2="#ff9a4c")])
    for f in dfr[2:4]:
        f["hide_weapon"] = True
    dfr[3]["arm_n"] = (150, 190)
    dfr[3]["arm_f"] = (130, 170)
    for f in dfr[4:6]:
        f["py"] = -20.0
        f["dx"] = -8.0
        f["leg_n"] = knee(55, 95)
        f["leg_f"] = knee(70, 120)
        f["arm_n"] = (160, 150)
        f["arm_f"] = (140, 145)
        f["hide_weapon"] = True
    dfr[5]["py"] = -19.0
    A["death"] = dict(frames=dfr, fps=7, loop=False)
    return A


def make_brute():
    return register(dict(
        key="brute", frame=96, origin=(0.5, 0.92), anchor=(48, 88), pal=BRUTE_PAL,
        geom=base_geom(torso=26.5, thigh=14.5, shin=14.0, sole=3.0, arm_l1=11.5, arm_l2=11.5,
                       arm_w=(9.5, 8.5, 8.5, 7.0), hand_r=4.2, hip_split=4.0, sh_w=25.0, sh_near=0.20, sh_far=0.30,
                       sh_y=2.5, torso_w_bot=21.0, torso_w_top=27.0, torso_bulge=3.5, thigh_w=11.0, shin_w=9.0,
                       head_rx=9.0, head_ry=8.3, head_off=2.2, foot_len=9.0, foot_h=4.5, neck_w=8.0, neck=2.5,
                       leg_hi=False, knee_guard=True, arm_hi=False),
        back=brute_back, outfit=brute_outfit, head=brute_head, front=lambda d, c: None, weapon=brute_weapon,
        anims=brute_anims(), outline=(24, 12, 22), label="Brute",
    ))


make_brute()


# ============================ SOHEI (僧兵) =================================

SOHEI_PAL = dict(
    skin="#e6b68c", skin_hi="#f7d3aa", hair="#2a2028", eye="#1a1826", mouth="#6e3538",
    torso="#d9862f", torso_hi="#f2b253", robe="#d9862f", robe_lo="#a85a24", robe_hi="#f2b253",
    kasaya="#8f4a26", kasaya_hi="#c2743a", inner="#f0e2c8", pants="#e0cba4", arm="#d9862f", hand="#e6b68c",
    bracer="#f0e2c8", boot="#3a2c2a", wrap="#eee7d8", wrap_lo="#b7b0a4", beads="#5a3a2c", gold="#e2b85c",
    shaft="#6f4a32", shaft_hi="#9a7048", blade="#e8f0f8", edge="#ffffff", spirit="#ffe066",
)


def sohei_back(d, ctx):
    pal = SOHEI_PAL
    pose = ctx["pose"]
    tp = ctx["torso_pt"]
    ph = ctx["phase"]
    wind = pose.get("wind", 0.0)
    # back panel of the saffron robe (behind the legs)
    a0 = tp(0.16, -4.8)
    pts = ribbon_pts(a0, -9.0 + wind * 0.55, 4.2, 4, ph * 0.8, 2.2, 0.85, curve=0.03)
    draw_ribbon(d, pts, [9.5, 9.5, 9.0, 8.0, 5.5], [pal["robe_lo"], pal["robe"], pal["robe"], pal["robe_lo"], pal["robe"]])
    # lighter hem trim
    for i in range(1, 3):
        line(d, add(pts[i], (-2.4, 0)), add(pts[i + 1], (-2.2, 0)), col(pal["robe_hi"]), 1)
    # white head-wrap knot tails
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    start = add(add(H, hperp, -5.8), hup, 2.8)
    for k, (off, ln, ang) in enumerate(((0.0, 3.6, -112.0), (1.6, 3.0, -100.0))):
        pts = ribbon_pts(add(start, (0, off)), ang + wind + k * 6, ln, 3, ph + 0.6 + k * 1.3, 3.2, 1.05, curve=0.07)
        draw_ribbon(d, pts, [3.4, 3.2, 2.6, 1.4], [pal["wrap"], pal["wrap_lo"], pal["wrap"]])
    # little prayer bead string hanging from the back hand side
    ell(d, start[0], start[1], 2.4, 2.2, pal["wrap"])


def sohei_outfit(d, ctx):
    pal = SOHEI_PAL
    tp = ctx["torso_pt"]
    perp = ctx["perp"]
    # front panel of the robe hanging from the sash
    p0 = tp(0.30, -0.5)
    b0 = (p0[0] + 6.5, p0[1] + 15.0)
    poly(d, [(p0[0] - 5.2, p0[1]), (p0[0] + 5.4, p0[1]), (p0[0] + 7.0, p0[1] + 13.0), (p0[0] - 5.2, p0[1] + 11.0)], pal["robe"])
    poly(d, [(p0[0] + 1.4, p0[1] + 1.0), (p0[0] + 5.0, p0[1] + 1.0), (p0[0] + 6.2, p0[1] + 12.0), (p0[0] + 2.2, p0[1] + 11.4)], pal["robe_hi"])
    # darker fold + hem
    line(d, (p0[0] - 2.0, p0[1] + 2.0), (p0[0] - 2.2, p0[1] + 9.0), col(pal["robe_lo"]), 1)
    line(d, (p0[0] - 5.2, p0[1] + 11.0), (p0[0] + 7.0, p0[1] + 13.0), col(pal["robe_lo"]), 2)
    # white under-robe collar crossing
    for sgn, c in ((1, "#fffaf0"), (-1, pal["inner"])):
        a = tp(0.94, -4.4 * sgn - 0.8)
        b = tp(0.62, -0.2 * sgn)
        c2 = tp(0.36, 1.6 * sgn)
        capsule(d, a, b, 3.0, 2.6, c)
        capsule(d, b, c2, 2.6, 2.4, c)
    # kasaya (monk's robe) diagonal band across the torso
    capsule(d, tp(0.92, -5.2), tp(0.42, 5.2), 5.2, 4.8, pal["kasaya"])
    capsule(d, tp(0.94, -4.4), tp(0.46, 5.8), 1.2, 1.2, pal["kasaya_hi"])
    for u, v in ((0.82, -2.8), (0.70, 0.2), (0.56, 3.0)):
        q = tp(u, v)
        line(d, (q[0] - 2.2, q[1] - 1.6), (q[0] + 1.8, q[1] + 1.8), col(pal["robe_lo"]), 1)
    # sash / belt
    capsule(d, tp(0.32, -5.8), tp(0.32, 5.8), 3.2, 3.2, pal["robe_lo"])
    capsule(d, tp(0.36, -5.3), tp(0.36, 5.3), 1.0, 1.0, pal["gold"])
    # prayer beads necklace (large wooden beads with a gold master bead)
    bead_pts = [tp(0.90, -3.6), tp(0.80, -4.8), tp(0.66, -3.6), tp(0.57, -1.0), tp(0.58, 1.8), tp(0.68, 3.8), tp(0.82, 3.4)]
    for k, q in enumerate(bead_pts):
        c = pal["gold"] if k == 3 else pal["beads"]
        ell(d, q[0], q[1], 2.0, 2.0, c)
        dot(d, q[0] - 0.6, q[1] - 0.8, shade(c, 0.38), 1)
    # small gold shoulder ring
    q = ctx["shN"]
    line(d, (q[0] - 3.4, q[1] + 1.6), (q[0] + 2.6, q[1] + 1.6), col(pal["gold"]), 1)


def sohei_head(d, ctx):
    pal = SOHEI_PAL
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    rx, ry = ctx["g"]["head_rx"], ctx["g"]["head_ry"]

    def hp(u, v):
        return (H[0] + hperp[0] * u + hup[0] * v, H[1] + hperp[1] * u + hup[1] * v)

    # white head wrap (turban) covering hair and crown
    ell(d, *hp(-0.8, 2.4), rx * 1.05, ry * 0.88, pal["wrap"])
    ell(d, *hp(-2.6, 3.6), rx * 0.68, ry * 0.56, "#fffaf0")
    ell(d, *hp(-3.4, -0.4), rx * 0.62, ry * 0.72, pal["wrap_lo"])
    # face opening
    ell(d, *hp(2.0, -1.0), rx * 0.76, ry * 0.74, pal["skin"])
    ell(d, *hp(3.3, -1.4), rx * 0.48, ry * 0.40, pal["skin_hi"])
    # wrap folds
    line(d, hp(-4.2, 4.6), hp(2.2, 5.4), col(pal["wrap_lo"]), 1)
    line(d, hp(-5.2, 1.4), hp(-1.0, 4.6), col(pal["wrap_lo"]), 1)
    line(d, hp(1.2, 5.4), hp(4.6, 3.6), col("#ffffff"), 1)
    # forehead band / knot
    capsule(d, hp(-4.8, 2.2), hp(4.2, 2.4), 2.4, 2.2, pal["gold"])
    dot(d, hp(2.2, 2.4)[0], hp(2.2, 2.4)[1], pal["robe_lo"], 1)
    # determined eye
    face = ctx["pose"].get("face", "normal")
    ex, ey = hp(3.4, -0.2)
    if face in ("hurt", "dead"):
        line(d, (ex - 1, ey - 1), (ex + 1, ey + 1), col(pal["eye"]), 1)
        line(d, (ex - 1, ey + 1), (ex + 1, ey - 1), col(pal["eye"]), 1)
    elif face == "closed":
        line(d, (ex - 1, ey + 1), (ex + 2, ey + 1), col(pal["eye"]), 1)
    else:
        rect(d, ex - 1, ey, ex + 1, ey + 1, pal["eye"])
        dot(d, ex + 1, ey, "#ffe9b0", 1)
        line(d, (ex - 2, ey - 2), (ex + 2, ey - 1), col(pal["hair"]), 1)
        mx, my = hp(4.3, -3.4)
        line(d, (mx - 1, my + (1 if face == "angry" else 0)), (mx + 1, my + (1 if face == "angry" else 0)), col(pal["mouth"]), 1)
    # chin strap
    line(d, hp(-3.6, -3.0), hp(1.0, -6.2), col(pal["wrap_lo"]), 1)


def sohei_weapon(d, ctx):
    draw_staff(d, ctx["grip"], ctx["wdir"], 26.5, SOHEI_PAL, top="ring", shaft_key="shaft", back_len=14.0)


def sohei_anims():
    A = {}
    ARC = ["#ffffff", "#ffeec0", "#ffb45c"]
    ARC2 = ["#ffe2a8", "#f09a44", "#8a4a2a"]
    # idle: staff upright
    base = P(lean=4, leg_n=knee(20, 12), leg_f=knee(-18, 8), arm_n=(30, 58), two_hand=True, grip_back=8, weapon=177, ik_bend=-1)
    fr = []
    for i in range(4):
        s = math.sin(2 * math.pi * i / 4)
        fr.append(dp(base, bob=round(s * 0.8), lean=4 + 1.0 * s, arm_n=(30 + s, 58 + 1.5 * s), weapon=177 + 1.2 * s,
                     wind=1.5 * s, htilt=-1 + 0.8 * s))
    A["idle"] = dict(frames=fr, fps=6, loop=True)

    # walk 6
    n_th = [22, 10, -8, -20, -4, 12]
    n_bd = [14, 10, 12, 22, 34, 28]
    legs = arm_cycle_legs(n_th, n_bd, 6)
    fr = []
    for i in range(6):
        s = math.sin(2 * math.pi * i / 6)
        fr.append(P(lean=4 + 1.2 * s, leg_n=legs[i][0], leg_f=legs[i][1], arm_n=(30, 58), two_hand=True, grip_back=8,
                    weapon=176 - 1.6 * s, ik_bend=-1, wind=3 * s,
                    fx=[dict(kind="spark", z="back", cx=-4, cy=-52, s=1, c="#ffe9b0", c2="#e2b85c", alpha=170)] if i in (1, 4) else []))
    A["walk"] = dict(frames=fr, fps=8, loop=True)

    A["windup"] = dict(frames=[
        P(dx=-2, lean=-2, leg_n=knee(18, 18), leg_f=knee(-24, 14), arm_n=(18, 48), two_hand=True, grip_back=9, weapon=164, ik_bend=-1, htilt=-2, face="angry", wind=0),
        P(dx=-4, lean=-6, leg_n=knee(14, 26), leg_f=knee(-28, 18), arm_n=(-4, 28), two_hand=True, grip_back=9, weapon=104, ik_bend=-1, htilt=-3, face="angry", wind=-4,
          fx=[dict(kind="spark", cx=-6, cy=-30, s=3, c="#ffe9b0", c2="#e2b85c")]),
        P(dx=-6, lean=-9, leg_n=knee(12, 32), leg_f=knee(-30, 20), arm_n=(-16, 14), two_hand=True, grip_back=9, weapon=96, ik_bend=-1, htilt=-4, face="angry", wind=-7,
          fx=[dict(kind="glint", cx=16, cy=-28, s=4, c="#ffffff", c2="#e2b85c"),
              dict(kind="spark", cx=6, cy=-36, s=3, c="#ffe9b0", c2="#e2b85c")]),
        P(dx=-5, lean=-7, leg_n=knee(12, 30), leg_f=knee(-30, 20), arm_n=(-12, 18), two_hand=True, grip_back=9, weapon=97, ik_bend=-1, htilt=-3, face="angry", wind=-5,
          fx=[dict(kind="spark", cx=10, cy=-32, s=2, c="#ffe9b0", c2="#e2b85c")]),
    ], fps=10, loop=False)

    A["attack"] = dict(frames=[
        P(dx=-5, lean=2, leg_n=knee(24, 24), leg_f=knee(-30, 12), arm_n=(-4, 20), two_hand=True, grip_back=9, weapon=88, ik_bend=-1, htilt=0, face="angry", wind=4),
        P(dx=-6, lean=14, leg_n=knee(38, 34), leg_f=knee(-34, 10), arm_n=(30, 22), two_hand=True, grip_back=9, weapon=62, ik_bend=-1, htilt=3, face="angry", wind=14,
          fx=[dict(kind="arc", cx=0, cy=-38, r=32, a0=-140, a1=52, w=10, c=ARC, alpha=240),
              dict(kind="arc", cx=0, cy=-38, r=26, a0=-120, a1=22, w=6, c=ARC2, alpha=170),
              dict(kind="glint", cx=26, cy=-34, s=5, c="#ffffff", c2="#e2b85c")]),
        P(dx=-7, lean=20, leg_n=knee(42, 44), leg_f=knee(-36, 10), arm_n=(34, 24), two_hand=True, grip_back=9, weapon=58, ik_bend=-1, htilt=5, face="angry", wind=8,
          fx=[dict(kind="arc", cx=-2, cy=-34, r=32, a0=-70, a1=80, w=8, c=ARC2, alpha=160),
              dict(kind="spark", cx=30, cy=-4, s=4, c="#fff0d0", c2="#e2b85c")]),
        P(dx=-5, lean=10, leg_n=knee(30, 26), leg_f=knee(-26, 12), arm_n=(12, 36), two_hand=True, grip_back=9, weapon=78, ik_bend=-1, htilt=1, face="angry", wind=4),
    ], fps=12, loop=False)

    A["recover"] = dict(frames=[
        P(dx=-2, lean=6, leg_n=knee(24, 20), leg_f=knee(-22, 12), arm_n=(20, 48), two_hand=True, grip_back=9, weapon=128, ik_bend=-1, htilt=0, wind=2),
        P(dx=-1, lean=5, leg_n=knee(22, 16), leg_f=knee(-20, 10), arm_n=(26, 54), two_hand=True, grip_back=8, weapon=160, ik_bend=-1, htilt=0, wind=0),
        dp(base),
    ], fps=9, loop=False)

    # cast 4: sutra chant, staff raised, golden halo
    A["cast"] = dict(frames=[
        P(dx=-1, lean=0, leg_n=knee(20, 22), leg_f=knee(-22, 14), arm_n=(52, 80), two_hand=True, grip_back=8, weapon=166, ik_bend=-1, htilt=-2, face="angry", wind=0,
          fx=[dict(kind="ring", z="back", cx=4, cy=-38, r0=14, r1=19, n=10, c=["#ffe066", "#fff0c0"], alpha=140)]),
        P(dx=0, lean=-4, leg_n=knee(22, 26), leg_f=knee(-24, 16), arm_n=(68, 92), two_hand=True, grip_back=8, weapon=170, ik_bend=-1, htilt=-4, face="angry", wind=2,
          fx=[dict(kind="ring", z="back", cx=4, cy=-40, r0=17, r1=24, n=12, c=["#ffe066", "#fff0c0"], alpha=180),
              dict(kind="glint", z="back", cx=2, cy=-52, s=4, c="#ffffff", c2="#e2b85c")]),
        P(dx=0, lean=-5, bob=-2, leg_n=knee(22, 26), leg_f=knee(-24, 16), arm_n=(72, 96), two_hand=True, grip_back=8, weapon=171, ik_bend=-1, htilt=-6, face="angry", wind=4,
          fx=[dict(kind="ring", z="back", cx=4, cy=-42, r0=20, r1=30, n=14, c=["#ffe066", "#fff0c0", "#ffffff"], alpha=225),
              dict(kind="glint", z="back", cx=2, cy=-54, s=7, c="#ffffff", c2="#ffe066"),
              dict(kind="spark", z="back", cx=-16, cy=-34, s=5, c="#fff0c0", c2="#ffe066"),
              dict(kind="spark", z="back", cx=18, cy=-38, s=4, c="#fff0c0", c2="#ffe066")]),
        P(dx=0, lean=2, leg_n=knee(20, 20), leg_f=knee(-22, 14), arm_n=(50, 76), two_hand=True, grip_back=8, weapon=172, ik_bend=-1, htilt=-1, wind=2),
    ], fps=9, loop=False)

    A["dash"] = dict(frames=[
        P(dx=-5, lean=18, leg_n=knee(40, 42), leg_f=knee(-34, 20), arm_n=(-10, 16), two_hand=True, grip_back=9, weapon=76, ik_bend=-1, htilt=-4, face="angry", wind=16,
          fx=[dict(kind="streak", z="back", x=-8, y=26, len=18, c="#ffd28a", alpha=160)]),
        P(dx=0, lean=28, leg_n=knee(52, 38), leg_f=knee(-46, 22), arm_n=(-16, 6), two_hand=True, grip_back=9, weapon=72, ik_bend=-1, htilt=-8, face="angry", wind=26, cloth_amp=1.4,
          fx=[dict(kind="streak", z="back", x=-6, y=22, len=26, c="#fff0c0", alpha=190, w=2),
              dict(kind="streak", z="back", x=-8, y=34, len=22, c="#ffb45c", alpha=170),
              dict(kind="dust", z="back", puffs=[(-38, -2, 4, "#b7c4d8"), (-46, -5, 3, "#8c9ab5")])]),
        P(dx=0, lean=22, leg_n=knee(44, 36), leg_f=knee(-34, 22), arm_n=(-12, 10), two_hand=True, grip_back=9, weapon=76, ik_bend=-1, htilt=-4, face="angry", wind=14,
          fx=[dict(kind="streak", z="back", x=-8, y=28, len=18, c="#ffd28a", alpha=130)]),
    ], fps=13, loop=False)

    A["hurt"] = dict(frames=human_hurt(176, arm_n=(20, 64), arm_f=(34, 44), dx=-3, lean=-10, wind=-10, spark_c="#ffb06a"), fps=12, loop=False)
    A["stagger"] = dict(frames=human_stagger(170, arm_n=(8, 70), arm_f=(14, 36), dx=-4, lean=-16, wind=-12, spark_c="#ffe066"), fps=10, loop=False)
    dfr = human_death(168, scale=1.02, arm_hang=(24, 68), arm_f=(36, 42), wind=-10, dust_c="#d4c8b8",
                      final_fx=[dict(kind="spark", cx=-26, cy=-6, s=3, c="#ffe9b0", c2="#e2b85c")])
    for f in dfr[2:4]:
        f["hide_weapon"] = True
    for f in dfr[4:6]:
        f["py"] = -11.0
    A["death"] = dict(frames=dfr, fps=8, loop=False)
    return A


def make_sohei():
    return register(dict(
        key="sohei", frame=96, origin=(0.5, 0.92), anchor=(48, 88), pal=SOHEI_PAL,
        geom=base_geom(torso=20.5, thigh=11.2, shin=11.2, sole=2.0, torso_w_top=15.5, torso_w_bot=12.5,
                       arm_l1=8.2, arm_l2=8.2, arm_w=(6.4, 5.8, 6.0, 5.2), hand_r=2.4, sh_w=14.0,
                       head_rx=7.2, head_ry=7.2, foot_len=5.4, foot_h=3.0, leg_hi=False, arm_hi=False,
                       bracer=False),
        back=sohei_back, outfit=sohei_outfit, head=sohei_head, front=lambda d, c: None, weapon=sohei_weapon,
        anims=sohei_anims(), label="Sohei",
    ))


make_sohei()


# ============================ ONMYOJI (陰陽師) =============================

ONMYO_PAL = dict(
    skin="#e3d8e0", skin_hi="#f5eef2", hair="#2a2438", hair_hi="#514a72", eye="#ff4d7a", mouth="#7a4a6a",
    torso="#ece8f0", torso_hi="#ffffff", robe="#ece8f0", robe_sh="#b9b6d2", robe_deep="#8a86b0",
    indigo="#2c2f6a", indigo_hi="#4a50a0", hat="#1c1c33", hat_hi="#3a3a60", gold="#e8c878",
    pants="#2a2c56", arm="#ece8f0", hand="#e3d8e0", sash="#7a3a8a", magic="#b45cff", magic_hi="#e0b8ff",
    crimson="#ff4d7a", paper="#f2e6c8", orb="#c77dff", orb_hi="#ffd6ff", boot="#1c1c33",
)


def draw_fan(d, grip, wdir, pal, radius=11.0, spread=74.0, glow=None, open_amt=1.0):
    wperp = (wdir[1], -wdir[0])
    sp = spread * open_amt

    def sect(r, half):
        pts = [grip]
        n = 8
        for i in range(n + 1):
            ang = math.radians(lerp(-half, half, i / n))
            dx = wdir[0] * math.cos(ang) + wperp[0] * math.sin(ang)
            dy = wdir[1] * math.cos(ang) + wperp[1] * math.sin(ang)
            pts.append((grip[0] + dx * r, grip[1] + dy * r))
        return pts

    # fan body with indigo outer rim, paper interior
    poly(d, sect(radius, sp * 0.5), pal.get("indigo", "#2c2f6a"))
    poly(d, sect(radius - 2.2, sp * 0.46), pal.get("paper", "#f2e6c8"))
    # rising sun disc
    c0 = add(grip, wdir, radius * 0.62)
    ell(d, c0[0], c0[1], radius * 0.22, radius * 0.22, pal.get("crimson", "#ff4d7a"))
    ell(d, c0[0] + 0.8, c0[1] - 0.8, radius * 0.10, radius * 0.10, pal.get("gold", "#e8c878"))
    # ribs
    for k in range(-2, 3):
        ang = math.radians(sp * 0.5 * k / 2.6)
        dirx = wdir[0] * math.cos(ang) + wperp[0] * math.sin(ang)
        diry = wdir[1] * math.cos(ang) + wperp[1] * math.sin(ang)
        p1 = (grip[0] + dirx * (radius - 2.6), grip[1] + diry * (radius - 2.6))
        line(d, grip, p1, col(pal.get("indigo_hi", "#4a50a0")), 1)
    # pivot cap and tassel
    ell(d, grip[0], grip[1], 2.2, 2.2, pal.get("gold", "#e8c878"))
    t0 = add(grip, wdir, -1.5)
    t1 = add(t0, wdir, -3.2)
    capsule(d, t0, t1, 2.0, 1.2, pal.get("crimson", "#ff4d7a"))
    if glow:
        for k in (0, 1):
            ang = math.radians(sp * 0.5 * (1 if k == 0 else -1))
            dx = wdir[0] * math.cos(ang) + wperp[0] * math.sin(ang)
            dy = wdir[1] * math.cos(ang) + wperp[1] * math.sin(ang)
            line(d, add(grip, (dx, dy), radius * 0.35), add(grip, (dx, dy), radius - 2.0), col(glow), 1)


def onmyoji_robe_bell(d, ctx, pal, top_extra=0.0):
    P0 = ctx["P"]
    tp = ctx["torso_pt"]
    ph = ctx["phase"]
    wind = ctx["pose"].get("wind", 0.0)
    top = tp(0.30, 0.0)
    bottom_y = ctx["ay"] - 2.0
    if top[1] + 6 > bottom_y:
        bottom_y = top[1] + 6
    h = bottom_y - top[1]
    sway = 2.0 * math.sin(ph * 0.9)
    w_top = 7.5
    w_bot = 15.0 + 1.5 * math.sin(ph * 0.7 + 0.5)
    # main bell shape
    left = [(top[0] - w_top, top[1]), (top[0] - (w_top + w_bot) * 0.55, top[1] + h * 0.5), (top[0] - w_bot + sway * 0.5, bottom_y)]
    right = [(top[0] + w_top, top[1]), (top[0] + (w_top + w_bot) * 0.55, top[1] + h * 0.5), (top[0] + w_bot + sway, bottom_y)]
    # wavy hem
    hem = []
    n = 6
    for i in range(n + 1):
        t = i / n
        hx_ = lerp(left[-1][0], right[-1][0], t)
        hy_ = bottom_y + (1.4 if i % 2 == 0 else 0.0) + (0.6 if i % 2 == 1 else -0.3)
        hem.append((hx_, hy_))
    poly(d, left + hem + right[::-1], pal["robe"])
    # shaded back fold
    poly(d, [top, left[1], left[2], hem[1], hem[0], left[-1]], pal["robe_sh"])
    # indigo hem band
    hb = [(p[0], p[1] - 3.6) for p in hem]
    poly(d, hb + hem[::-1], pal["indigo"])
    # indigo front panel stripe
    poly(d, [(top[0] + 1.0, top[1] + 2), (top[0] + 5.0, top[1] + 3), (right[2][0] - 3.0, bottom_y), (right[2][0] - 8.5, bottom_y)], pal["indigo"])
    line(d, (top[0] + 3.0, top[1] + 5), (right[2][0] - 5.8, bottom_y - 2), col(pal["indigo_hi"]), 1)
    # fold lines
    line(d, (top[0] - 2.5, top[1] + 5), (left[2][0] + 4.0, bottom_y - 1), col(pal["robe_sh"]), 1)
    line(d, (top[0] + 0.6, top[1] + 8), (top[0] - 2.0 + sway, bottom_y - 2), col(pal["robe_deep"]), 1)
    # gold accents at hem
    for t in (0.22, 0.5, 0.78):
        px = lerp(left[-1][0], right[-1][0], t) + sway * 0.5
        dot(d, px, bottom_y - 1, pal["gold"], 1)


def onmyoji_back(d, ctx):
    pal = ONMYO_PAL
    pose = ctx["pose"]
    ph = ctx["phase"]
    wind = pose.get("wind", 0.0)
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    # long dark hair trailing behind
    start = add(add(H, hperp, -4.8), hup, 2.0)
    for k, (off, ln, ang) in enumerate(((0.0, 4.6, -108.0), (2.0, 4.0, -96.0))):
        pts = ribbon_pts(add(start, (0, off)), ang + wind + k * 5, ln, 4, ph * 0.9 + k * 0.9, 2.8, 0.95, curve=0.06)
        draw_ribbon(d, pts, [3.8, 3.6, 3.2, 2.6, 1.4], [pal["hair"], pal["hair"], pal["hair_hi"] if k == 0 else pal["hair"], pal["hair"]])
    # floating paper talismans orbiting behind the sorcerer
    spread = pose.get("tali_spread", 1.0)
    items = []
    orbits = [(-15, -44, 5, 0.0, 24.0), (15, -58, 4, 1.7, -18.0), (-9, -26, 0, 3.1, 40.0)]
    for ox, oy, r, phs, ang in orbits:
        px = ox * spread + math.sin(ph * 0.9 + phs) * 3.5
        py = oy + math.cos(ph * 0.8 + phs) * 3.0
        items.append((px, py, pal["paper"], ang + math.sin(ph + phs) * 12))
    # draw larger talismans here (body layer, so they get the dark outline)
    for px, py, pc, ang in items:
        cx0, cy0 = ctx["ax"] + px, ctx["ay"] + py
        r = math.radians(ang)
        ca, sa = math.cos(r), math.sin(r)
        w2, h2 = 3.0, 4.2
        pts = [(cx0 - ca * w2 + sa * h2, cy0 - sa * w2 - ca * h2), (cx0 + ca * w2 + sa * h2, cy0 + sa * w2 - ca * h2),
               (cx0 + ca * w2 - sa * h2, cy0 + sa * w2 + ca * h2), (cx0 - ca * w2 - sa * h2, cy0 - sa * w2 + ca * h2)]
        poly(d, pts, pc)
        # ink stroke marks
        line(d, (cx0 + sa * 2.0, cy0 - ca * 2.0), (cx0 - sa * 2.0, cy0 + ca * 2.0), col(pal["crimson"]), 1)
        line(d, (cx0 - ca * 1.4 + sa * 0.6, cy0 - sa * 1.4 - ca * 0.6), (cx0 + ca * 0.6 + sa * 1.2, cy0 + sa * 0.6 - ca * 1.2), col(pal["indigo"]), 1)


def onmyoji_outfit(d, ctx):
    pal = ONMYO_PAL
    tp = ctx["torso_pt"]
    # long flowing robe bell (covers the hidden legs)
    onmyoji_robe_bell(d, ctx, pal)
    # wide crossed collar (indigo trim over white)
    for sgn, c in ((1, pal["indigo"]), (-1, pal["indigo_hi"])):
        a = tp(0.94, -4.6 * sgn - 1.0)
        b = tp(0.62, -0.2 * sgn)
        c2 = tp(0.20, 2.0 * sgn)
        capsule(d, a, b, 3.4, 3.0, c)
        capsule(d, b, c2, 3.0, 2.6, c)
    poly(d, [tp(0.96, 0.0), tp(0.80, 3.0), tp(0.56, 0.0), tp(0.80, -1.4)], pal["robe_deep"])
    # crimson cord + tassel at waist
    capsule(d, tp(0.34, -6.2), tp(0.34, 6.2), 2.8, 2.8, pal["sash"])
    capsule(d, tp(0.38, -5.8), tp(0.38, 5.8), 0.9, 0.9, pal["crimson"])
    ell(d, *tp(0.33, 2.6), 2.6, 2.6, pal["gold"])
    dot(d, *tp(0.33, 2.6), pal["crimson"], 2)
    # tassel (shortens when the robe collapses so it never digs into the floor)
    q = add(tp(0.32, 2.6), (0, 3))
    tl = 5.0 if ctx["P"][1] < ctx["ay"] - 12.0 else 1.6
    line(d, q, add(q, (0.1 * tl, tl)), col(pal["crimson"]), 1)
    dot(d, q[0] + 0.1 * tl, q[1] + tl + 0.2, pal["gold"], 2)
    # shoulder ornament (gold star / pentagram-like diamond) on the near chest
    q = tp(0.76, 3.2)
    poly(d, [(q[0], q[1] - 3), (q[0] + 2, q[1]), (q[0], q[1] + 3), (q[0] - 2, q[1])], pal["gold"])
    dot(d, q[0], q[1], pal["indigo"], 1)
    # shadow fold on far side of torso
    line(d, tp(0.86, -5.6), tp(0.34, -6.0), col(pal["robe_sh"]), 1)


def onmyoji_head(d, ctx):
    pal = ONMYO_PAL
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    rx, ry = ctx["g"]["head_rx"], ctx["g"]["head_ry"]

    def hp(u, v):
        return (H[0] + hperp[0] * u + hup[0] * v, H[1] + hperp[1] * u + hup[1] * v)

    # hair framing the pale face
    ell(d, *hp(-1.4, 1.2), rx * 1.02, ry * 0.98, pal["hair"])
    ell(d, *hp(1.4, -0.8), rx * 0.80, ry * 0.76, pal["skin"])
    ell(d, *hp(3.0, -1.4), rx * 0.48, ry * 0.40, pal["skin_hi"])
    # bangs and side locks
    poly(d, [hp(-4.4, 3.6), hp(3.8, 4.6), hp(4.4, 2.4), hp(2.4, 2.8), hp(1.2, 1.2), hp(0.2, 3.0), hp(-1.8, 1.4), hp(-4.6, 0.4)], pal["hair"])
    poly(d, [hp(-1.2, 1.2), hp(0.8, 1.6), hp(0.2, -4.2), hp(-1.8, -1.2)], pal["hair"])
    line(d, hp(-2.6, 4.6), hp(1.2, 5.0), col(pal["hair_hi"]), 1)
    # tall eboshi hat (black, leaning forward at the tip)
    poly(d, [hp(-5.6, 5.2), hp(-6.2, 12.5), hp(-4.2, 19.0), hp(-0.6, 22.0), hp(2.8, 19.6), hp(5.0, 13.0), hp(5.6, 5.6), hp(0.0, 7.4)], pal["hat"])
    poly(d, [hp(-4.6, 6.2), hp(-5.0, 12.0), hp(-3.2, 17.6), hp(-0.8, 19.6), hp(0.6, 12.0), hp(1.2, 6.6)], pal["hat_hi"])
    # gold hat band with crimson jewel
    capsule(d, hp(-5.8, 6.8), hp(5.8, 6.6), 2.6, 2.6, pal["gold"])
    ell(d, *hp(2.6, 6.8), 2.0, 2.0, pal["crimson"])
    dot(d, *hp(2.6, 6.8), "#ffd0d8", 1)
    line(d, hp(-0.6, 10.0), hp(-2.6, 17.0), col(pal["hat_hi"]), 1)
    # eye: narrow, slit-pupil, faintly glowing
    face = ctx["pose"].get("face", "normal")
    ex, ey = hp(3.4, -0.2)
    if face in ("hurt", "dead"):
        line(d, (ex - 1, ey - 1), (ex + 1, ey + 1), col(pal["indigo"]), 1)
        line(d, (ex - 1, ey + 1), (ex + 1, ey - 1), col(pal["indigo"]), 1)
    elif face == "closed":
        line(d, (ex - 1, ey + 1), (ex + 2, ey + 1), col(pal["indigo"]), 1)
    else:
        line(d, (ex - 2, ey), (ex + 2, ey), col(pal["indigo"]), 1)
        dot(d, ex, ey, pal["eye"], 2)
        dot(d, ex + 1, ey, "#ffd0dc", 1)
        line(d, (ex - 2, ey + 2), (ex + 2, ey + 2), col(pal["robe_sh"]), 1)
        # small smile / smirk
        mx, my = hp(4.2, -3.6)
        line(d, (mx - 1, my + (1 if face == "angry" else 0)), (mx + 1, my), col(pal["mouth"]), 1)


def onmyoji_front(d, ctx):
    pal = ONMYO_PAL
    pose = ctx["pose"]
    orb = pose.get("orb", 0.0)
    if orb > 0:
        # magical orb hovering above the far hand
        cx, cy = add(ctx["handF"], (0.0, -3.0))
        r = orb
        # alpha glow halo by solid rings
        ell(d, cx, cy, r + 2.0, r + 2.0, shade(pal["magic"], -0.35))
        ell(d, cx, cy, r + 0.6, r + 0.6, pal["magic"])
        ell(d, cx, cy, r - 0.8, r - 0.8, pal["orb"])
        ell(d, cx - r * 0.25, cy - r * 0.25, r * 0.42, r * 0.42, pal["orb_hi"])
        dot(d, cx - r * 0.35, cy - r * 0.35, "#ffffff", 2)


def onmyoji_weapon(d, ctx):
    pose = ctx["pose"]
    draw_fan(d, ctx["grip"], ctx["wdir"], ONMYO_PAL, radius=11.0, spread=74.0,
             glow=ONMYO_PAL["magic_hi"] if pose.get("sword_glow", 0) >= 1 else None)


def onmyoji_anims():
    A = {}
    ARC = ["#f2e6ff", "#c77dff", "#ff5c8a"]
    def base_pose(**kw):
        d = P(py=-9, lean=4, leg_n=knee(16, 36), leg_f=knee(-14, 30), arm_n=(20, 58), arm_f=(-6, 34),
              weapon=54, htilt=-1, face="normal")
        d.update(kw)
        return d

    # idle 4: floating, fan in front, talismans orbiting
    base = base_pose()
    fr = []
    for i in range(4):
        s = math.sin(2 * math.pi * i / 4)
        fr.append(dp(base, py=-9 + round(s * 1.1), lean=4 + 1.0 * s, arm_n=(20 + 1.5 * s, 58 + 2 * s),
                     weapon=54 + 2.5 * s, arm_f=(-6 - 1.5 * s, 34 + 2 * s), wind=2.0 * s, htilt=-1 + 1.0 * s))
    A["idle"] = dict(frames=fr, fps=6, loop=True)

    # walk 6: gliding
    fr = []
    for i in range(6):
        s = math.sin(2 * math.pi * i / 6)
        fr.append(base_pose(py=-9 + round(s * 1.0), dx=round(1.0 * s), lean=7 + 2.0 * s,
                            leg_n=knee(16 + 6 * s, 34), leg_f=knee(-14 - 6 * s, 28), arm_n=(24 + 3 * s, 60 + 4 * s),
                            weapon=58 + 4 * s, arm_f=(-10, 30 + 4 * s), htilt=-3, wind=5 * s))
    A["walk"] = dict(frames=fr, fps=8, loop=True)

    # windup 4: fan raised, talismans gather
    A["windup"] = dict(frames=[
        base_pose(dx=-1, py=-10, lean=0, arm_n=(66, 108), arm_f=(20, 64), weapon=110, htilt=-2, face="angry", wind=0,
                  fx=[dict(kind="ring", z="back", cx=4, cy=-40, r0=16, r1=20, n=10, c=["#b45cff", "#e0b8ff"], alpha=120)]),
        base_pose(dx=-2, py=-10, lean=-3, arm_n=(86, 128), arm_f=(40, 84), weapon=130, htilt=-3, face="angry", wind=-2,
                  fx=[dict(kind="ring", z="back", cx=4, cy=-42, r0=18, r1=25, n=12, c=["#b45cff", "#e0b8ff"], alpha=170),
                      dict(kind="spark", z="back", cx=-12, cy=-52, s=3, c="#ffd6ff", c2="#b45cff")]),
        base_pose(dx=-2, py=-11, bob=-1, lean=-5, arm_n=(100, 142), arm_f=(54, 98), weapon=144, htilt=-4, face="angry", wind=-4, sword_glow=2,
                  fx=[dict(kind="ring", z="back", cx=4, cy=-44, r0=20, r1=30, n=14, c=["#b45cff", "#e0b8ff", "#ffffff"], alpha=220),
                      dict(kind="glint", cx=6, cy=-52, s=5, c="#ffffff", c2="#b45cff"),
                      dict(kind="spark", z="back", cx=-16, cy=-48, s=4, c="#ffd6ff", c2="#b45cff")]),
        base_pose(dx=-2, py=-11, lean=-4, arm_n=(98, 140), arm_f=(52, 96), weapon=142, htilt=-3, face="angry", wind=-3, sword_glow=2,
                  fx=[dict(kind="ring", z="back", cx=4, cy=-44, r0=18, r1=25, n=12, c=["#b45cff", "#e0b8ff"], alpha=180)]),
    ], fps=10, loop=False)

    # attack 4: fan sweeps, purple-crimson crescent projectile
    A["attack"] = dict(frames=[
        base_pose(dx=-1, py=-10, lean=-2, arm_n=(88, 124), arm_f=(30, 76), weapon=132, htilt=-2, face="angry", wind=2),
        base_pose(dx=1, py=-9, lean=12, arm_n=(64, 60), arm_f=(40, 58), weapon=56, htilt=2, face="angry", wind=14, sword_glow=1,
                  fx=[dict(kind="arc", cx=26, cy=-38, r=15, a0=-64, a1=64, w=9, c=ARC, alpha=245),
                      dict(kind="arc", cx=12, cy=-36, r=28, a0=-50, a1=46, w=7, c=["#e0b8ff", "#b45cff", "#5a2a9a"], alpha=150),
                      dict(kind="talisman", items=[(30, -52, "#f2e6c8", 22), (34, -26, "#f2e6c8", -18)], alpha=240),
                      dict(kind="spark", cx=34, cy=-36, s=5, c="#ffffff", c2="#ff5c8a")]),
        base_pose(dx=2, py=-9, lean=16, arm_n=(46, 34), arm_f=(26, 44), weapon=34, htilt=4, face="angry", wind=10,
                  fx=[dict(kind="arc", cx=32, cy=-36, r=17, a0=-40, a1=70, w=7, c=ARC, alpha=165),
                      dict(kind="streak", z="back", x=-8, y=30, len=18, c="#b45cff", alpha=150),
                      dict(kind="spark", cx=36, cy=-28, s=3, c="#ffd6ff", c2="#ff5c8a")]),
        base_pose(dx=0, py=-9, lean=7, arm_n=(26, 56), arm_f=(-2, 36), weapon=50, htilt=0, face="normal", wind=4),
    ], fps=13, loop=False)

    A["recover"] = dict(frames=[
        base_pose(dx=0, py=-9, lean=7, arm_n=(24, 56), arm_f=(-4, 34), weapon=52, htilt=0, wind=2),
        dp(base, arm_n=(22, 58)),
        dp(base),
    ], fps=10, loop=False)

    # cast 4: summon orb between raised hands, magic circle
    A["cast"] = dict(frames=[
        base_pose(dx=-1, py=-10, lean=0, arm_n=(74, 112), arm_f=(80, 110), weapon=112, htilt=-3, face="angry", wind=0, orb=2.5,
                  fx=[dict(kind="ring", z="back", cx=2, cy=-34, r0=20, r1=24, n=12, c=["#b45cff", "#e0b8ff"], alpha=140)]),
        base_pose(dx=-1, py=-11, lean=-2, arm_n=(92, 132), arm_f=(98, 132), weapon=128, htilt=-5, face="angry", wind=0, orb=4.0,
                  fx=[dict(kind="ring", z="back", cx=2, cy=-36, r0=22, r1=29, n=14, c=["#b45cff", "#e0b8ff"], alpha=180),
                      dict(kind="talisman", items=[(-18, -48, "#f2e6c8", 30), (20, -52, "#f2e6c8", -24), (-8, -22, "#f2e6c8", 8)], alpha=250)]),
        base_pose(dx=0, py=-13, bob=-1, lean=-4, arm_n=(102, 142), arm_f=(108, 144), weapon=136, htilt=-7, face="angry", wind=2, orb=6.0, sword_glow=2,
                  fx=[dict(kind="ring", z="back", cx=2, cy=-38, r0=25, r1=37, n=16, c=["#b45cff", "#e0b8ff", "#ffffff"], alpha=230),
                      dict(kind="burst", z="back", cx=2, cy=-40, r=19, n=10, c=["#e0b8ff", "#b45cff"], alpha=220),
                      dict(kind="talisman", items=[(-22, -52, "#f2e6c8", 36), (24, -56, "#f2e6c8", -30), (-10, -20, "#f2e6c8", 12), (18, -18, "#f2e6c8", -8)], alpha=255),
                      dict(kind="spark", cx=16, cy=-56, s=5, c="#ffffff", c2="#ff5c8a")]),
        base_pose(dx=0, py=-10, lean=2, arm_n=(64, 102), arm_f=(60, 94), weapon=104, htilt=-2, face="angry", wind=0, orb=1.5),
    ], fps=10, loop=False)

    # dash 3: shadow-step glide
    A["dash"] = dict(frames=[
        base_pose(dx=-5, py=-10, lean=20, arm_n=(2, 38), arm_f=(-36, -12), weapon=28, htilt=-10, face="angry", wind=28, cloth_amp=1.6,
                   fx=[dict(kind="streak", z="back", x=-6, y=26, len=20, c="#b45cff", alpha=160)]),
        base_pose(dx=0, py=-12, lean=28, arm_n=(-12, 24), arm_f=(-46, -26), weapon=12, htilt=-14, face="angry", wind=36, cloth_amp=1.8, tali_spread=1.3,
                  fx=[dict(kind="streak", z="back", x=-4, y=20, len=28, c="#e0b8ff", alpha=200, w=2),
                      dict(kind="streak", z="back", x=-6, y=32, len=30, c="#b45cff", alpha=180, w=2),
                      dict(kind="talisman", items=[(-34, -34, "#f2e6c8", 66), (-26, -46, "#f2e6c8", 48)], alpha=210)]),
        base_pose(dx=2, py=-10, lean=16, arm_n=(8, 44), arm_f=(-22, 2), weapon=40, htilt=-6, face="angry", wind=22, cloth_amp=1.4,
                  fx=[dict(kind="streak", z="back", x=-6, y=28, len=18, c="#b45cff", alpha=130)]),
    ], fps=14, loop=False)

    # hurt 2
    A["hurt"] = dict(frames=[
        base_pose(dx=-4, py=-8, lean=-18, leg_n=knee(26, 44), leg_f=knee(-12, 34), arm_n=(54, 100), arm_f=(-58, -28), weapon=110, htilt=-14, face="hurt", wind=-14, tali_spread=1.15,
                  fx=[dict(kind="spark", cx=8, cy=-40, s=5, c="#ffffff", c2="#ff8ab0"), dict(kind="streak", z="back", x=-2, y=24, len=14, c="#e0b8ff", alpha=200, w=2)]),
        base_pose(dx=-7, py=-6, lean=-25, leg_n=knee(30, 48), leg_f=knee(-14, 36), arm_n=(32, 72), arm_f=(-66, -42), weapon=136, htilt=-18, face="hurt", wind=-22, hdx=-1, tali_spread=1.35,
                  fx=[dict(kind="spark", cx=2, cy=-38, s=3, c="#ffd0e0", c2="#ff8ab0")]),
    ], fps=12, loop=False)

    # stagger 3
    A["stagger"] = dict(frames=[
        base_pose(dx=-3, py=-8, lean=-12, leg_n=knee(24, 44), leg_f=knee(-12, 34), arm_n=(36, 82), arm_f=(-48, -14), weapon=96, htilt=-10, face="hurt", wind=-10, tali_spread=1.2,
                  fx=[dict(kind="spark", cx=0, cy=-46, s=5, c="#ffffff", c2="#e0b8ff")]),
        base_pose(dx=-5, py=-6, lean=-22, leg_n=knee(30, 54), leg_f=knee(-14, 38), arm_n=(14, 102), arm_f=(-66, -38), weapon=124, htilt=-20, face="hurt", wind=-18, hdx=-1, hdy=1, tali_spread=1.4,
                  fx=[dict(kind="spark", cx=-4, cy=-48, s=7, c="#ffffff", c2="#e0b8ff"),
                      dict(kind="ring", cx=-2, cy=-44, r0=8, r1=12, n=8, c=["#e0b8ff", "#ffffff"], alpha=220),
                      dict(kind="talisman", items=[(-24, -30, "#f2e6c8", 32), (20, -54, "#f2e6c8", -42)], alpha=220)]),
        base_pose(dx=-2, py=-8, lean=-6, leg_n=knee(22, 42), leg_f=knee(-14, 32), arm_n=(30, 76), arm_f=(-30, 6), weapon=80, htilt=-8, face="hurt", wind=-6, tali_spread=1.2,
                  fx=[dict(kind="spark", cx=-6, cy=-42, s=3, c="#ffffff", c2="#e0b8ff")]),
    ], fps=10, loop=False)

    # death 6: sinks, robe collapses, talismans scatter
    A["death"] = dict(frames=[
        base_pose(dx=-3, py=-8, lean=-16, arm_n=(48, 94), arm_f=(-54, -24), weapon=108, htilt=-12, face="hurt", wind=-12, tali_spread=1.15,
                  fx=[dict(kind="spark", cx=8, cy=-40, s=4, c="#ffffff", c2="#ff8ab0")]),
        base_pose(dx=-4, py=-6, lean=-4, leg_n=knee(24, 44), leg_f=knee(-12, 34), arm_n=(30, 64), arm_f=(-38, -10), weapon=80, htilt=-4, face="hurt", wind=-6, tali_spread=1.25),
        base_pose(dx=-2, py=-4, lean=24, leg_n=knee(40, 70), leg_f=knee(8, 60), arm_n=(16, 40), arm_f=(-10, 20), weapon=44, htilt=10, face="hurt", wind=0, tali_spread=1.35, hide_weapon=True,
                  fx=[dict(kind="talisman", items=[(-20, -26, "#f2e6c8", 44), (14, -34, "#f2e6c8", -36)], alpha=220)]),
        base_pose(dx=0, py=-3, lean=52, leg_n=knee(56, 94), leg_f=knee(30, 86), arm_n=(96, 78), arm_f=(66, 70), weapon=66, htilt=18, face="dead", wind=6, tali_spread=1.5, hide_weapon=True,
                  fx=[dict(kind="talisman", items=[(-34, -14, "#f2e6c8", 68), (24, -18, "#f2e6c8", -54)], alpha=230)]),
        base_pose(dx=2, py=-3, lean=72, leg_n=knee(40, 86), leg_f=knee(14, 78), arm_n=(100, 78), arm_f=(70, 68), weapon=82, htilt=12, face="dead", wind=8, tali_spread=1.6, hide_weapon=True,
                  fx=[dict(kind="dust", cx=22, cy=-5, puffs=[(0, 0, 5, "#b8b0d0"), (12, -2, 4, "#8a86aa"), (-12, -1, 4, "#d0c8e8")]),
                      dict(kind="talisman", items=[(-26, -8, "#f2e6c8", 76), (20, -8, "#f2e6c8", -70), (6, -12, "#f2e6c8", 20)], alpha=235),
                      dict(kind="glint", cx=26, cy=-2, s=3, c="#e0b8ff", c2="#b45cff")]),
        base_pose(dx=2, py=-3, lean=74, leg_n=knee(42, 88), leg_f=knee(16, 80), arm_n=(98, 76), arm_f=(68, 66), weapon=82, htilt=10, face="dead", wind=6, tali_spread=1.6, hide_weapon=True,
                  fx=[dict(kind="talisman", items=[(-28, -6, "#f2e6c8", 80), (22, -6, "#f2e6c8", -74)], alpha=180)]),
    ], fps=8, loop=False)
    return A


def make_onmyoji():
    return register(dict(
        key="onmyoji", frame=96, origin=(0.5, 0.92), anchor=(48, 88), pal=ONMYO_PAL,
        geom=base_geom(torso=21.0, thigh=10.0, shin=10.0, sole=0.0, torso_w_top=15.5, torso_w_bot=13.0,
                       arm_l1=9.0, arm_l2=9.0, arm_w=(6.2, 6.6, 7.0, 8.6), hand_r=2.4, sh_w=14.5,
                       head_rx=6.8, head_ry=7.0, foot_len=4.0, foot_h=2.0, leg_hi=False, arm_hi=False, leg_wrap=False),
        back=onmyoji_back, outfit=onmyoji_outfit, head=onmyoji_head, front=onmyoji_front, weapon=onmyoji_weapon,
        anims=onmyoji_anims(), label="Onmyoji", outline=(16, 12, 30), legs=False,
    ))


make_onmyoji()


# ============================ BOSS GEOMETRY ================================

def boss_geom(**kw):
    g = base_geom(
        thigh=20.0, shin=20.0, sole=3.0, torso=34.0, neck=3.0, arm_l1=14.0, arm_l2=14.0,
        arm_w=(7.4, 6.6, 6.4, 5.2), hand_r=3.2, hip_split=2.4, sh_w=22.0, sh_near=0.14, sh_far=0.30,
        sh_y=2.5, torso_w_bot=17.0, torso_w_top=24.0, torso_bulge=0.0, thigh_w=8.5, shin_w=7.5,
        head_rx=8.6, head_ry=9.0, head_off=2.0, foot_len=7.0, foot_h=4.0, neck_w=5.6, leg_hi=True, arm_hi=True,
    )
    g.update(kw)
    return g


def boss_anchor(kw=None):
    d = dict(dx=0.0, dy=0.0, py=-16.0, air=False)
    return d


# ==================== BOSS 1: AOARASHI (竹林の主・青嵐) ====================

AO_PAL = dict(
    skin="#e8ddd0", skin_hi="#f8f0e6", hair="#122030", hair_hi="#2c4c64", eye="#0e1a24", mouth="#5a4a50",
    torso="#1c7c86", torso_hi="#36b9b4", haori="#1c7c86", haori_hi="#58d6cb", haori_lo="#114b5c", under="#12303e",
    pants="#143442", arm="#1c7c86", hand="#e8ddd0", bracer="#12303e", boot="#102838", knee="#2a9aa0",
    scarf="#54e6cf", ribbon_a="#7ff0dd", ribbon_b="#3fc9b8", ribbon_c="#3fbf8f", ribbon_light="#d6fff6",
    mask="#f2eadc", mask_lo="#c2b8a8", mask_mark="#2aa39d", horn="#e0eee6", horn_lo="#93b4ac", gold="#e8c878",
    blade="#e8fbff", edge="#ffffff", blade_sh="#9fd0dc", handle="#123842", spirit="#8fe7ff", sash="#e8c878",
    wind="#62e0c8", leaf="#3fbf8f", leaf_hi="#a8f5c8",
)


def ao_back(d, ctx):
    pal = AO_PAL
    pose = ctx["pose"]
    ph = ctx["phase"]
    wind = pose.get("wind", 0.0)
    amp = 1.0 * pose.get("cloth_amp", 1.0)
    # swirling wind ribbons (3, far to near)
    specs = (
        (-18.0, 6.2, 6, 0.2, [pal["ribbon_c"], pal["ribbon_b"], pal["ribbon_a"]]),
        (14.0, 5.8, 6, 2.1, [pal["ribbon_b"], pal["ribbon_a"], pal["ribbon_c"]]),
        (38.0, 4.8, 5, 4.0, [pal["ribbon_light"], pal["ribbon_a"], pal["ribbon_b"]]),
    )
    nk = add(add(ctx["N"], ctx["perp"], -5.0), ctx["up"], 0.0)
    for off, seg, n, phs, cols in specs:
        pts = ribbon_pts(add(nk, (0, 2.0)), -108.0 + wind + off, seg, n, ph * 1.15 + phs, 7.0 * amp, 0.95, curve=0.06)
        draw_ribbon(d, pts, [3.2, 3.4, 3.2, 3.0, 2.8, 2.4, 2.0, 1.4], cols, tip=False)
    # haori coat tails (two big teal panels)
    tp = ctx["torso_pt"]
    for k, (s_off, a0, ln, w0) in enumerate(((0.0, -132.0, 6.8, 15.0), (2.6, -120.0, 5.8, 12.0))):
        start = tp(0.74, -7.0 - s_off)
        pts = ribbon_pts(start, a0 + wind * 0.6, ln, 4, ph * 0.85 + k * 1.4, 5.0 * amp, 0.8, curve=-0.035)
        cols = [pal["haori_lo"], pal["haori"], pal["torso_hi"] if k == 0 else pal["haori"], pal["haori"], pal["haori_hi"]]
        draw_ribbon(d, pts, [w0, w0 + 2, w0 + 1, w0 - 1, 4.0], cols)
        # light trim along lower edge
        for i in range(1, 4):
            line(d, add(pts[i], (0.5, 3.6)), add(pts[i + 1], (0.0, 3.2)), col(pal["haori_hi"] if k == 0 else pal["torso_hi"]), 1)
    # wild dark hair streaming behind
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    hair_root = add(add(H, hperp, -6.0), hup, 4.0)
    for k, (ang, ln, w) in enumerate(((158, 15, 6.0), (176, 18, 6.5), (198, 15, 5.5), (140, 11, 5.0), (214, 11, 5.0))):
        a = ang + wind * 0.35
        b = hair_root
        tip = add(b, vec(a, ln))
        nx, ny = vec(a - 90, w * 0.5)
        mid = add(add(b, vec(a, ln * 0.5)), vec(a - 90, 2.0))
        c = pal["hair"] if k % 2 == 0 else pal["hair_hi"] if k == 1 else shade(pal["hair"], -0.2)
        poly(d, [(b[0] + nx, b[1] + ny), (mid[0] + nx, mid[1] + ny), tip, (mid[0] - nx, mid[1] - ny), (b[0] - nx, b[1] - ny)], c)
    # far horn
    h0 = add(add(H, hperp, -1.5), hup, 8.0)
    h1 = add(h0, vec(146, 5.0))
    h2 = add(h1, vec(168, 4.6))
    capsule(d, h0, h1, 4.6, 3.4, pal["horn_lo"])
    capsule(d, h1, h2, 3.4, 1.4, pal["horn_lo"])


def ao_outfit(d, ctx):
    pal = AO_PAL
    tp = ctx["torso_pt"]
    perp = ctx["perp"]
    # dark under-robe V
    poly(d, [tp(0.96, 0.0), tp(0.80, 4.0), tp(0.50, 0.0), tp(0.80, -2.0)], pal["under"])
    # bright haori lapels
    for sgn, c in ((1, pal["haori_hi"]), (-1, pal["torso_hi"])):
        a = tp(0.94, -5.4 * sgn - 1.0)
        b = tp(0.60, -0.2 * sgn)
        c2 = tp(0.26, 2.4 * sgn)
        capsule(d, a, b, 4.2, 3.6, c)
        capsule(d, b, c2, 3.6, 3.0, c)
    # inner light kimono collar lines
    capsule(d, tp(0.93, -3.6), tp(0.66, -0.5), 2.2, 2.0, "#dff7f0")
    capsule(d, tp(0.92, 3.2), tp(0.66, -0.2), 2.2, 2.0, "#bfe8de")
    # gold sash with teal cord
    capsule(d, tp(0.30, -8.0), tp(0.30, 8.0), 5.0, 5.0, pal["gold"])
    capsule(d, tp(0.36, -7.4), tp(0.36, 7.4), 1.6, 1.6, shade(pal["gold"], 0.36))
    capsule(d, tp(0.25, -7.4), tp(0.25, 7.4), 2.0, 2.0, pal["ribbon_b"])
    ell(d, *tp(0.30, 3.2), 3.6, 3.6, pal["ribbon_a"])
    dot(d, *tp(0.30, 3.2), pal["gold"], 2)
    # leaf-pattern hem panel on the haori front
    poly(d, [tp(0.24, -8.0), tp(0.10, -6.6), tp(0.0, -1.0), tp(0.12, 2.0), tp(0.20, -2.0)], pal["haori_lo"])
    for u, v in ((0.82, -4.6), (0.70, 5.0), (0.54, 4.4)):
        q = tp(u, v)
        _leaf_shape(d, q[0], q[1], 3.0, 35 if v < 0 else -35, pal["ribbon_c"], pal["ribbon_light"])
    # shoulder leaf epaulette
    q = ctx["shN"]
    ell(d, q[0] - 0.8, q[1] + 1.4, 6.4, 4.4, pal["haori_hi"])
    ell(d, q[0] - 1.2, q[1] + 0.6, 4.6, 2.8, pal["haori"])
    line(d, (q[0] - 5.5, q[1] + 3.6), (q[0] + 4.8, q[1] + 3.4), col(pal["haori_lo"]), 1)
    dot(d, q[0] - 0.6, q[1] + 1.8, pal["gold"], 2)
    # chest wind crest (three small cyan diamonds)
    for k, dy in enumerate((-2.5, 0.0, 2.5)):
        q = add(tp(0.70, 3.4), (0.2 * k, dy * 0.6))
        dot(d, q[0], q[1], pal["ribbon_light"], 1)


def _leaf_shape(d, cx, cy, s, ang, c, c_hi):
    a = math.radians(ang)
    ca, sa = math.cos(a), math.sin(a)
    pts = [(cx + ca * s, cy + sa * s), (cx - sa * s * 0.45, cy + ca * s * 0.45),
           (cx - ca * s, cy - sa * s), (cx + sa * s * 0.45, cy - ca * s * 0.45)]
    poly(d, pts, c)
    line(d, (cx - ca * s * 0.7, cy - sa * s * 0.7), (cx + ca * s * 0.7, cy + sa * s * 0.7), col(c_hi), 1)


def ao_head(d, ctx):
    pal = AO_PAL
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    rx, ry = ctx["g"]["head_rx"], ctx["g"]["head_ry"]

    def hp(u, v):
        return (H[0] + hperp[0] * u + hup[0] * v, H[1] + hperp[1] * u + hup[1] * v)

    # hair crown and side locks
    ell(d, *hp(-1.2, 2.2), rx * 1.04, ry * 0.94, pal["hair"])
    ell(d, *hp(-3.0, 3.4), rx * 0.62, ry * 0.5, pal["hair_hi"])
    # pale mask face
    ell(d, *hp(1.6, -1.0), rx * 0.76, ry * 0.86, pal["mask"])
    ell(d, *hp(0.2, -3.4), rx * 0.62, ry * 0.44, pal["mask_lo"])
    ell(d, *hp(3.6, -0.8), rx * 0.40, ry * 0.48, pal["mask"])
    # mask markings: teal tear lines and brow strokes
    line(d, hp(0.4, 4.4), hp(4.2, 3.2), col(pal["mask_mark"]), 2)
    line(d, hp(4.6, -1.2), hp(5.0, -5.0), col(pal["mask_mark"]), 1)
    line(d, hp(1.2, -1.6), hp(3.2, -2.8), col(pal["mask_mark"]), 1)
    # eye slit with cyan glow
    ex, ey = hp(3.2, 0.8)
    face = ctx["pose"].get("face", "normal")
    if face in ("hurt", "dead"):
        line(d, (ex - 2, ey - 2), (ex + 2, ey + 1), col(pal["ribbon_c"]), 2)
        line(d, (ex - 2, ey + 1), (ex + 2, ey - 2), col(pal["ribbon_c"]), 2)
    elif face == "closed":
        line(d, (ex - 2, ey), (ex + 2, ey), col(pal["eye"]), 1)
    else:
        poly(d, [(ex - 3, ey - 1.2), (ex + 3, ey - 2.0), (ex + 2.4, ey + 1.4), (ex - 2.4, ey + 1.2)], "#0e222c")
        rect(d, ex - 1, ey - 1, ex + 2, ey, pal["ribbon_light"])
        dot(d, ex + 1, ey - 1, "#ffffff", 1)
        line(d, (ex - 3, ey - 3.4), (ex + 3, ey - 2.6), col(pal["mask_mark"]), 1)
    # mouth slit / mask seam
    mx, my = hp(4.0, -4.8)
    line(d, (mx - 2, my), (mx + 2, my - 1), col(pal["mask_mark"]), 1)
    # near horn (ivory with teal base ring)
    h0 = hp(0.6, 6.4)
    h1 = add(h0, vec(150, 5.0))
    h2 = add(h1, vec(170, 4.6))
    h3 = add(h2, vec(190, 3.2))
    capsule(d, h0, h1, 5.6, 4.6, pal["horn"])
    capsule(d, h1, h2, 4.6, 3.2, pal["horn"])
    capsule(d, h2, h3, 3.2, 1.4, pal["horn"])
    line(d, add(h0, (1.0, -1.2)), add(h1, (1.0, -1.0)), col(pal["horn_lo"]), 1)
    capsule(d, add(h0, (0.4, -2.6)), add(h0, (0.4, 2.4)), 2.0, 2.0, pal["mask_mark"])
    # hair ornament / small leaf crown
    _leaf_shape(d, hp(-4.0, 7.0)[0], hp(-4.0, 7.0)[1], 4.2, 140, pal["ribbon_b"], pal["ribbon_light"])
    _leaf_shape(d, hp(-5.6, 4.6)[0], hp(-5.6, 4.6)[1], 3.6, 175, pal["ribbon_c"], pal["ribbon_light"])


def ao_front(d, ctx):
    # small wind swirl around the forward wrist
    if ctx["pose"].get("swirl", True):
        h = ctx["handN"]
        ph = ctx["phase"]
        for k in range(3):
            a = ph * 1.3 + k * 2.1
            px = h[0] + 9 + math.cos(a) * 3.0
            py = h[1] - 2 + math.sin(a) * 4.0
            dot(d, px, py, AO_PAL["ribbon_light"], 2 if k == 0 else 1)


def ao_weapon(d, ctx):
    pose = ctx["pose"]
    draw_katana(d, ctx["grip"], ctx["wdir"], 38.0, AO_PAL, curve=3.6, wide=3.8, handle_len=10.0,
                glow=pose.get("sword_glow", 0) >= 1, glint=pose.get("sword_glow", 0) >= 2, glow_key="ribbon_a")


def ao_anims():
    A = {}
    ARC = ["#ffffff", "#d6fff6", "#58e0cf"]
    ARC2 = ["#c8f8ee", "#3fc9b8", "#2a8f8a"]
    ARC3 = ["#fff3c4", "#ffe08a", "#8fe7ff"] if False else ["#ffffff", "#c8fff8", "#3fbf8f"]

    # idle 4: tall, calm, blade lowered, wind ribbons circling
    base = P(dx=-2, lean=5, leg_n=knee(22, 10), leg_f=knee(-18, 12), arm_n=(18, 52), arm_f=(-18, 6),
             weapon=52, htilt=-1, face="normal")
    fr = []
    for i in range(4):
        s = math.sin(2 * math.pi * i / 4)
        fr.append(dp(base, bob=round(s * 1.0), lean=5 + 1.0 * s, arm_n=(18 + 1.5 * s, 52 + 2.5 * s),
                     weapon=52 + 2.5 * s, arm_f=(-18 - 1.5 * s, 6 + 2 * s), wind=3.0 * s, htilt=-1 + 1.0 * s,
                     fx=[dict(kind="streak", z="back", x=-18, y=44 + 4 * s, len=16, c="#62e0c8", alpha=150),
                         dict(kind="leaf", items=[(-26, 16 + 5 * s, "#3fbf8f", 3, 25 + 30 * s), (18, -40 + 6 * s, "#a8f5c8", 2, -20)])] if i % 2 == 0 else
                        [dict(kind="leaf", items=[(-28, 26, "#3fbf8f", 2, 40), (24, 10, "#58d6cb", 3, -35)])]))
    A["idle"] = dict(frames=fr, fps=6, loop=True)

    # walk 6: gliding stalking stride
    n_th = [28, 16, -2, -18, -8, 10]
    n_bd = [20, 14, 18, 30, 48, 42]
    legs = arm_cycle_legs(n_th, n_bd, 6)
    fr = []
    for i in range(6):
        s = math.sin(2 * math.pi * i / 6)
        fr.append(P(dx=-1 + round(1.2 * s), lean=7 + 1.5 * s, leg_n=legs[i][0], leg_f=legs[i][1], arm_n=(18 + 2 * s, 52 + 3 * s),
                    arm_f=(-20 - 8 * s, 4 - 8 * s), weapon=50 + 4 * s, htilt=-2, wind=10 * s + 4, face="normal",
                    fx=[dict(kind="leaf", items=[(-30, 34, "#3fbf8f", 3, 30 + 25 * s), (-22, 12, "#58d6cb", 2, -25)])] if i % 2 == 0 else []))
    A["walk"] = dict(frames=fr, fps=7, loop=True)

    # windup 4: raise wind blade, ribbons coiling
    A["windup"] = dict(frames=[
        P(dx=-5, lean=2, leg_n=knee(22, 22), leg_f=knee(-24, 14), arm_n=(36, 76), arm_f=(-12, 20), weapon=98, htilt=-2, face="angry", wind=0,
          fx=[dict(kind="ring", z="back", cx=2, cy=-40, r0=16, r1=21, n=10, c=["#3fc9b8", "#d6fff6"], alpha=130)]),
        P(dx=-4, lean=-3, leg_n=knee(20, 28), leg_f=knee(-26, 18), arm_n=(72, 114), arm_f=(10, 48), weapon=142, htilt=-3, face="angry", wind=-4,
          fx=[dict(kind="ring", z="back", cx=2, cy=-42, r0=20, r1=28, n=12, c=["#3fc9b8", "#d6fff6"], alpha=170),
              dict(kind="glint", cx=8, cy=-54, s=4, c="#ffffff", c2="#58e0cf")]),
        P(dx=-4, lean=-5, bob=-1, leg_n=knee(20, 30), leg_f=knee(-26, 18), arm_n=(82, 124), arm_f=(22, 62), weapon=158, htilt=-4, face="angry", wind=-6, sword_glow=2,
          fx=[dict(kind="ring", z="back", cx=2, cy=-44, r0=24, r1=36, n=14, c=["#3fc9b8", "#d6fff6", "#ffffff"], alpha=215),
              dict(kind="glint", cx=10, cy=-60, s=6, c="#ffffff", c2="#58e0cf"),
              dict(kind="leaf", items=[(-10, -58, "#a8f5c8", 4, 30), (22, -50, "#58d6cb", 3, -20), (-24, -44, "#3fbf8f", 3, 60)], alpha=255)]),
        P(dx=-4, lean=-4, leg_n=knee(20, 28), leg_f=knee(-26, 18), arm_n=(80, 122), arm_f=(20, 60), weapon=156, htilt=-3, face="angry", wind=-4, sword_glow=2,
          fx=[dict(kind="ring", z="back", cx=2, cy=-42, r0=20, r1=28, n=12, c=["#3fc9b8", "#d6fff6"], alpha=180)]),
    ], fps=9, loop=False)

    # attack 4: great wind slash
    A["attack"] = dict(frames=[
        P(dx=-7, lean=2, leg_n=knee(24, 26), leg_f=knee(-26, 14), arm_n=(42, 68), arm_f=(0, 28), weapon=94, htilt=0, face="angry", wind=4,
          fx=[dict(kind="arc", z="back", cx=0, cy=-40, r=36, a0=-120, a1=-176, w=9, c=ARC2, alpha=150)]),
        P(dx=-5, lean=14, leg_n=knee(38, 34), leg_f=knee(-34, 12), arm_n=(50, 42), two_hand=True, grip_back=8, weapon=48, ik_bend=-1, htilt=3, face="angry", wind=18, cloth_amp=1.5, sword_glow=1,
          fx=[dict(kind="arc", cx=4, cy=-46, r=45, a0=-160, a1=52, w=14, c=ARC, alpha=245),
              dict(kind="arc", cx=4, cy=-46, r=36, a0=-136, a1=26, w=8, c=ARC2, alpha=180),
              dict(kind="streak", z="back", x=-8, y=30, len=24, c="#7ff0dd", alpha=180, w=2),
              dict(kind="leaf", items=[(36, -34, "#a8f5c8", 4, 35), (30, -14, "#3fbf8f", 3, -20)], alpha=240)]),
        P(dx=-5, lean=22, leg_n=knee(42, 46), leg_f=knee(-36, 12), arm_n=(36, 22), two_hand=True, grip_back=8, weapon=26, ik_bend=-1, htilt=6, face="angry", wind=12, cloth_amp=1.4, sword_glow=1,
          fx=[dict(kind="arc", cx=2, cy=-42, r=45, a0=-40, a1=88, w=11, c=ARC, alpha=175),
              dict(kind="arc", cx=8, cy=-42, r=38, a0=-10, a1=64, w=7, c=ARC3, alpha=140),
              dict(kind="spark", cx=40, cy=-12, s=6, c="#ffffff", c2="#58e0cf"),
              dict(kind="leaf", items=[(32, -46, "#d6fff6", 4, 50), (38, -28, "#3fc9b8", 3, -30), (24, -52, "#a8f5c8", 3, 15)], alpha=250)]),
        P(dx=-3, lean=10, leg_n=knee(30, 26), leg_f=knee(-28, 14), arm_n=(26, 50), arm_f=(-10, 16), weapon=58, htilt=1, face="normal", wind=6, cloth_amp=1.2,
          fx=[dict(kind="leaf", items=[(26, -40, "#58d6cb", 3, 20), (32, -26, "#a8f5c8", 2, 60)], alpha=220)]),
    ], fps=11, loop=False)

    A["recover"] = dict(frames=[
        P(dx=-3, lean=8, leg_n=knee(28, 22), leg_f=knee(-24, 14), arm_n=(24, 52), arm_f=(-14, 10), weapon=54, htilt=0, wind=4, cloth_amp=1.1),
        dp(base),
        dp(base, bob=1),
    ], fps=9, loop=False)

    # cast 4: tempest — sword raised, vortex rings, ribbons whip
    A["cast"] = dict(frames=[
        P(dx=-3, lean=0, leg_n=knee(22, 26), leg_f=knee(-24, 16), arm_n=(74, 112), two_hand=True, grip_back=8, weapon=160, ik_bend=-1, htilt=-3, face="angry", wind=6, cloth_amp=1.3, sword_glow=1,
          fx=[dict(kind="ring", z="back", cx=2, cy=-46, r0=26, r1=33, n=14, c=["#3fc9b8", "#d6fff6"], alpha=140),
              dict(kind="leaf", items=[(-30, -40, "#a8f5c8", 4, 40), (30, -56, "#58d6cb", 3, -30)], alpha=230)]),
        P(dx=-4, lean=-3, leg_n=knee(22, 30), leg_f=knee(-24, 18), arm_n=(68, 98), two_hand=True, grip_back=8, weapon=150, ik_bend=-1, htilt=-5, face="angry", wind=6, cloth_amp=1.6, sword_glow=2,
          fx=[dict(kind="ring", z="back", cx=2, cy=-48, r0=32, r1=42, n=18, c=["#3fc9b8", "#d6fff6"], alpha=180),
              dict(kind="ring", z="back", cx=2, cy=-48, r0=16, r1=22, n=10, c=["#7ff0dd", "#ffffff"], alpha=150),
              dict(kind="leaf", items=[(-36, -34, "#a8f5c8", 4, 60), (-30, -60, "#3fbf8f", 3, 20), (32, -52, "#58d6cb", 4, -40), (38, -24, "#d6fff6", 3, -10)], alpha=250)]),
        P(dx=-4, lean=-4, bob=-2, leg_n=knee(22, 30), leg_f=knee(-24, 18), arm_n=(72, 102), two_hand=True, grip_back=8, weapon=156, ik_bend=-1, htilt=-7, face="angry", wind=8, cloth_amp=1.9, sword_glow=2,
          fx=[dict(kind="ring", z="back", cx=2, cy=-50, r0=38, r1=52, n=20, c=["#3fc9b8", "#d6fff6", "#ffffff"], alpha=225),
              dict(kind="ring", z="back", cx=2, cy=-50, r0=22, r1=31, n=14, c=["#7ff0dd", "#ffffff"], alpha=190),
              dict(kind="glint", z="back", cx=4, cy=-70, s=8, c="#ffffff", c2="#58e0cf"),
              dict(kind="leaf", items=[(-44, -28, "#a8f5c8", 5, 70), (-36, -58, "#3fbf8f", 4, 30), (-18, -72, "#d6fff6", 4, 0),
                                       (34, -64, "#58d6cb", 4, -40), (44, -38, "#d6fff6", 4, -70), (24, -76, "#a8f5c8", 3, -15)], alpha=255)]),
        P(dx=-7, lean=3, leg_n=knee(22, 24), leg_f=knee(-24, 16), arm_n=(36, 68), two_hand=True, grip_back=8, weapon=96, ik_bend=-1, htilt=-1, face="normal", wind=4, cloth_amp=1.4, sword_glow=1,
          fx=[dict(kind="leaf", items=[(-30, -44, "#58d6cb", 3, 30), (30, -40, "#a8f5c8", 3, -20)], alpha=220)]),
    ], fps=9, loop=False)

    # dash 3: wind-step — low glide with streaming ribbons
    A["dash"] = dict(frames=[
        P(dx=-6, lean=28, leg_n=knee(46, 54), leg_f=knee(-42, 36), arm_n=(-28, -52), two_hand=True, grip_back=8, weapon=-32, ik_bend=1, htilt=-8, face="angry", wind=36, cloth_amp=1.7,
          fx=[dict(kind="streak", z="back", x=-10, y=28, len=30, c="#d6fff6", alpha=190, w=2), dict(kind="leaf", items=[(-34, 20, "#3fbf8f", 4, 30)], alpha=220)]),
        P(dx=-1, lean=36, leg_n=knee(58, 46), leg_f=knee(-52, 30), arm_n=(-34, -56), two_hand=True, grip_back=8, weapon=-30, ik_bend=1, htilt=-12, face="angry", wind=44, cloth_amp=1.9,
          fx=[dict(kind="streak", z="back", x=-8, y=20, len=40, c="#ffffff", alpha=220, w=2),
              dict(kind="streak", z="back", x=-10, y=32, len=46, c="#58e0cf", alpha=200, w=2),
              dict(kind="streak", z="back", x=-12, y=44, len=34, c="#3fc9b8", alpha=170),
              dict(kind="leaf", items=[(-42, 12, "#a8f5c8", 4, 50), (-46, 30, "#3fbf8f", 3, 10), (-30, 42, "#58d6cb", 3, 70)], alpha=240),
              dict(kind="dust", z="back", cx=-12, cy=-3, puffs=[(-38, 0, 5, "#a8d8d0"), (-46, -5, 4, "#6c9aa8")])]),
        P(dx=1, lean=24, leg_n=knee(46, 40), leg_f=knee(-38, 26), arm_n=(-22, -40), two_hand=True, grip_back=8, weapon=-20, ik_bend=1, htilt=-6, face="angry", wind=30, cloth_amp=1.5,
          fx=[dict(kind="streak", z="back", x=-10, y=30, len=28, c="#58e0cf", alpha=150, w=2)]),
    ], fps=13, loop=False)

    A["hurt"] = dict(frames=human_hurt(150, arm_n=(42, 92), arm_f=(-58, -24), dx=-4, lean=-16, wind=-14, spark_c="#7ff0dd", s=1.45), fps=11, loop=False)
    A["stagger"] = dict(frames=human_stagger(140, arm_n=(8, 92), arm_f=(-68, -34), dx=-5, lean=-20, wind=-18, spark_c="#fff3b0", s=1.45), fps=9, loop=False)
    dfr = human_death(120, scale=1.45, arm_hang=(34, 86), arm_f=(-52, -20), wind=-12, dust_c="#a8d4cc",
                      arm_lying=(165, 145), arm_f_lying=(150, 130), spark_c="#7ff0dd",
                      final_fx=[dict(kind="leaf", items=[(-34, -8, "#3fbf8f", 4, 30), (-24, -12, "#a8f5c8", 3, -20), (10, -14, "#58d6cb", 3, 60)], alpha=230)])
    tune_boss_death(dfr, 1.45, dx=-8.0, py=-15.0, leg_lying=(80, 135), leg_lying_f=(70, 130))
    A["death"] = dict(frames=dfr, fps=8, loop=False)

    # phase 4: 嵐の目醒め — sword raised, vortex around the body
    A["phase"] = dict(frames=[
        P(dx=-6, lean=6, leg_n=knee(26, 34), leg_f=knee(-28, 22), arm_n=(30, 52), two_hand=True, grip_back=8, weapon=58, ik_bend=-1, htilt=2, face="angry", wind=14, cloth_amp=1.5, sword_glow=1,
          fx=[dict(kind="ring", z="back", cx=0, cy=-50, r0=28, r1=46, n=14, c=["#3fc9b8", "#d6fff6"], alpha=150)]),
        P(dx=-2, lean=0, leg_n=knee(26, 38), leg_f=knee(-28, 24), arm_n=(74, 112), two_hand=True, grip_back=8, weapon=152, ik_bend=-1, htilt=-4, face="angry", wind=20, cloth_amp=1.8, sword_glow=2,
          fx=[dict(kind="ring", z="back", cx=0, cy=-50, r0=36, r1=58, n=20, c=["#3fc9b8", "#d6fff6"], alpha=200),
              dict(kind="ring", z="back", cx=0, cy=-50, r0=20, r1=34, n=14, c=["#7ff0dd", "#ffffff"], alpha=170),
              dict(kind="burst", z="back", cx=2, cy=-52, r=26, n=10, c=["#d6fff6", "#3fc9b8"], alpha=200),
              dict(kind="leaf", items=[(-48, -30, "#a8f5c8", 5, 70), (-40, -62, "#3fbf8f", 4, 30), (-14, -80, "#d6fff6", 4, 0),
                                       (40, -68, "#58d6cb", 4, -35), (50, -36, "#d6fff6", 4, -70), (28, -82, "#a8f5c8", 3, -10)], alpha=255)]),
        P(dx=-2, lean=-2, bob=-2, leg_n=knee(26, 38), leg_f=knee(-28, 24), arm_n=(86, 122), two_hand=True, grip_back=8, weapon=164, ik_bend=-1, htilt=-6, face="angry", wind=24, cloth_amp=1.9, sword_glow=2,
          fx=[dict(kind="ring", z="back", cx=0, cy=-52, r0=42, r1=64, n=22, c=["#3fc9b8", "#d6fff6", "#ffffff"], alpha=235),
              dict(kind="ring", z="back", cx=0, cy=-52, r0=26, r1=40, n=16, c=["#7ff0dd", "#ffffff"], alpha=200),
              dict(kind="glint", z="back", cx=6, cy=-74, s=9, c="#ffffff", c2="#58e0cf"),
              dict(kind="burst", z="back", cx=2, cy=-54, r=32, n=12, c=["#ffffff", "#7ff0dd"], alpha=220),
              dict(kind="leaf", items=[(-52, -26, "#a8f5c8", 5, 80), (-44, -58, "#3fbf8f", 5, 40), (-20, -82, "#d6fff6", 4, 10),
                                       (42, -64, "#58d6cb", 5, -40), (54, -32, "#d6fff6", 4, -75), (30, -84, "#a8f5c8", 4, -15), (0, -90, "#ffffff", 4, 0)], alpha=255)]),
        P(dx=-2, lean=2, leg_n=knee(24, 28), leg_f=knee(-26, 20), arm_n=(66, 104), two_hand=True, grip_back=8, weapon=150, ik_bend=-1, htilt=-2, face="angry", wind=12, cloth_amp=1.5, sword_glow=2,
          fx=[dict(kind="ring", z="back", cx=0, cy=-46, r0=30, r1=42, n=16, c=["#3fc9b8", "#d6fff6"], alpha=140)]),
    ], fps=8, loop=False)
    return A


def make_aorashi():
    return register(dict(
        key="boss_aorashi", frame=128, origin=(0.5, 0.9375), anchor=(64, 120), pal=AO_PAL,
        geom=boss_geom(thigh=21.0, shin=21.0, sole=3.0, torso=34.0, arm_l1=14.0, arm_l2=14.0, sh_w=22.0,
                       torso_w_top=23.0, torso_w_bot=16.0, thigh_w=8.4, shin_w=7.2, arm_w=(7.0, 6.2, 6.2, 5.0),
                       head_rx=8.6, head_ry=9.0, foot_len=7.0, foot_h=4.0, neck_w=5.4, leg_hi=False),
        back=ao_back, outfit=ao_outfit, head=ao_head, front=ao_front, weapon=ao_weapon,
        anims=ao_anims(), label="Aorashi", outline=(6, 16, 22), scarf_amp=6.0, cape_amp=5.0,
    ))


make_aorashi()


# ==================== BOSS 2: ENMA (紅蓮の鬼将・焔) ========================

ENMA_PAL = dict(
    skin="#b83a2e", skin_hi="#e8643c", skin_lo="#7a2226", eye="#ffe54a", mouth="#2a0c12",
    torso="#a82434", torso_hi="#e04848", armor="#a82434", armor_hi="#e04848", armor_lo="#5a1628",
    black="#1e1622", black_hi="#3a2c40", pants="#2a1a26", arm="#a82434", hand="#e0603c",
    bracer="#221826", boot="#1c1420", knee="#3a2c40", cape="#33121f", cape_inner="#8a2236", cape_hi="#d04040",
    hair="#ff7a2e", hair_hi="#ffd24a", hair_lo="#c2361e", horn="#f0dcb8", horn_lo="#a88260",
    gold="#f0b85c", club="#2e2630", iron="#4a4452", iron_hi="#7a7e94", stud="#ff9a3c", ember="#ffcf4a",
    belt="#6a2a2a", sash="#c8363a", spirit="#ffb24a", blade="#f2e8dc", edge="#ffffff", blade_sh="#b0a0a0",
    scarf_handle="#5a1628", mask="#b83a2e",
)


def enma_back(d, ctx):
    pal = ENMA_PAL
    pose = ctx["pose"]
    ph = ctx["phase"]
    wind = pose.get("wind", 0.0)
    amp = pose.get("cloth_amp", 1.0)
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    # huge tattered crimson-black cape
    c0, cin = pal["cape"], pal["cape_inner"]
    cwidths = [19, 21, 19, 14, 5]
    start = add(add(ctx["S"], ctx["perp"], -6.5), ctx["up"], 5.0)
    pts = ribbon_pts(start, -102.0 + wind * 0.45, 7.2, 4, ph * 0.75, 3.8 * amp, 0.8, curve=-0.03)
    draw_ribbon(d, pts, cwidths, [c0, shade(c0, -0.15), c0, shade(c0, -0.25), pal["cape_inner"]])
    for i in range(1, 4):
        w0 = cwidths[i]
        w1 = cwidths[i + 1]
        p0 = add(pts[i], (0, w0 * 0.16))
        p1 = add(pts[i + 1], (0, w1 * 0.16))
        capsule(d, p0, p1, w0 * 0.30, w1 * 0.28, cin if i % 2 else shade(cin, -0.15))
    # far horn (behind the head, darker)
    h0 = add(add(H, hperp, -2.0), hup, 7.0)
    h1 = add(h0, vec(148, 6.5))
    h2 = add(h1, vec(172, 5.5))
    capsule(d, h0, h1, 5.6, 4.2, pal["horn_lo"])
    capsule(d, h1, h2, 4.2, 1.6, pal["horn_lo"])
    # flame mane behind head and shoulders (chunky layered tongues)
    f_x, f_y = ctx["ax"], ctx["ay"]
    _flame(d, H[0] - 9.0, H[1] - 2.0, 8.0, 15.0 + 1.5 * math.sin(ph), [pal["hair_lo"], pal["hair"], pal["hair_hi"]])
    _flame(d, H[0] - 3.0, H[1] - 5.0, 9.0, 18.5 + 2.0 * math.sin(ph + 1.0), [pal["hair"], pal["hair_hi"], "#fff3b0"])
    _flame(d, H[0] + 3.5, H[1] - 6.0, 7.0, 16.0 + 1.6 * math.sin(ph + 2.0), [pal["hair"], pal["hair_hi"], "#fff3b0"])
    _flame(d, H[0] - 14.0, H[1] + 3.0, 7.0, 13.0 + 1.5 * math.sin(ph + 0.6), [pal["hair_lo"], pal["hair"], pal["hair_hi"]])
    _flame(d, H[0] + 9.0, H[1] - 3.0, 6.0, 12.0 + 1.5 * math.sin(ph + 2.6), [pal["hair_lo"], pal["hair"], pal["hair_hi"]])
    # ember motes
    for k in range(3):
        a = ph * 0.9 + k * 2.1
        dot(d, H[0] - 16 + k * 6 + math.sin(a) * 4, H[1] - 18 - ((k * 5 + int(ph * 3)) % 9), "#ffcf4a", 2 if k == 0 else 1)


def palette_sh(pal, key):
    return pal[key]


def enma_outfit(d, ctx):
    pal = ENMA_PAL
    tp = ctx["torso_pt"]
    perp = ctx["perp"]
    # black under-cuirass at waist and sides
    poly(d, [tp(0.46, -13.0), tp(0.46, 13.0), tp(0.02, 14.5), tp(0.02, -14.5)], pal["black"])
    # crimson lamellar breastplate (wide stacked lames)
    for k, (u, w, c) in enumerate(((0.95, 12.5, pal["armor_lo"]), (0.88, 13.5, pal["black_hi"]), (0.78, 13.4, pal["armor"]),
                                   (0.67, 12.8, pal["armor_hi"]), (0.56, 11.8, pal["armor"]), (0.46, 10.6, pal["armor_lo"]))):
        capsule(d, tp(u, -w), tp(u, w), 6.0, 6.0, c)
        line(d, tp(u - 0.03, -w + 1.0), tp(u - 0.03, w - 1.0), col(shade(c, -0.32)), 1)
    # dark centre plate and gold rivets
    capsule(d, tp(0.90, -4.2), tp(0.47, -3.6), 7.5, 6.5, pal["black"])
    line(d, tp(0.92, -4.2), tp(0.47, -3.6), col(pal["gold"]), 1)
    for u, w in ((0.88, 8.0), (0.88, 2.0), (0.78, 9.6), (0.67, 9.0), (0.67, 2.6), (0.56, 7.6)):
        q = tp(u, w)
        dot(d, q[0], q[1], pal["gold"], 2)
    # crimson braid cords across the chest (X shape)
    capsule(d, tp(0.94, -10.0), tp(0.52, 8.0), 2.0, 1.8, pal["sash"])
    capsule(d, tp(0.94, 10.0), tp(0.52, -8.0), 2.0, 1.8, shade(pal["sash"], -0.2))
    # giant knot / war belt with gold buckle (oni face-ish)
    capsule(d, tp(0.37, -13.0), tp(0.37, 13.0), 6.4, 6.4, pal["belt"])
    capsule(d, tp(0.43, -12.0), tp(0.43, 12.0), 1.8, 1.8, shade(pal["belt"], 0.28))
    ell(d, *tp(0.37, 1.5), 5.6, 5.2, pal["gold"])
    ell(d, *tp(0.37, 1.5), 3.4, 3.2, pal["armor_lo"])
    dot(d, *tp(0.37, 1.5), pal["ember"], 2)
    # hanging tassets (skirt armor)
    for sgn, c in ((-1, pal["armor"]), (1, pal["armor_hi"])):
        a = tp(0.34, 10.0 * sgn)
        b = (a[0] + 2.0, a[1] + 15.0)
        capsule(d, a, b, 11.0, 9.4, pal["armor_lo"])
        capsule(d, add(a, (0.0, 1.2)), add(b, (-0.5, -2.0)), 9.4, 8.0, c)
        for u_off in (4.6, 9.4):
            line(d, add(a, (-2.8, u_off)), add(b, (-3.0, u_off - 4.0)), col(pal["armor_lo"]), 1)
        for u_off in (3.0, 9.0):
            dot(d, a[0] + 1.4, a[1] + u_off, pal["gold"], 2)
    # huge near-side shoulder guard (sode) with spikes and gold rims
    q = ctx["shN"]
    ell(d, q[0] - 3.0, q[1] + 3.0, 13.8, 10.5, pal["armor_lo"])
    for k, (ox, oy, rx_, ry_, c) in enumerate(((-4.0, 2.6, 12.4, 8.8, pal["black_hi"]), (-4.4, 0.8, 11.2, 7.4, pal["armor"]),
                                               (-5.2, -0.8, 8.0, 4.6, pal["armor_hi"]))):
        ell(d, q[0] + ox, q[1] + oy, rx_, ry_, c)
    line(d, (q[0] - 14.0, q[1] + 9.6), (q[0] + 7.4, q[1] + 9.0), col(pal["gold"]), 2)
    line(d, (q[0] - 11.0, q[1] + 6.6), (q[0] + 5.2, q[1] + 6.2), col(pal["armor_lo"]), 1)
    for ox in (-9.0, -3.0, 3.0):
        dot(d, q[0] + ox, q[1] + 3.2, pal["gold"], 2)
    # spikes on the pauldron
    for off, ang, ln in ((-11.0, 224, 8.5), (-6.0, 205, 10.5), (-0.5, 190, 8.5)):
        b = add(q, (off, -0.5))
        tip = add(b, vec(ang, ln))
        nx, ny = vec(ang - 90, 3.0)
        poly(d, [(b[0] + nx, b[1] + ny + 2.0), tip, (b[0] - nx, b[1] - ny + 2.0)], pal["iron_hi"])
        dot(d, tip[0] + 0.4, tip[1] + 1.8, pal["ember"], 2)
    # small flame crest spilling from the chest
    for (px, py, w, h) in ((tp(0.80, 6.2)[0], tp(0.80, 6.2)[1], 4.0, 8.0), (tp(0.86, -6.8)[0], tp(0.86, -6.8)[1], 3.6, 7.0)):
        _flame(d, px, py, w, h, [pal["hair"], pal["hair_hi"], "#fff3b0"])


def enma_head(d, ctx):
    pal = ENMA_PAL
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    rx, ry = ctx["g"]["head_rx"], ctx["g"]["head_ry"]

    def hp(u, v):
        return (H[0] + hperp[0] * u + hup[0] * v, H[1] + hperp[1] * u + hup[1] * v)

    # red oni face
    ell(d, *hp(-0.6, 0.4), rx * 0.96, ry * 0.98, pal["skin"])
    ell(d, *hp(-3.6, 2.2), rx * 0.62, ry * 0.66, pal["skin_hi"])
    ell(d, *hp(1.8, 1.2), rx * 0.62, ry * 0.55, pal["skin"])
    ell(d, *hp(3.4, -2.0), rx * 0.52, ry * 0.42, pal["skin_hi"])
    # deep angry brow ridge
    poly(d, [hp(0.2, 5.0), hp(6.2, 3.0), hp(6.4, 1.4), hp(1.8, 1.4), hp(0.4, 0.6)], pal["skin_lo"])
    # gold brow crest plate
    poly(d, [hp(0.6, 6.6), hp(3.6, 8.6), hp(5.2, 6.2), hp(2.8, 4.6), hp(-0.4, 4.2)], pal["gold"])
    ell(d, *hp(2.8, 6.2), 2.0, 2.4, pal["armor_lo"])
    dot(d, *hp(2.8, 6.2), pal["ember"], 1)
    # glowing eyes
    face = ctx["pose"].get("face", "normal")
    ex, ey = hp(3.2, 1.6)
    if face in ("hurt", "dead", "closed"):
        line(d, (ex - 3, ey), (ex + 3, ey), col(pal["black"]), 2)
        line(d, (ex - 2, ey - 2), (ex + 3, ey - 1), col(pal["armor_lo"]), 2)
    else:
        poly(d, [(ex - 4, ey - 2.0), (ex + 4, ey - 3.2), (ex + 3.4, ey + 1.2), (ex - 3.0, ey + 1.6)], "#1a0a10")
        ell(d, ex + 0.4, ey - 0.6, 2.6, 2.2, pal["eye"])
        rect(d, ex - 0.5, ey - 1.5, ex + 1, ey - 0.5, "#fff8c8")
        dot(d, ex + 2.4, ey - 0.6, pal["ember"], 1)
        # angry eyebrow
        line(d, (ex - 5, ey - 4.0), (ex + 4, ey - 4.6), col(pal["black"]), 2)
        if ctx["pose"].get("sword_glow", 0) >= 1 or ctx["pose"].get("eye_glow", False):
            dot(d, ex + 4, ey - 1, pal["eye"], 2)
            line(d, (ex + 3, ey - 1), (ex + 7, ey - 2), col(pal["ember"]), 1)
    # roaring mouth with big fangs
    mx, my = hp(2.4, -5.2)
    poly(d, [(mx - 6.0, my - 1.2), (mx + 5.6, my - 2.0), (mx + 4.6, my + 3.0), (mx - 4.6, my + 3.2)], pal["mouth"])
    poly(d, [(mx - 5.0, my - 1.2), (mx - 3.8, my - 5.0), (mx - 2.4, my - 1.4)], "#fff4dc")
    poly(d, [(mx + 1.6, my - 1.8), (mx + 3.4, my - 5.2), (mx + 4.4, my - 1.8)], "#fff4dc")
    poly(d, [(mx - 3.6, my + 3.0), (mx - 2.0, my + 6.2), (mx - 0.4, my + 3.0)], "#fff4dc")
    poly(d, [(mx + 1.0, my + 3.0), (mx + 2.6, my + 5.6), (mx + 3.8, my + 2.8)], "#fff4dc")
    # cheek / chin red marking lines
    line(d, hp(4.6, -2.2), hp(6.0, -0.2), col(pal["armor_lo"]), 2)
    line(d, hp(4.2, -7.4), hp(5.4, -5.8), col(pal["armor_lo"]), 2)
    # near horn: huge bone horn sweeping up and back
    h0 = hp(0.6, 8.6)
    h1 = add(h0, vec(150, 6.6))
    h2 = add(h1, vec(166, 6.2))
    h3 = add(h2, vec(184, 4.6))
    capsule(d, h0, h1, 6.4, 5.2, pal["horn"])
    capsule(d, h1, h2, 5.2, 3.6, pal["horn"])
    capsule(d, h2, h3, 3.6, 1.6, pal["horn"])
    line(d, add(h0, (1.2, -1.4)), add(h1, (1.2, -1.2)), col(pal["horn_lo"]), 1)
    # horn base gold ring
    capsule(d, add(h0, (0.6, -3.0)), add(h0, (0.6, 2.8)), 2.4, 2.4, pal["gold"])
    dot(d, add(h0, (0.2, -3.2))[0], add(h0, (0.2, -3.2))[1], pal["armor_lo"], 2)
    # golden earring / tusks on cheek
    line(d, hp(0.8, -3.0), hp(2.2, -1.2), col(pal["gold"]), 2)
    dot(d, *hp(2.4, -1.0), pal["ember"], 2)


def enma_weapon(d, ctx):
    pose = ctx["pose"]
    glow = ENMA_PAL["stud"] if pose.get("club_glow", 0) else None
    draw_kanabo(d, ctx["grip"], ctx["wdir"], 40.0, ENMA_PAL, back_len=8.0, head_start=0.42, studs=6, glow=glow)


def enma_anims():
    A = {}
    ARC = ["#ffffff", "#ffe9b8", "#ff8a36"]
    ARC2 = ["#ffd27a", "#ff6a2e", "#8a1e2a"]
    base = P(dx=-14, lean=12, leg_n=knee(28, 30), leg_f=knee(-28, 24), arm_n=(20, 32), two_hand=True, grip_back=9,
             weapon=50, ik_bend=-1, htilt=2, face="angry")
    # idle 4
    fr = []
    for i in range(4):
        s = math.sin(2 * math.pi * i / 4)
        fr.append(dp(base, bob=round(s * 1.4), lean=12 + 1.5 * s, arm_n=(20 + 1.5 * s, 32 + 2 * s), weapon=50 - 1.6 * s,
                     wind=3 * s, htilt=2 + 1.0 * s, sword_glow=0,
                     fx=[dict(kind="flame", z="back", cx=26, cy=-6, items=[(0, 0, ["#ff7a2e", "#ffd24a"], 5, 10 + 2 * s)], alpha=190)]))
    A["idle"] = dict(frames=fr, fps=5, loop=True)

    # walk 6: heavy footsteps
    n_th = [22, 10, -6, -20, -6, 10]
    n_bd = [24, 18, 20, 34, 50, 42]
    legs = arm_cycle_legs(n_th, n_bd, 6)
    fr = []
    for i in range(6):
        s = math.sin(2 * math.pi * i / 6)
        fr.append(P(dx=-15 + round(1.0 * s), lean=12 + 1.5 * s, leg_n=legs[i][0], leg_f=legs[i][1], arm_n=(20, 32), two_hand=True,
                    grip_back=9, weapon=50 + 1.6 * s, ik_bend=-1, htilt=2, wind=4 * s + 2, face="angry",
                    fx=[dict(kind="dust", z="back", cx=-14, cy=-3, puffs=[(-28, 0, 6, "#d0c0b8"), (-36, -5, 4, "#9a8888"), (-20, -7, 3, "#b8a8a0")], alpha=180),
                        dict(kind="flame", z="back", cx=26, cy=-6, items=[(0, 0, ["#ff7a2e", "#ffd24a"], 5, 11)], alpha=180)] if i in (0, 3) else []))
    A["walk"] = dict(frames=fr, fps=6, loop=True)

    # windup 4
    A["windup"] = dict(frames=[
        P(dx=-13, lean=6, leg_n=knee(28, 34), leg_f=knee(-30, 22), arm_n=(24, 42), two_hand=True, grip_back=9, weapon=54, ik_bend=1, htilt=0, face="angry", wind=2,
          fx=[dict(kind="flame", z="back", cx=24, cy=-8, items=[(0, 0, ["#ff7a2e", "#ffd24a"], 6, 14)], alpha=210)]),
        P(dx=-9, lean=-2, leg_n=knee(24, 42), leg_f=knee(-32, 28), arm_n=(40, 68), two_hand=True, grip_back=9, weapon=-90, ik_bend=1, htilt=-3, face="angry", wind=-2,
          fx=[dict(kind="glint", cx=-14, cy=-44, s=4, c="#ffe9b8", c2="#ff8a36"),
              dict(kind="flame", z="back", cx=20, cy=-12, items=[(0, 0, ["#ff7a2e", "#ffd24a"], 7, 18), (0, -4, ["#ffd24a", "#fff3b0"], 5, 12)], alpha=230)]),
        P(dx=-9, lean=-8, leg_n=knee(20, 48), leg_f=knee(-34, 32), arm_n=(46, 74), two_hand=True, grip_back=9, weapon=-104, ik_bend=1, htilt=-5, face="angry", wind=-6,
          fx=[dict(kind="glint", cx=-26, cy=-40, s=6, c="#ffffff", c2="#ff8a36"),
              dict(kind="ring", z="back", cx=-18, cy=-40, r0=12, r1=19, n=10, c=["#ff8a36", "#ffe9b8"], alpha=170),
              dict(kind="flame", z="back", cx=18, cy=-14, items=[(0, 0, ["#ff7a2e", "#ffd24a"], 8, 22), (4, -2, ["#ffd24a", "#fff3b0"], 6, 14)], alpha=240)]),
        P(dx=-9, lean=-7, leg_n=knee(20, 48), leg_f=knee(-34, 32), arm_n=(46, 76), two_hand=True, grip_back=9, weapon=-106, ik_bend=1, htilt=-4, face="angry", wind=-5, sword_glow=1,
          fx=[dict(kind="flame", z="back", cx=18, cy=-14, items=[(0, 0, ["#ff7a2e", "#ffd24a"], 8, 20)], alpha=220)]),
    ], fps=8, loop=False)

    # attack 4: hellfire smash
    A["attack"] = dict(frames=[
        P(dx=-11, lean=2, leg_n=knee(26, 40), leg_f=knee(-32, 24), arm_n=(44, 64), two_hand=True, grip_back=9, weapon=-70, ik_bend=1, htilt=-2, face="angry", wind=4, sword_glow=1,
          fx=[dict(kind="arc", z="back", cx=-2, cy=-42, r=42, a0=-116, a1=-172, w=10, c=ARC2, alpha=160)]),
        P(dx=-13, lean=16, leg_n=knee(38, 42), leg_f=knee(-36, 14), arm_n=(34, 22), two_hand=True, grip_back=9, weapon=36, ik_bend=-1, htilt=3, face="angry", wind=16, cloth_amp=1.4, sword_glow=1,
          fx=[dict(kind="arc", cx=2, cy=-46, r=46, a0=-166, a1=52, w=15, c=ARC, alpha=248),
              dict(kind="arc", cx=2, cy=-46, r=37, a0=-140, a1=26, w=9, c=ARC2, alpha=190),
              dict(kind="streak", z="back", x=-8, y=34, len=26, c="#ffb24a", alpha=190, w=2),
              dict(kind="flame", z="back", cx=22, cy=-16, items=[(0, 0, ["#ff7a2e", "#ffd24a"], 7, 20), (6, 2, ["#ffd24a", "#fff3b0"], 5, 13)], alpha=235),
              dict(kind="spark", cx=40, cy=-16, s=7, c="#fff6dc", c2="#ff8a36")]),
        P(dx=-15, lean=24, leg_n=knee(42, 54), leg_f=knee(-38, 18), arm_n=(30, 18), two_hand=True, grip_back=9, weapon=48, ik_bend=-1, htilt=7, face="angry", wind=10, sword_glow=1,
          fx=[dict(kind="arc", cx=0, cy=-34, r=45, a0=-34, a1=90, w=12, c=ARC, alpha=180),
              dict(kind="dust", cx=12, cy=-4, puffs=[(0, 0, 8, "#e0c8b8"), (12, -4, 6, "#9a8888"), (22, 0, 4, "#b8a8a0"), (-10, -2, 5, "#c8b0a8")]),
              dict(kind="spark", cx=34, cy=-5, s=8, c="#fff6dc", c2="#ff8a36"),
              dict(kind="spark", cx=20, cy=-2, s=4, c="#ffe2b8", c2="#ff8a36"),
              dict(kind="flame", z="back", cx=26, cy=-8, items=[(0, 0, ["#ff7a2e", "#ffd24a"], 7, 18), (8, 2, ["#ffd24a", "#fff3b0"], 5, 12)], alpha=230)]),
        P(dx=-16, lean=18, leg_n=knee(34, 40), leg_f=knee(-32, 22), arm_n=(20, 30), two_hand=True, grip_back=9, weapon=60, ik_bend=-1, htilt=4, face="angry", wind=4, sword_glow=0,
          fx=[dict(kind="dust", cx=10, cy=-4, puffs=[(0, 0, 5, "#c0b0a8"), (8, -2, 3, "#8a7a80")]),
              dict(kind="flame", z="back", cx=24, cy=-6, items=[(0, 0, ["#ff7a2e", "#ffd24a"], 5, 12)], alpha=190)]),
    ], fps=10, loop=False)

    A["recover"] = dict(frames=[
        P(dx=-16, lean=16, leg_n=knee(32, 34), leg_f=knee(-30, 22), arm_n=(20, 32), two_hand=True, grip_back=9, weapon=52, ik_bend=-1, htilt=3, face="angry", wind=3),
        dp(base, bob=1),
        dp(base),
    ], fps=8, loop=False)

    # cast 4: 業火 — raises club and roars, firestorm
    A["cast"] = dict(frames=[
        P(dx=-11, lean=8, leg_n=knee(32, 40), leg_f=knee(-32, 24), arm_n=(46, 72), two_hand=True, grip_back=9, weapon=-100, ik_bend=1, htilt=-2, face="angry", wind=4, cloth_amp=1.3, sword_glow=1,
          fx=[dict(kind="flame", z="back", cx=0, cy=-30, items=[(-16, 0, ["#ff7a2e", "#ffd24a"], 10, 22), (0, 2, ["#ff7a2e", "#ffd24a"], 12, 26), (16, 0, ["#ff7a2e", "#ffd24a"], 10, 22)], alpha=220),
              dict(kind="ring", z="back", cx=0, cy=-38, r0=30, r1=40, n=16, c=["#ff8a36", "#ffe9b8"], alpha=150)]),
        P(dx=-11, lean=3, leg_n=knee(32, 44), leg_f=knee(-34, 26), arm_n=(52, 82), two_hand=True, grip_back=9, weapon=-112, ik_bend=1, htilt=-4, face="angry", wind=8, cloth_amp=1.6, sword_glow=2,
          fx=[dict(kind="flame", z="back", cx=0, cy=-34, items=[(-22, 0, ["#ff7a2e", "#ffd24a"], 12, 30), (-6, 2, ["#ffd24a", "#fff3b0"], 10, 24), (10, 0, ["#ffd24a", "#fff3b0"], 11, 28), (24, 4, ["#ff7a2e", "#ffd24a"], 10, 22)], alpha=240),
              dict(kind="ring", z="back", cx=0, cy=-42, r0=38, r1=52, n=20, c=["#ff8a36", "#ffe9b8", "#ffffff"], alpha=200),
              dict(kind="ring", z="back", cx=0, cy=-42, r0=20, r1=30, n=14, c=["#ffd24a", "#fff3b0"], alpha=180)]),
        P(dx=-11, lean=0, bob=-1, leg_n=knee(32, 46), leg_f=knee(-34, 28), arm_n=(56, 86), two_hand=True, grip_back=9, weapon=-118, ik_bend=1, htilt=-6, face="angry", wind=10, cloth_amp=1.8, sword_glow=2,
          fx=[dict(kind="flame", z="back", cx=0, cy=-36, items=[(-26, 0, ["#ff7a2e", "#ffd24a"], 13, 36), (-10, 2, ["#ffd24a", "#fff3b0"], 12, 30), (8, 0, ["#ffd24a", "#fff3b0"], 12, 32), (24, 2, ["#ff7a2e", "#ffd24a"], 12, 28), (0, -10, ["#fff3b0", "#ffffff"], 8, 18)], alpha=248),
              dict(kind="ring", z="back", cx=0, cy=-44, r0=46, r1=64, n=22, c=["#ff8a36", "#ffe9b8", "#ffffff"], alpha=235),
              dict(kind="ring", z="back", cx=0, cy=-44, r0=26, r1=38, n=16, c=["#ffd24a", "#fff3b0"], alpha=210),
              dict(kind="burst", z="back", cx=0, cy=-48, r=24, n=10, c=["#fff3b0", "#ff8a36"], alpha=220)]),
        P(dx=-16, lean=8, leg_n=knee(32, 38), leg_f=knee(-32, 24), arm_n=(24, 42), two_hand=True, grip_back=9, weapon=52, ik_bend=-1, htilt=0, face="angry", wind=4, sword_glow=1,
          fx=[dict(kind="flame", z="back", cx=0, cy=-24, items=[(-18, 2, ["#ff7a2e", "#ffd24a"], 8, 16), (16, 2, ["#ff7a2e", "#ffd24a"], 8, 16)], alpha=200)]),
    ], fps=8, loop=False)

    # dash 3: shoulder rush
    A["dash"] = dict(frames=[
        P(dx=-15, lean=26, leg_n=knee(38, 44), leg_f=knee(-38, 28), arm_n=(16, 160), two_hand=True, grip_back=9, weapon=52, ik_bend=-1, htilt=0, face="angry", wind=18, cloth_amp=1.5,
          fx=[dict(kind="dust", z="back", cx=-14, cy=-3, puffs=[(-34, 0, 7, "#d0c0b8"), (-44, -5, 5, "#9a8888")]),
              dict(kind="flame", z="back", cx=22, cy=-8, items=[(0, 0, ["#ff7a2e", "#ffd24a"], 6, 15)], alpha=220)]),
        P(dx=-15, lean=36, leg_n=knee(50, 42), leg_f=knee(-48, 30), arm_n=(10, 165), two_hand=True, grip_back=9, weapon=54, ik_bend=-1, htilt=4, face="angry", wind=28, cloth_amp=1.7,
          fx=[dict(kind="streak", z="back", x=-10, y=24, len=32, c="#ffe9b8", alpha=200, w=2),
              dict(kind="streak", z="back", x=-12, y=38, len=28, c="#ff8a36", alpha=180, w=2),
              dict(kind="dust", z="back", cx=-12, cy=-3, puffs=[(-36, 0, 8, "#e0c8b8"), (-48, -5, 5, "#9a8888"), (-28, -8, 4, "#b8a8a0")]),
              dict(kind="flame", z="back", cx=20, cy=-8, items=[(0, 0, ["#ff7a2e", "#ffd24a"], 7, 18)], alpha=230)]),
        P(dx=-16, lean=24, leg_n=knee(42, 38), leg_f=knee(-36, 26), arm_n=(20, 150), two_hand=True, grip_back=9, weapon=50, ik_bend=-1, htilt=2, face="angry", wind=16, cloth_amp=1.4,
          fx=[dict(kind="dust", z="back", cx=-12, cy=-3, puffs=[(-32, 0, 5, "#c0b0a8")])]),
    ], fps=10, loop=False)

    A["hurt"] = dict(frames=human_hurt(150, arm_n=(24, 76), arm_f=(34, 58), dx=-4, lean=-8, wind=-8, spark_c="#ffb24a", s=1.55), fps=9, loop=False)
    A["stagger"] = dict(frames=human_stagger(140, arm_n=(8, 78), arm_f=(20, 44), dx=-3, lean=-14, wind=-10, spark_c="#ffe066", s=1.55), fps=8, loop=False)
    dfr = human_death(150, scale=1.55, arm_hang=(26, 74), arm_f=(34, 56), wind=-10, dust_c="#c8b4ac",
                      arm_lying=(165, 145), arm_f_lying=(150, 130), spark_c="#ff9a4c",
                      final_fx=[dict(kind="flame", items=[(-30, -8, ["#ff7a2e", "#ffd24a"], 5, 12), (4, -10, ["#ff7a2e", "#ffd24a"], 4, 9)], alpha=200)])
    tune_boss_death(dfr, 1.55, dx=-10.0, py=-16.0, leg_lying=(75, 115), leg_lying_f=(68, 110))
    A["death"] = dict(frames=dfr, fps=7, loop=False)

    # phase 4: 紅蓮の目醒め — flame vortex, club overhead
    A["phase"] = dict(frames=[
        P(dx=-9, lean=10, leg_n=knee(30, 40), leg_f=knee(-32, 24), arm_n=(40, 74), two_hand=True, grip_back=9, weapon=-88, ik_bend=1, htilt=-2, face="angry", wind=8, cloth_amp=1.4, sword_glow=1,
          fx=[dict(kind="flame", z="back", cx=0, cy=-30, items=[(-20, 2, ["#ff7a2e", "#ffd24a"], 10, 24), (0, 4, ["#ff7a2e", "#ffd24a"], 12, 28), (20, 2, ["#ff7a2e", "#ffd24a"], 10, 24)], alpha=230),
              dict(kind="ring", z="back", cx=0, cy=-36, r0=34, r1=44, n=16, c=["#ff8a36", "#ffe9b8"], alpha=170)]),
        P(dx=-8, lean=6, leg_n=knee(30, 44), leg_f=knee(-34, 26), arm_n=(52, 86), two_hand=True, grip_back=9, weapon=-108, ik_bend=1, htilt=-4, face="angry", wind=12, cloth_amp=1.7, sword_glow=2,
          fx=[dict(kind="flame", z="back", cx=0, cy=-34, items=[(-26, 2, ["#ff7a2e", "#ffd24a"], 12, 34), (-8, 4, ["#ffd24a", "#fff3b0"], 11, 28), (10, 2, ["#ffd24a", "#fff3b0"], 11, 30), (26, 4, ["#ff7a2e", "#ffd24a"], 11, 26)], alpha=245),
              dict(kind="ring", z="back", cx=0, cy=-42, r0=44, r1=64, n=22, c=["#ff8a36", "#ffe9b8", "#ffffff"], alpha=230),
              dict(kind="burst", z="back", cx=0, cy=-46, r=26, n=12, c=["#fff3b0", "#ff8a36"], alpha=220),
              dict(kind="spark", z="back", cx=-34, cy=-52, s=6, c="#ffffff", c2="#ff8a36"),
              dict(kind="spark", z="back", cx=34, cy=-48, s=5, c="#fff3b0", c2="#ff8a36")]),
        P(dx=-7, lean=2, bob=-2, leg_n=knee(30, 46), leg_f=knee(-34, 28), arm_n=(60, 94), two_hand=True, grip_back=9, weapon=-118, ik_bend=1, htilt=-6, face="angry", wind=14, cloth_amp=1.9, sword_glow=2,
          fx=[dict(kind="flame", z="back", cx=0, cy=-36, items=[(-28, 2, ["#ff7a2e", "#ffd24a"], 13, 38), (-10, 4, ["#ffd24a", "#fff3b0"], 13, 34), (8, 2, ["#ffd24a", "#fff3b0"], 13, 36), (26, 4, ["#ff7a2e", "#ffd24a"], 12, 30), (0, -12, ["#fff3b0", "#ffffff"], 9, 20)], alpha=250),
              dict(kind="ring", z="back", cx=0, cy=-44, r0=50, r1=72, n=24, c=["#ff8a36", "#ffe9b8", "#ffffff"], alpha=240),
              dict(kind="ring", z="back", cx=0, cy=-44, r0=28, r1=42, n=18, c=["#ffd24a", "#fff3b0"], alpha=215),
              dict(kind="burst", z="back", cx=0, cy=-48, r=32, n=12, c=["#ffffff", "#ffd24a"], alpha=230)]),
        P(dx=-10, lean=8, leg_n=knee(30, 38), leg_f=knee(-32, 24), arm_n=(44, 72), two_hand=True, grip_back=9, weapon=-60, ik_bend=1, htilt=-1, face="angry", wind=6, sword_glow=2,
          fx=[dict(kind="flame", z="back", cx=0, cy=-28, items=[(-18, 2, ["#ff7a2e", "#ffd24a"], 8, 18), (18, 2, ["#ff7a2e", "#ffd24a"], 8, 18)], alpha=200)]),
    ], fps=7, loop=False)
    return A


def make_enma():
    return register(dict(
        key="boss_enma", frame=128, origin=(0.5, 0.9375), anchor=(64, 120), pal=ENMA_PAL,
        geom=boss_geom(thigh=18.5, shin=17.5, sole=4.0, torso=37.5, neck=4.0, arm_l1=18.0, arm_l2=18.0,
                       arm_w=(14.0, 12.5, 12.0, 9.5), hand_r=6.0, hip_split=5.5, sh_w=34.0, sh_near=0.22, sh_far=0.30,
                       sh_y=3.0, torso_w_bot=29.0, torso_w_top=38.0, torso_bulge=5.0, thigh_w=15.0, shin_w=12.5,
                       head_rx=12.5, head_ry=12.0, head_off=2.5, foot_len=11.0, foot_h=6.0, neck_w=10.0, leg_hi=False, arm_hi=False, knee_guard=True),
        back=enma_back, outfit=enma_outfit, head=enma_head, front=lambda d, c: None, weapon=enma_weapon,
        anims=enma_anims(), label="Enma", outline=(22, 8, 16), cape_amp=4.5,
    ))


make_enma()


# ==================== BOSS 3: SEKKA (氷刃の舞姫・雪華) =====================

SEKKA_PAL = dict(
    skin="#f2e2e2", skin_hi="#fff6f6", hair="#1a2238", hair_hi="#465a94", eye="#3a6ab8", mouth="#c94a6a",
    torso="#f0f5fc", torso_hi="#ffffff", robe="#eef4fc", robe_sh="#bcd4ee", robe_deep="#8ab0dc",
    ice="#a8e0ff", ice_hi="#e6f8ff", ice_deep="#4a8ccc", indigo="#2c4a8c", indigo_hi="#4a6cc0",
    gold="#f2d28a", sash="#2c4a8c", crimson="#e0486a", arm="#eef4fc", hand="#f4e4e4", bracer="#a8d4f4",
    blade="#f4fbff", edge="#ffffff", blade_sh="#9fdcff", spirit="#a8e8ff", snow="#ffffff", snow2="#bfe8ff",
    pants="#bcd4ee", boot="#8ab0dc", knee="#a8e0ff",
)


def draw_ice_fan(d, grip, wdir, pal, radius=15.0, spread=76.0, glow=None):
    wperp = (wdir[1], -wdir[0])

    def ray(ang_off, r):
        a = math.radians(ang_off)
        dx = wdir[0] * math.cos(a) + wperp[0] * math.sin(a)
        dy = wdir[1] * math.cos(a) + wperp[1] * math.sin(a)
        return (grip[0] + dx * r, grip[1] + dy * r)

    # outer icy fan with four sharp blade tips
    n = 8
    half = spread * 0.5
    outer = [grip]
    for i in range(n + 1):
        ang = lerp(-half, half, i / n)
        tip = 3.0 if i % 2 == 1 else 0.0
        outer.append(ray(ang, radius + tip))
    poly(d, outer, pal["ice_deep"])
    inner = [grip]
    for i in range(n + 1):
        ang = lerp(-half * 0.90, half * 0.90, i / n)
        inner.append(ray(ang, radius - 2.8))
    poly(d, inner, pal["ice_hi"])
    # pale blue wash + snowflake / diamond motif
    wash = [grip] + [ray(lerp(-half * 0.8, half * 0.8, i / 6), radius * 0.68) for i in range(7)]
    poly(d, wash, pal["ice"])
    c0 = ray(0, radius * 0.46)
    for k in range(4):
        a = k * math.pi / 4 + 0.4
        line(d, (c0[0] - math.cos(a) * 3.6, c0[1] - math.sin(a) * 3.6),
             (c0[0] + math.cos(a) * 3.6, c0[1] + math.sin(a) * 3.6), col(pal["indigo_hi"]), 1)
    dot(d, c0[0] - 0.5, c0[1] - 0.5, pal["edge"], 2)
    # ribs
    for k in range(-2, 3):
        ang = half * 0.86 * k / 2.6
        line(d, grip, ray(ang, radius - 3.0), col(pal["indigo"]), 1)
    # glowing rim highlights
    for i in range(0, n, 2):
        line(d, ray(lerp(-half, half, (i + 0.3) / n), radius - 1.0), ray(lerp(-half, half, (i + 1) / n), radius + 2.0),
             col(pal["snow"]), 1)
    # pivot cap and tassel
    ell(d, grip[0], grip[1], 2.4, 2.4, pal["gold"])
    dot(d, grip[0] - 0.5, grip[1] - 0.5, pal["snow"], 1)
    t0 = add(grip, wdir, -1.8)
    t1 = add(t0, wdir, -4.0)
    capsule(d, t0, t1, 2.4, 1.4, pal["crimson"])
    if glow:
        for k in range(-1, 2):
            ang = half * 0.6 * k
            line(d, ray(ang, radius * 0.35), ray(ang, radius + 1.5), col(glow), 1)


def _ice_crystal(d, cx, cy, s, c_hi, c_lo, ang=0.0):
    a = math.radians(ang)
    dx, dy = math.cos(a) * s, math.sin(a) * s
    nx, ny = -math.sin(a) * s * 0.42, math.cos(a) * s * 0.42
    poly(d, [(cx + dx, cy + dy), (cx + nx, cy + ny), (cx - dx, cy - dy), (cx - nx, cy - ny)], c_hi)
    poly(d, [(cx + dx, cy + dy), (cx + nx, cy + ny), (cx - dx * 0.2, cy - dy * 0.2)], c_lo)
    line(d, (cx - dx * 0.6, cy - dy * 0.6), (cx + dx * 0.7, cy + dy * 0.7), col("#ffffff"), 1)


def sekka_robe(d, ctx):
    pal = SEKKA_PAL
    tp = ctx["torso_pt"]
    ph = ctx["phase"]
    wind = ctx["pose"].get("wind", 0.0)
    top = tp(0.30, 0.0)
    bottom_y = ctx["ay"] - 4.0
    if top[1] + 7 > bottom_y:
        bottom_y = top[1] + 7
    h = bottom_y - top[1]
    sway = 2.4 * math.sin(ph * 0.9)
    w_top, w_bot = 8.2, 19.0 + 1.6 * math.sin(ph * 0.7 + 0.6)
    left = [(top[0] - w_top, top[1]), (top[0] - (w_top + w_bot) * 0.52, top[1] + h * 0.5), (top[0] - w_bot + sway * 0.4, bottom_y)]
    right = [(top[0] + w_top, top[1]), (top[0] + (w_top + w_bot) * 0.52, top[1] + h * 0.5), (top[0] + w_bot + sway, bottom_y)]
    hem = []
    n = 8
    for i in range(n + 1):
        t = i / n
        hem.append((lerp(left[-1][0], right[-1][0], t), bottom_y + (1.4 if i % 2 == 0 else 0.0)))
    poly(d, left + hem + right[::-1], pal["robe"])
    # shaded back folds
    poly(d, [top, left[1], left[2], hem[2], hem[0], left[-1]], pal["robe_sh"])
    # ice-blue hem band
    hb = [(p[0], p[1] - 4.2) for p in hem]
    poly(d, hb + hem[::-1], pal["ice"])
    hb2 = [(p[0], p[1] - 2.0) for p in hem]
    poly(d, hb2 + hem[::-1], pal["indigo"])
    # front opening panel (deep blue underskirt)
    poly(d, [(top[0] + 2.0, top[1] + 2), (top[0] + 6.6, top[1] + 3), (right[2][0] - 4.0, bottom_y), (right[2][0] - 11.0, bottom_y)], pal["ice_deep"])
    line(d, (top[0] + 4.2, top[1] + 5), (right[2][0] - 7.2, bottom_y - 1), col(pal["ice_hi"]), 1)
    # white outer flap edge with gold trim
    poly(d, [(top[0] + 6.6, top[1] + 3), (top[0] + 8.4, top[1] + 4), (right[2][0] - 2.6, bottom_y), (right[2][0] - 4.0, bottom_y)], pal["torso_hi"])
    # fold lines and snowflake diamonds
    line(d, (top[0] - 3.0, top[1] + 5), (left[2][0] + 5.0, bottom_y - 1), col(pal["robe_sh"]), 1)
    line(d, (top[0] - 0.6, top[1] + 8), (top[0] - 2.4 + sway, bottom_y - 2), col(pal["robe_deep"]), 1)
    for t, yy in ((0.22, 0.55), (0.40, 0.30), (0.62, 0.62), (0.80, 0.38)):
        px = lerp(left[-1][0], right[-1][0], t) + sway * 0.5
        pyy = lerp(top[1], bottom_y, yy)
        _ice_crystal(d, px, pyy, 3.0, pal["ice"], pal["ice_deep"], 45)


def sekka_back(d, ctx):
    pal = SEKKA_PAL
    pose = ctx["pose"]
    ph = ctx["phase"]
    wind = pose.get("wind", 0.0)
    amp = pose.get("cloth_amp", 1.0)
    tp = ctx["torso_pt"]
    # long flowing back train (two white ribbons)
    for k, (a0, ln, w0) in enumerate(((-128.0, 7.2, 12.0), (-114.0, 6.2, 9.5))):
        start = tp(0.70, -7.5 - 1.8 * k)
        pts = ribbon_pts(start, a0 + wind * 0.55, ln, 4, ph * 0.8 + k * 1.3, 4.6 * amp, 0.8, curve=-0.03)
        cols = [pal["robe_sh"], pal["robe"], pal["torso_hi"], pal["robe"], pal["ice"]] if k == 0 else [pal["robe_sh"], pal["robe_sh"], pal["robe"], pal["ice"]]
        draw_ribbon(d, pts, [w0, w0 + 2, w0 + 0.5, w0 - 2.5, 3.5], cols)
        for i in (1, 2):
            line(d, add(pts[i], (0, 3.2)), add(pts[i + 1], (0, 2.8)), col(pal["ice"]), 1)
    # long dark hair (three tails)
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    start = add(add(H, hperp, -5.6), hup, 2.0)
    for k, (off, ln, a0, w0) in enumerate(((0.0, 7.4, -116.0, 8.4), (2.4, 6.6, -104.0, 6.6), (-1.0, 6.0, -130.0, 5.6))):
        pts = ribbon_pts(add(start, (0, off)), a0 + wind * 0.5, ln, 5, ph * 0.85 + k * 1.2, 3.8 * amp, 0.82, curve=0.045)
        cols = [pal["hair"], pal["hair_hi"] if k == 0 else pal["hair"], pal["hair"], shade(pal["hair"], -0.2)]
        draw_ribbon(d, pts, [w0, w0, w0 - 0.4, w0 - 1.4, w0 - 2.6, 1.6], cols)
        for i in (1, 2):
            line(d, add(pts[i], (0.4, -1.0)), add(pts[i + 1], (0.4, -0.8)), col(pal["hair_hi"] if k == 0 else shade(pal["hair_hi"], -0.25)), 1)
    # floating ice shards orbiting behind
    for k, (ox, oy, s, phs) in enumerate(((-30, -50, 4.2, 0.0), (26, -66, 3.6, 2.0), (-22, -22, 3.0, 4.1), (34, -34, 3.2, 5.2))):
        px = ctx["ax"] + ox + math.sin(ph * 0.8 + phs) * 3.0
        py = ctx["ay"] + oy + math.cos(ph * 0.7 + phs) * 3.0
        _ice_crystal(d, px, py, s, pal["ice_hi"], pal["ice"], 20 + math.sin(ph + phs) * 18)
        dot(d, px - s * 0.3, py - s * 0.4, "#ffffff", 1)


def sekka_outfit(d, ctx):
    pal = SEKKA_PAL
    tp = ctx["torso_pt"]
    sekka_robe(d, ctx)
    # white kimono collar crossed, indigo edging
    for sgn, c in ((1, pal["indigo"]), (-1, pal["indigo_hi"])):
        a = tp(0.94, -5.0 * sgn - 0.8)
        b = tp(0.62, -0.2 * sgn)
        c2 = tp(0.26, 2.4 * sgn)
        capsule(d, a, b, 3.8, 3.2, c)
        capsule(d, b, c2, 3.2, 2.8, c)
    capsule(d, tp(0.92, -3.4), tp(0.64, -0.6), 2.0, 1.8, "#ffffff")
    capsule(d, tp(0.92, 3.2), tp(0.64, -0.2), 2.0, 1.8, pal["robe_sh"])
    poly(d, [tp(0.96, 0.0), tp(0.80, 3.2), tp(0.54, 0.0), tp(0.80, -1.6)], pal["ice_deep"])
    # obi sash: indigo with gold cord and icy bow
    capsule(d, tp(0.32, -8.2), tp(0.32, 8.2), 5.2, 5.2, pal["sash"])
    capsule(d, tp(0.38, -7.6), tp(0.38, 7.6), 1.8, 1.8, pal["gold"])
    capsule(d, tp(0.27, -7.4), tp(0.27, 7.4), 2.0, 2.0, pal["indigo_hi"])
    for sgn in (-1, 1):
        b0 = tp(0.32, 2.4)
        b1 = add(b0, (sgn * 4.5, -2.6))
        capsule(d, b0, b1, 3.0, 4.8, pal["ice_hi"])
        capsule(d, add(b0, (0, 0.8)), add(b1, (0, 1.2)), 1.6, 2.6, pal["ice"])
    ell(d, *tp(0.32, 2.4), 3.0, 3.0, pal["gold"])
    dot(d, *tp(0.32, 2.4), pal["ice_deep"], 2)
    # frost shoulder capes on both shoulders
    q = ctx["shN"]
    ell(d, q[0] - 1.2, q[1] + 1.2, 7.4, 4.6, pal["torso_hi"])
    ell(d, q[0] - 1.6, q[1] + 0.2, 5.6, 2.8, pal["ice_hi"])
    line(d, (q[0] - 6.4, q[1] + 3.4), (q[0] + 5.4, q[1] + 3.2), col(pal["ice"]), 1)
    dot(d, q[0] - 1.4, q[1] + 1.4, pal["gold"], 2)
    # snowflake crest on chest
    c0 = tp(0.72, 3.4)
    for k in range(3):
        a = k * math.pi / 3
        line(d, (c0[0] - math.cos(a) * 2.6, c0[1] - math.sin(a) * 2.6), (c0[0] + math.cos(a) * 2.6, c0[1] + math.sin(a) * 2.6),
             col(pal["ice_deep"]), 1)
    dot(d, c0[0] - 0.5, c0[1] - 0.5, pal["gold"], 2)


def sekka_head(d, ctx):
    pal = SEKKA_PAL
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    rx, ry = ctx["g"]["head_rx"], ctx["g"]["head_ry"]

    def hp(u, v):
        return (H[0] + hperp[0] * u + hup[0] * v, H[1] + hperp[1] * u + hup[1] * v)

    # hair crown
    ell(d, *hp(-1.2, 1.8), rx * 1.02, ry * 0.96, pal["hair"])
    ell(d, *hp(-3.0, 3.4), rx * 0.66, ry * 0.54, pal["hair_hi"])
    ell(d, *hp(1.4, -0.8), rx * 0.80, ry * 0.78, pal["skin"])
    ell(d, *hp(3.0, -1.2), rx * 0.46, ry * 0.42, pal["skin_hi"])
    # hime-cut bangs and long side locks
    poly(d, [hp(-4.8, 4.4), hp(4.4, 5.2), hp(4.8, 3.0), hp(2.6, 2.6), hp(2.0, 0.8), hp(0.8, 2.8), hp(-1.0, 0.8), hp(-1.6, 2.8), hp(-4.6, 0.6)], pal["hair"])
    poly(d, [hp(-4.6, 2.0), hp(-1.6, 2.4), hp(-1.0, -4.4), hp(-3.4, -5.6), hp(-5.2, -2.0)], pal["hair"])
    line(d, hp(-3.0, 4.8), hp(1.6, 5.2), col(pal["hair_hi"]), 1)
    line(d, hp(-4.4, -1.0), hp(-3.0, -4.4), col(pal["hair_hi"]), 1)
    # eye: cool, half-lidded
    face = ctx["pose"].get("face", "normal")
    ex, ey = hp(3.4, -0.2)
    if face in ("hurt", "dead"):
        line(d, (ex - 1, ey - 1), (ex + 1, ey + 1), col(pal["indigo"]), 1)
        line(d, (ex - 1, ey + 1), (ex + 1, ey - 1), col(pal["indigo"]), 1)
    elif face == "closed":
        line(d, (ex - 1, ey + 1), (ex + 2, ey + 1), col(pal["indigo"]), 1)
        line(d, (ex, ey), (ex + 1, ey), col(pal["indigo"]), 1)
    else:
        rect(d, ex - 1, ey, ex + 1, ey + 1, pal["indigo"])
        dot(d, ex + 1, ey, pal["ice_hi"], 1)
        line(d, (ex - 2, ey - 2), (ex + 2, ey - 2), col(pal["hair"]), 1)
        line(d, (ex + 2, ey - 2), (ex + 3, ey - 1), col(pal["hair"]), 1)
    # crimson lips
    mx, my = hp(4.2, -3.6)
    dot(d, mx - 0.4, my, pal["mouth"], 2)
    dot(d, mx + 1.2, my, pal["mouth"], 1)
    # ice tiara: three crystal spikes at the hairline
    for off, ln, u in ((-4.2, 5.0, 20), (-1.8, 7.0, 6), (0.6, 4.6, -10)):
        b = hp(u, 6.6)
        _ice_crystal(d, b[0] + off * 0.3, b[1] - ln * 0.35, ln * 0.62, pal["ice_hi"], pal["ice"], 90 + off)
    line(d, hp(-5.6, 6.2), hp(4.0, 6.8), col(pal["gold"]), 1)
    # crystal hairpins on both sides (long dangling shards)
    for u, v, ln in ((-5.2, 5.4, 15.0), (4.6, 6.0, 8.5)):
        b = hp(u, v)
        _ice_crystal(d, b[0] - 1.5, b[1] + ln * 0.30, ln * 0.36, pal["ice_hi"], pal["ice"], 100)
        _ice_crystal(d, b[0] - 1.5, b[1] + ln * 0.66, ln * 0.24, pal["snow"], pal["ice_deep"], 100)
        dot(d, b[0] - 1.5, b[1] - 1.5, pal["gold"], 2)
        _ice_crystal(d, b[0] - 2.5, b[1] - 3.0, 3.2, pal["ice_hi"], pal["ice"], 40)
    # small crimson accent ribbon at the nape
    ell(d, *hp(-5.4, 1.0), 2.0, 1.8, pal["crimson"])


def sekka_front(d, ctx):
    pose = ctx["pose"]
    if pose.get("offhand", True) and not pose.get("hide_weapon", False):
        wdir2 = vec(pose.get("offhand_angle", -28.0))
        draw_ice_fan(d, ctx["handF"], wdir2, SEKKA_PAL, radius=13.5, spread=72.0,
                     glow=SEKKA_PAL["snow"] if pose.get("sword_glow", 0) >= 2 else None)


def sekka_weapon(d, ctx):
    pose = ctx["pose"]
    draw_ice_fan(d, ctx["grip"], ctx["wdir"], SEKKA_PAL, radius=15.0, spread=78.0,
                 glow=SEKKA_PAL["snow"] if pose.get("sword_glow", 0) >= 1 else None)


def sekka_anims():
    A = {}
    ARC = ["#ffffff", "#e6f8ff", "#8fdcff"]
    ARC2 = ["#bfe8ff", "#6ab8f0", "#2c5aa0"]
    SNOW = [(-26, -58, "#ffffff", 2), (18, -66, "#bfe8ff", 2), (-14, -34, "#e6f8ff", 2), (30, -40, "#ffffff", 1), (-34, -20, "#bfe8ff", 1), (10, -74, "#e6f8ff", 1)]

    def spose(**kw):
        d = P(py=-16, lean=4, arm_n=(24, 58), arm_f=(-18, 14), weapon=42, offhand_angle=-28, htilt=-1, face="normal")
        d.update(kw)
        return d

    # idle 4: floating, fans spread, snow drifting
    base = spose()
    fr = []
    for i in range(4):
        s = math.sin(2 * math.pi * i / 4)
        fr.append(dp(base, py=-16 + round(s * 1.2), lean=4 + 1.0 * s, arm_n=(24 + 2 * s, 58 + 3 * s), weapon=42 + 3 * s,
                     arm_f=(-18 - 2 * s, 14 + 2.5 * s), offhand_angle=-28 - 3 * s, wind=2.5 * s, htilt=-1 + 1.0 * s,
                     fx=[dict(kind="ice", items=[(px + 3 * s, py_, pc, ps, 20 + 30 * s) for (px, py_, pc, ps) in SNOW[:4]], alpha=200)]))
    A["idle"] = dict(frames=fr, fps=6, loop=True)

    # walk 6: gliding dance
    fr = []
    for i in range(6):
        s = math.sin(2 * math.pi * i / 6)
        c = math.cos(2 * math.pi * i / 6)
        fr.append(spose(py=-16 + round(s * 1.4), dx=round(1.2 * c), lean=8 + 2.0 * s, arm_n=(30 + 6 * s, 62 + 5 * s),
                        weapon=46 + 6 * s, arm_f=(-22 - 8 * s, 12 - 6 * s), offhand_angle=-32 - 8 * s, htilt=-3, wind=8 * s,
                        fx=[dict(kind="ice", items=[(px - 4 * s, py_, pc, ps, 15 + 40 * s) for (px, py_, pc, ps) in SNOW[:3]], alpha=170)]))
    A["walk"] = dict(frames=fr, fps=7, loop=True)

    # windup 4: rise, raising both fans, ice shards gather
    A["windup"] = dict(frames=[
        spose(dx=-1, py=-17, lean=0, arm_n=(54, 86), arm_f=(28, 66), weapon=86, offhand_angle=64, htilt=-2, face="angry", wind=2,
              fx=[dict(kind="ring", z="back", cx=0, cy=-48, r0=24, r1=30, n=12, c=["#8fdcff", "#ffffff"], alpha=130),
                  dict(kind="ice", items=[(-28, -44, "#bfe8ff", 3, 40), (26, -56, "#e6f8ff", 3, 120)], alpha=220)]),
        spose(dx=-2, py=-18, lean=-3, arm_n=(74, 106), arm_f=(52, 88), weapon=112, offhand_angle=92, htilt=-3, face="angry", wind=4,
              fx=[dict(kind="ring", z="back", cx=0, cy=-52, r0=30, r1=38, n=16, c=["#8fdcff", "#e6f8ff"], alpha=170),
                  dict(kind="ice", items=[(-34, -40, "#bfe8ff", 4, 30), (-26, -66, "#ffffff", 3, 80), (30, -60, "#e6f8ff", 4, 130), (34, -34, "#8fdcff", 3, 170)], alpha=240)]),
        spose(dx=-2, py=-19, bob=-1, lean=-5, arm_n=(90, 122), arm_f=(68, 104), weapon=132, offhand_angle=112, htilt=-4, face="angry", wind=6, sword_glow=2,
              fx=[dict(kind="ring", z="back", cx=0, cy=-54, r0=36, r1=48, n=20, c=["#8fdcff", "#e6f8ff", "#ffffff"], alpha=220),
                  dict(kind="glint", cx=8, cy=-64, s=6, c="#ffffff", c2="#8fdcff"),
                  dict(kind="ice", items=[(-38, -38, "#bfe8ff", 4, 20), (-32, -64, "#ffffff", 4, 70), (-12, -78, "#e6f8ff", 3, 10),
                                          (30, -66, "#e6f8ff", 4, 120), (38, -40, "#8fdcff", 4, 160), (24, -78, "#ffffff", 3, 100)], alpha=250)]),
        spose(dx=-2, py=-19, bob=-1, lean=-4, arm_n=(88, 120), arm_f=(66, 102), weapon=130, offhand_angle=110, htilt=-3, face="angry", wind=5, sword_glow=2,
              fx=[dict(kind="ring", z="back", cx=0, cy=-52, r0=32, r1=42, n=16, c=["#8fdcff", "#e6f8ff"], alpha=180)]),
    ], fps=9, loop=False)

    # attack 4: whirling ice fans
    A["attack"] = dict(frames=[
        spose(dx=-2, py=-18, lean=2, arm_n=(70, 100), arm_f=(40, 80), weapon=112, offhand_angle=92, htilt=0, face="angry", wind=6,
              fx=[dict(kind="arc", z="back", cx=0, cy=-50, r=38, a0=-110, a1=-176, w=9, c=ARC2, alpha=150)]),
        spose(dx=-3, py=-17, lean=14, arm_n=(52, 44), arm_f=(-20, 30), weapon=46, offhand_angle=-40, htilt=4, face="angry", wind=20, cloth_amp=1.5, sword_glow=1,
              fx=[dict(kind="arc", cx=4, cy=-52, r=48, a0=-158, a1=54, w=14, c=ARC, alpha=248),
                  dict(kind="arc", cx=4, cy=-52, r=40, a0=-134, a1=26, w=9, c=ARC2, alpha=185),
                  dict(kind="ice", items=[(34, -42, "#ffffff", 5, 40), (28, -20, "#bfe8ff", 4, 80), (40, -64, "#e6f8ff", 4, 15), (16, -74, "#bfe8ff", 3, 110)], alpha=250),
                  dict(kind="spark", cx=38, cy=-32, s=6, c="#ffffff", c2="#8fdcff")]),
        spose(dx=-2, py=-18, lean=6, arm_n=(62, 92), arm_f=(20, 58), weapon=112, offhand_angle=84, htilt=-4, face="angry", wind=16, cloth_amp=1.5, sword_glow=1,
              fx=[dict(kind="arc", cx=6, cy=-50, r=48, a0=40, a1=-154, w=13, c=ARC, alpha=240),
                  dict(kind="arc", cx=6, cy=-50, r=40, a0=18, a1=-126, w=8, c=ARC2, alpha=175),
                  dict(kind="ice", items=[(32, -56, "#e6f8ff", 5, 120), (36, -32, "#ffffff", 4, 160), (18, -72, "#bfe8ff", 4, 70), (40, -46, "#8fdcff", 3, 20)], alpha=250),
                  dict(kind="spark", cx=26, cy=-62, s=5, c="#ffffff", c2="#8fdcff")]),
        spose(dx=-1, py=-16, lean=6, arm_n=(32, 62), arm_f=(-12, 26), weapon=52, offhand_angle=-24, htilt=0, face="normal", wind=8, cloth_amp=1.2,
              fx=[dict(kind="ice", items=[(26, -46, "#bfe8ff", 3, 50), (34, -30, "#e6f8ff", 2, 20)], alpha=220)]),
    ], fps=11, loop=False)

    A["recover"] = dict(frames=[
        spose(dx=0, py=-16, lean=6, arm_n=(28, 60), arm_f=(-14, 20), weapon=48, offhand_angle=-26, htilt=0, wind=4, cloth_amp=1.1),
        dp(base),
        dp(base, py=-15),
    ], fps=9, loop=False)

    # cast 4: 吹雪の陣 — fans raised, blizzard circle and crystals
    A["cast"] = dict(frames=[
        spose(dx=-1, py=-17, lean=0, arm_n=(66, 98), arm_f=(54, 94), weapon=100, offhand_angle=88, htilt=-3, face="angry", wind=6, cloth_amp=1.4, sword_glow=1,
              fx=[dict(kind="ring", z="back", cx=0, cy=-54, r0=30, r1=38, n=16, c=["#8fdcff", "#e6f8ff"], alpha=150),
                  dict(kind="ice", items=[(-34, -40, "#bfe8ff", 4, 60), (34, -44, "#e6f8ff", 4, 130), (-20, -70, "#ffffff", 3, 20), (24, -72, "#bfe8ff", 3, 100)], alpha=230)]),
        spose(dx=-1, py=-19, lean=-2, arm_n=(84, 114), arm_f=(76, 112), weapon=120, offhand_angle=108, htilt=-5, face="angry", wind=10, cloth_amp=1.7, sword_glow=2,
              fx=[dict(kind="ring", z="back", cx=0, cy=-56, r0=40, r1=52, n=22, c=["#8fdcff", "#e6f8ff"], alpha=200),
                  dict(kind="ring", z="back", cx=0, cy=-56, r0=22, r1=30, n=14, c=["#ffffff", "#bfe8ff"], alpha=170),
                  dict(kind="ice", items=[(-40, -30, "#bfe8ff", 5, 70), (-42, -58, "#e6f8ff", 4, 30), (-20, -82, "#ffffff", 4, 10),
                                          (38, -64, "#e6f8ff", 5, 120), (44, -34, "#8fdcff", 4, 160), (20, -84, "#ffffff", 4, 95)], alpha=250)]),
        spose(dx=0, py=-20, bob=-1, lean=-4, arm_n=(92, 122), arm_f=(86, 122), weapon=130, offhand_angle=116, htilt=-7, face="angry", wind=14, cloth_amp=1.9, sword_glow=2,
              fx=[dict(kind="ring", z="back", cx=0, cy=-56, r0=46, r1=56, n=24, c=["#8fdcff", "#e6f8ff", "#ffffff"], alpha=235),
                  dict(kind="ring", z="back", cx=0, cy=-56, r0=28, r1=38, n=18, c=["#ffffff", "#bfe8ff"], alpha=200),
                  dict(kind="burst", z="back", cx=0, cy=-58, r=30, n=12, c=["#ffffff", "#8fdcff"], alpha=220),
                  dict(kind="glint", z="back", cx=2, cy=-78, s=8, c="#ffffff", c2="#8fdcff"),
                  dict(kind="ice", items=[(-44, -28, "#bfe8ff", 5, 80), (-46, -58, "#ffffff", 5, 40), (-26, -84, "#e6f8ff", 4, 15),
                                          (42, -66, "#ffffff", 5, 125), (48, -34, "#8fdcff", 5, 165), (24, -86, "#e6f8ff", 4, 100),
                                          (-6, -90, "#ffffff", 4, 90), (16, -14, "#bfe8ff", 4, 30), (-22, -12, "#e6f8ff", 3, 150)], alpha=255)]),
        spose(dx=0, py=-17, lean=2, arm_n=(58, 90), arm_f=(44, 80), weapon=92, offhand_angle=76, htilt=-2, face="normal", wind=8, cloth_amp=1.4, sword_glow=1,
              fx=[dict(kind="ice", items=[(-32, -40, "#bfe8ff", 3, 40), (30, -44, "#e6f8ff", 3, 110)], alpha=220)]),
    ], fps=9, loop=False)

    # dash 3: frozen glide with shard trail
    A["dash"] = dict(frames=[
        spose(dx=-5, py=-15, lean=24, arm_n=(-6, 26), arm_f=(-42, -18), weapon=22, offhand_angle=-48, htilt=-8, face="angry", wind=30, cloth_amp=1.7,
              fx=[dict(kind="ice", items=[(-36, -30, "#bfe8ff", 4, 10), (-42, -48, "#e6f8ff", 3, 40)], alpha=220),
                  dict(kind="streak", z="back", x=-8, y=26, len=26, c="#bfe8ff", alpha=180, w=2)]),
        spose(dx=0, py=-17, lean=32, arm_n=(-14, 18), arm_f=(-50, -30), weapon=10, offhand_angle=-58, htilt=-12, face="angry", wind=40, cloth_amp=1.9,
              fx=[dict(kind="streak", z="back", x=-6, y=20, len=38, c="#ffffff", alpha=210, w=2),
                  dict(kind="streak", z="back", x=-8, y=32, len=42, c="#bfe8ff", alpha=190, w=2),
                  dict(kind="streak", z="back", x=-10, y=44, len=30, c="#8fdcff", alpha=170),
                  dict(kind="ice", items=[(-44, -22, "#ffffff", 5, 10), (-50, -40, "#bfe8ff", 4, 35), (-38, -56, "#e6f8ff", 4, 65), (-30, -64, "#8fdcff", 3, 90)], alpha=250),
                  dict(kind="dust", z="back", cx=-10, cy=-6, puffs=[(-34, 0, 5, "#d0e8f8"), (-42, -5, 4, "#9cc0e0")])]),
        spose(dx=2, py=-16, lean=20, arm_n=(2, 34), arm_f=(-32, -4), weapon=28, offhand_angle=-38, htilt=-6, face="angry", wind=24, cloth_amp=1.5,
              fx=[dict(kind="ice", items=[(-36, -34, "#bfe8ff", 4, 20), (-40, -52, "#e6f8ff", 3, 50)], alpha=200)]),
    ], fps=13, loop=False)

    # hurt 2 (graceful, floating back)
    A["hurt"] = dict(frames=[
        spose(dx=-4, py=-15, lean=-18, arm_n=(52, 98), arm_f=(-58, -24), weapon=104, offhand_angle=76, htilt=-12, face="hurt", wind=-12, hdx=-1, tali_spread=1.0,
              fx=[dict(kind="spark", cx=8, cy=-46, s=6, c="#ffffff", c2="#ff8ab8"),
                  dict(kind="ice", items=[(18, -58, "#e6f8ff", 4, 60), (26, -40, "#bfe8ff", 3, 20)], alpha=240),
                  dict(kind="streak", z="back", x=-6, y=30, len=16, c="#bfe8ff", alpha=200, w=2)]),
        spose(dx=-3, py=-13, lean=-25, arm_n=(30, 74), arm_f=(-66, -42), weapon=132, offhand_angle=96, htilt=-16, face="hurt", wind=-8, hdx=-1, hdy=-1,
              fx=[dict(kind="spark", cx=2, cy=-44, s=4, c="#ffd0e0", c2="#ff8ab8"),
                  dict(kind="ice", items=[(-30, -44, "#bfe8ff", 4, 40), (16, -64, "#e6f8ff", 3, 100), (28, -32, "#8fdcff", 3, 140)], alpha=230)]),
    ], fps=11, loop=False)

    # stagger 3
    A["stagger"] = dict(frames=[
        spose(dx=-3, py=-14, lean=-12, arm_n=(34, 80), arm_f=(-48, -10), weapon=88, offhand_angle=58, htilt=-8, face="hurt", wind=-8,
              fx=[dict(kind="spark", cx=0, cy=-52, s=6, c="#ffffff", c2="#bfe8ff")]),
        spose(dx=-5, py=-12, lean=-22, arm_n=(12, 100), arm_f=(-64, -34), weapon=116, offhand_angle=84, htilt=-18, face="hurt", wind=-16, hdx=-1, hdy=1,
              fx=[dict(kind="spark", cx=-4, cy=-54, s=8, c="#ffffff", c2="#bfe8ff"),
                  dict(kind="ring", cx=0, cy=-54, r0=24, r1=34, n=12, c=["#bfe8ff", "#ffffff"], alpha=210),
                  dict(kind="ice", items=[(-32, -40, "#e6f8ff", 4, 30), (26, -62, "#ffffff", 4, 110), (-12, -72, "#bfe8ff", 3, 70)], alpha=240)]),
        spose(dx=-2, py=-14, lean=-6, arm_n=(28, 74), arm_f=(-28, 8), weapon=72, offhand_angle=44, htilt=-6, face="hurt", wind=-4,
              fx=[dict(kind="ice", items=[(-30, -48, "#bfe8ff", 3, 40), (26, -50, "#e6f8ff", 3, 100)], alpha=210)]),
    ], fps=9, loop=False)

    # death 6: sinks down, fans slip away, shards shatter (she bows and fades rather than sprawling)
    off = dict(offhand=True, hide_weapon=False)
    A["death"] = dict(frames=[
        spose(dx=-3, py=-18, lean=-16, arm_n=(46, 92), arm_f=(-54, -20), weapon=100, offhand_angle=74, htilt=-12, face="hurt", wind=-8,
              fx=[dict(kind="spark", cx=8, cy=-46, s=5, c="#ffffff", c2="#ff8ab8"), dict(kind="ice", items=[(20, -56, "#e6f8ff", 4, 60)], alpha=240)]),
        spose(dx=-3, py=-16, lean=-4, arm_n=(30, 66), arm_f=(-38, -8), weapon=78, offhand_angle=44, htilt=-4, face="hurt", wind=-6,
              fx=[dict(kind="ice", items=[(-24, -50, "#bfe8ff", 4, 40), (24, -62, "#e6f8ff", 3, 100)], alpha=230)]),
        spose(dx=-1, py=-13, lean=22, arm_n=(20, 46), arm_f=(-10, 28), weapon=50, htilt=10, face="hurt", wind=2, sword_glow=0, offhand=False, hide_weapon=False,
              fx=[dict(kind="ice", items=[(-26, -44, "#bfe8ff", 4, 60), (28, -56, "#e6f8ff", 3, 120), (14, -66, "#ffffff", 3, 90)], alpha=230)]),
        spose(dx=0, py=-11, lean=38, arm_n=(42, 66), arm_f=(8, 42), weapon=58, htilt=14, face="dead", wind=6, offhand=False, hide_weapon=True,
              fx=[dict(kind="dust", cx=14, cy=-12, puffs=[(0, 0, 5, "#c8dcf4"), (10, -3, 4, "#8aacd4"), (-10, -1, 4, "#e0eefc")]),
                  dict(kind="ice", items=[(-30, -32, "#bfe8ff", 4, 30), (28, -44, "#e6f8ff", 3, 110), (-8, -58, "#ffffff", 3, 70)], alpha=220)]),
        spose(dx=0, py=-10, lean=50, arm_n=(66, 78), arm_f=(36, 66), weapon=66, htilt=14, face="dead", wind=4, offhand=False, hide_weapon=True,
              fx=[dict(kind="dust", cx=12, cy=-13, puffs=[(0, 0, 6, "#d8e8f8"), (13, -3, 4, "#9cbce0"), (-11, -2, 4, "#e8f4ff")]),
                  dict(kind="ice", items=[(-26, -18, "#bfe8ff", 4, 20), (22, -16, "#e6f8ff", 3, 150), (2, -30, "#ffffff", 3, 80)], alpha=235),
                  dict(kind="glint", cx=26, cy=-16, s=4, c="#ffffff", c2="#8fdcff")]),
        spose(dx=0, py=-10, lean=52, arm_n=(64, 76), arm_f=(34, 64), weapon=66, htilt=12, face="dead", wind=2, offhand=False, hide_weapon=True,
              fx=[dict(kind="ice", items=[(-24, -16, "#bfe8ff", 3, 30), (20, -14, "#e6f8ff", 2, 140)], alpha=180)]),
    ], fps=8, loop=False)

    # phase 4: 氷華絢爛 — fully raised fans, halo of ice crystals
    A["phase"] = dict(frames=[
        spose(dx=-1, py=-17, lean=2, arm_n=(58, 92), arm_f=(46, 86), weapon=96, offhand_angle=84, htilt=-2, face="angry", wind=8, cloth_amp=1.4, sword_glow=1,
              fx=[dict(kind="ring", z="back", cx=0, cy=-54, r0=32, r1=40, n=16, c=["#8fdcff", "#e6f8ff"], alpha=150),
                  dict(kind="ice", items=[(-34, -44, "#bfe8ff", 4, 50), (34, -50, "#e6f8ff", 4, 120), (-16, -74, "#ffffff", 3, 15), (22, -76, "#bfe8ff", 3, 95)], alpha=230)]),
        spose(dx=0, py=-20, lean=-3, arm_n=(82, 112), arm_f=(80, 116), weapon=118, offhand_angle=108, htilt=-5, face="angry", wind=14, cloth_amp=1.8, sword_glow=2,
              fx=[dict(kind="ring", z="back", cx=0, cy=-56, r0=42, r1=54, n=22, c=["#8fdcff", "#e6f8ff", "#ffffff"], alpha=225),
                  dict(kind="ring", z="back", cx=0, cy=-56, r0=24, r1=34, n=16, c=["#ffffff", "#bfe8ff"], alpha=190),
                  dict(kind="burst", z="back", cx=0, cy=-58, r=30, n=12, c=["#ffffff", "#8fdcff"], alpha=210),
                  dict(kind="glint", z="back", cx=0, cy=-78, s=8, c="#ffffff", c2="#8fdcff"),
                  dict(kind="ice", items=[(-44, -28, "#bfe8ff", 6, 80), (-46, -58, "#ffffff", 5, 40), (-26, -84, "#e6f8ff", 5, 15),
                                          (42, -64, "#ffffff", 6, 120), (48, -34, "#8fdcff", 5, 160), (24, -84, "#e6f8ff", 5, 100),
                                          (-8, -90, "#ffffff", 4, 90), (14, -14, "#bfe8ff", 4, 30), (-24, -12, "#e6f8ff", 4, 150)], alpha=255)]),
        spose(dx=0, py=-21, bob=-1, lean=-5, arm_n=(88, 118), arm_f=(88, 122), weapon=126, offhand_angle=114, htilt=-7, face="angry", wind=18, cloth_amp=1.9, sword_glow=2,
              fx=[dict(kind="ring", z="back", cx=0, cy=-56, r0=48, r1=56, n=26, c=["#8fdcff", "#e6f8ff", "#ffffff"], alpha=240),
                  dict(kind="ring", z="back", cx=0, cy=-56, r0=30, r1=40, n=18, c=["#ffffff", "#bfe8ff"], alpha=205),
                  dict(kind="burst", z="back", cx=0, cy=-58, r=38, n=14, c=["#ffffff", "#bfe8ff"], alpha=225),
                  dict(kind="glint", z="back", cx=0, cy=-80, s=10, c="#ffffff", c2="#8fdcff"),
                  dict(kind="spark", z="back", cx=-34, cy=-70, s=6, c="#ffffff", c2="#bfe8ff"),
                  dict(kind="spark", z="back", cx=34, cy=-68, s=6, c="#ffffff", c2="#bfe8ff"),
                  dict(kind="ice", items=[(-46, -26, "#bfe8ff", 6, 85), (-48, -58, "#ffffff", 5, 45), (-28, -86, "#e6f8ff", 5, 15),
                                          (44, -64, "#ffffff", 6, 120), (50, -32, "#8fdcff", 5, 165), (26, -86, "#e6f8ff", 5, 100),
                                          (-6, -92, "#ffffff", 5, 90), (16, -14, "#bfe8ff", 5, 30), (-24, -12, "#e6f8ff", 4, 150)], alpha=255)]),
        spose(dx=0, py=-18, lean=0, arm_n=(64, 96), arm_f=(54, 92), weapon=102, offhand_angle=90, htilt=-3, face="angry", wind=10, cloth_amp=1.5, sword_glow=2,
              fx=[dict(kind="ice", items=[(-34, -42, "#bfe8ff", 4, 40), (32, -48, "#e6f8ff", 4, 110), (-14, -70, "#ffffff", 3, 20), (22, -72, "#bfe8ff", 3, 100)], alpha=230)]),
    ], fps=8, loop=False)
    # lift the whole dance 3 px so she reaches the full boss height and the robe reads longer
    for a in A.values():
        for f in a["frames"]:
            f["py"] = f.get("py", -19) - 3.0
    return A


def make_sekka():
    return register(dict(
        key="boss_sekka", frame=128, origin=(0.5, 0.9375), anchor=(64, 120), pal=SEKKA_PAL,
        geom=boss_geom(thigh=15.0, shin=15.0, sole=0.0, torso=31.0, neck=3.0, arm_l1=14.0, arm_l2=14.0,
                       arm_w=(7.4, 8.4, 10.4, 12.0), hand_r=2.8, hip_split=2.2, sh_w=20.0, sh_near=0.14, sh_far=0.30,
                       sh_y=2.5, torso_w_bot=16.0, torso_w_top=21.0, thigh_w=8.0, shin_w=7.0, head_rx=8.8, head_ry=9.0,
                       head_off=1.8, foot_len=6.0, foot_h=3.0, neck_w=5.2, leg_hi=False, arm_hi=False),
        back=sekka_back, outfit=sekka_outfit, head=sekka_head, front=sekka_front, weapon=sekka_weapon,
        anims=sekka_anims(), label="Sekka", outline=(10, 18, 38), legs=False,
    ))


make_sekka()


# ==================== BOSS 4: JINRAI (雷鳴の剣聖・迅雷) ====================

JIN_PAL = dict(
    skin="#e8c4a0", skin_hi="#f8ddb8", hair="#18203a", hair_hi="#3f5a8c", eye="#ffe95c", mouth="#6e4a44",
    torso="#1d2a52", torso_hi="#2f4580", armor="#1d2a52", armor_hi="#3d569a", armor_lo="#111a34",
    pants="#131b36", arm="#1d2a52", hand="#e8c4a0", bracer="#2a3c70", boot="#101830", knee="#f2c85c",
    cape="#1a2850", cape_inner="#2c4480", gold="#f2c85c", gold_hi="#fff0b0", lightning="#ffe95c",
    bolt_core="#fffbe0", bolt_blue="#bfe8ff", headband="#d8ecff", headband_lo="#8fb8e8",
    scabbard="#141c38", blade="#f2f9ff", edge="#ffffff", blade_sh="#a8c4dc", handle="#22305a", spirit="#ffe95c",
    eye_glow="#ffe95c", sash="#f2c85c", scarf_handle="#1b2a54", wrap="#f2c85c",
)


def jin_back(d, ctx):
    pal = JIN_PAL
    pose = ctx["pose"]
    ph = ctx["phase"]
    wind = pose.get("wind", 0.0)
    amp = pose.get("cloth_amp", 1.0)
    # flowing half-haori tail
    start = add(add(ctx["S"], ctx["perp"], -6.0), ctx["up"], 4.0)
    pts = ribbon_pts(start, -126.0 + wind * 0.5, 7.0, 4, ph * 0.8, 3.8 * amp, 0.85, curve=-0.025)
    draw_ribbon(d, pts, [11, 12, 10, 7, 3.5], [pal["armor_lo"], pal["torso"], pal["torso_hi"], pal["torso"], pal["gold"]])
    for i in range(1, 4):
        line(d, add(pts[i], (0.4, 2.8)), add(pts[i + 1], (0.0, 2.4)), col(pal["armor_hi"]), 1)
    # scabbard slung behind the hip with gold fittings
    P0, up, perp = ctx["P"], ctx["up"], ctx["perp"]
    s0 = add(add(P0, perp, -5.0), up, 3.0)
    s1 = add(s0, (-22.0, -15.0))
    capsule(d, s0, s1, 4.6, 3.6, pal["scabbard"])
    line(d, add(s0, up, 1.0), add(s1, up, 1.0), col(pal["armor_hi"]), 1)
    capsule(d, add(s0, (1.5, 0.8)), add(s0, (-1.5, -0.8)), 4.8, 4.8, pal["gold"])
    capsule(d, add(s1, (-1.0, 1.0)), add(s1, (-3.2, -0.4)), 4.0, 3.2, pal["gold"])
    ell(d, (s0[0] + s1[0]) / 2 + 1, (s0[1] + s1[1]) / 2, 2.0, 2.0, pal["lightning"])
    # crackling arcs along the scabbard (always-on faint aura)
    for k in range(2):
        base = add(s0, (0, 0))
        bol = []
        for j in range(5):
            t = j / 4
            q = add(lerp_pt(s0, s1, t), perp, (-5.0 if k == 0 else 5.0) * (1 if j % 2 else -1) * 0.8)
            bol.append(q)
        if k == 0 or pose.get("sword_glow", 0) >= 1:
            for j in range(4):
                line(d, bol[j], bol[j + 1], col(pal["lightning"] if j % 2 == 0 else pal["bolt_blue"]), 1)
    # flowing headband tails
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    hb = add(add(H, hperp, -6.0), hup, 2.4)
    for k, (off, ln, a0) in enumerate(((0.0, 6.2, -108.0), (1.8, 5.4, -97.0))):
        pts = ribbon_pts(add(hb, (0, off)), a0 + wind * 0.7, ln, 5, ph * 1.05 + k * 1.4, 4.0 * amp, 1.0, curve=0.06)
        draw_ribbon(d, pts, [4.2, 4.0, 3.6, 3.0, 2.2, 1.2], [pal["headband"], pal["headband_lo"], pal["headband"], pal["headband_lo"], pal["bolt_blue"]])
        for i in (0, 2):
            line(d, add(pts[i], (0.0, -1.0)), add(pts[i + 1], (0.0, -0.8)), col("#ffffff"), 1)


def lerp_pt(a, b, t):
    return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)


def jin_outfit(d, ctx):
    pal = JIN_PAL
    tp = ctx["torso_pt"]
    perp = ctx["perp"]
    # dark under-suit at the waist / sides
    poly(d, [tp(0.45, -11.0), tp(0.45, 11.0), tp(0.02, 12.0), tp(0.02, -12.0)], pal["armor_lo"])
    # navy lamellar cuirass
    rows = ((0.94, 10.6, pal["armor_lo"]), (0.88, 11.2, pal["gold"]), (0.80, 11.0, pal["armor"]),
            (0.70, 10.6, pal["armor_hi"]), (0.60, 10.0, pal["armor"]), (0.50, 9.2, pal["armor_lo"]))
    for k, (u, w, c) in enumerate(rows):
        capsule(d, tp(u, -w), tp(u, w), 4.2 if k != 1 else 2.4, 4.2 if k != 1 else 2.4, c)
        if k not in (0, 1):
            line(d, tp(u - 0.028, -w + 1.0), tp(u - 0.028, w - 1.0), col(shade(c, -0.35)), 1)
    # centre black lacquer plate with gold piping
    capsule(d, tp(0.86, -3.6), tp(0.50, -3.0), 7.0, 6.2, pal["armor_lo"])
    line(d, tp(0.88, -3.6), tp(0.51, -3.0), col(pal["gold"]), 1)
    line(d, tp(0.88, -0.4), tp(0.51, -0.2), col(pal["gold"]), 1)
    # gold lightning crest (zigzag) across the chest
    zpts = [tp(0.692, 1.2), tp(0.668, 4.2), tp(0.704, 3.8), tp(0.660, 7.2)]
    for i in range(3):
        line(d, zpts[i], zpts[i + 1], col(pal["lightning"]), 2)
    line(d, tp(0.69, 1.3), tp(0.67, 4.0), col(pal["bolt_core"]), 1)
    # riviere / studs
    for u, w in ((0.80, 7.8), (0.70, 8.6), (0.60, 8.0), (0.80, -7.4), (0.70, -8.0)):
        q = tp(u, w)
        dot(d, q[0] - 0.5, q[1] - 0.5, pal["gold"], 2)
    # gold-trimmed obi with dark cord
    capsule(d, tp(0.36, -10.0), tp(0.36, 10.0), 4.6, 4.6, pal["gold"])
    capsule(d, tp(0.41, -9.4), tp(0.41, 9.4), 1.4, 1.4, pal["gold_hi"])
    capsule(d, tp(0.32, -9.2), tp(0.32, 9.2), 2.2, 2.2, pal["torso"])
    ell(d, *tp(0.36, 2.6), 3.8, 3.6, pal["gold"])
    dot(d, *tp(0.36, 2.6), pal["lightning"], 2)
    dot(d, *tp(0.36, 2.6), "#ffffff", 1)
    # tassets
    for sgn, c in ((-1, pal["armor"]), (1, pal["armor_hi"])):
        a = tp(0.32, 7.8 * sgn)
        b = (a[0] + 1.5, a[1] + 12.0)
        capsule(d, a, b, 8.4, 7.0, pal["armor_lo"])
        capsule(d, add(a, (0, 1.0)), add(b, (-0.5, -1.6)), 7.4, 6.0, c)
        line(d, add(a, (-2.2, 4.2)), add(b, (-2.4, -2.4)), col(pal["gold"]), 1)
        line(d, add(a, (-2.0, 7.4)), add(b, (-2.2, 0.8)), col(pal["armor_lo"]), 1)
        dot(d, a[0] + 1.0, a[1] + 2.4, pal["gold"], 2)
    # near-side sode (shoulder guard) with gold trim and lightning mark
    q = ctx["shN"]
    ell(d, q[0] - 1.8, q[1] + 2.4, 9.2, 6.8, pal["armor_lo"])
    ell(d, q[0] - 2.2, q[1] + 0.6, 8.4, 5.2, pal["armor"])
    ell(d, q[0] - 2.8, q[1] - 0.6, 5.6, 2.8, pal["armor_hi"])
    line(d, (q[0] - 9.4, q[1] + 6.0), (q[0] + 5.8, q[1] + 5.6), col(pal["gold"]), 2)
    line(d, (q[0] - 7.0, q[1] + 3.4), (q[0] + 4.4, q[1] + 3.0), col(pal["armor_lo"]), 1)
    # lightning mark on the pauldron
    lp = [(q[0] - 5.6, q[1] - 1.4), (q[0] - 1.4, q[1] - 2.6), (q[0] - 3.2, q[1] + 0.2), (q[0] + 0.6, q[1] - 0.8), (q[0] - 2.6, q[1] + 3.0)]
    for i in range(4):
        line(d, lp[i], lp[i + 1], col(pal["gold"]), 2)
    line(d, lp[0], lp[1], col(pal["gold_hi"]), 1)
    dot(d, q[0] + 3.0, q[1] + 1.8, pal["gold"], 2)
    # spiked finial on the pauldron
    b = add(q, (-6.8, -1.4))
    tip = add(b, vec(225, 6.5))
    nx, ny = vec(225 - 90, 2.0)
    poly(d, [(b[0] + nx, b[1] + ny + 1.6), tip, (b[0] - nx, b[1] - ny + 1.6)], pal["gold"])


def jin_head(d, ctx):
    pal = JIN_PAL
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    rx, ry = ctx["g"]["head_rx"], ctx["g"]["head_ry"]

    def hp(u, v):
        return (H[0] + hperp[0] * u + hup[0] * v, H[1] + hperp[1] * u + hup[1] * v)

    # topknot bun and spiky tail
    b0 = hp(-3.6, 9.6)
    ell(d, b0[0], b0[1], 4.2, 4.0, pal["hair"])
    ell(d, b0[0] - 0.8, b0[1] - 0.8, 2.4, 2.0, pal["hair_hi"])
    capsule(d, add(b0, (0, 2.6)), add(b0, (0, -2.6)), 3.0, 3.0, pal["gold"])
    for ang, ln in ((155, 6.5), (178, 7.5), (202, 6.0)):
        b = hp(-4.2, 9.0)
        tip = add(b, vec(ang + ctx["pose"].get("wind", 0.0) * 0.2, ln))
        nx, ny = vec(ang - 90, 2.0)
        poly(d, [(b[0] + nx, b[1] + ny), tip, (b[0] - nx, b[1] - ny)], pal["hair"])
    # hair crown
    ell(d, *hp(-1.2, 1.8), rx * 1.02, ry * 0.94, pal["hair"])
    ell(d, *hp(-3.0, 3.2), rx * 0.64, ry * 0.52, pal["hair_hi"])
    # face
    ell(d, *hp(1.4, -0.8), rx * 0.80, ry * 0.78, pal["skin"])
    ell(d, *hp(3.0, -1.2), rx * 0.46, ry * 0.40, pal["skin_hi"])
    # sharp bangs and sideburn
    poly(d, [hp(-4.6, 3.8), hp(4.2, 4.8), hp(4.8, 2.6), hp(2.8, 2.2), hp(2.2, 0.4), hp(0.8, 2.4), hp(-0.8, 0.6), hp(-1.8, 2.6), hp(-4.6, 0.6)], pal["hair"])
    poly(d, [hp(-1.4, 1.2), hp(0.6, 1.6), hp(0.0, -3.6), hp(-1.8, -1.0)], pal["hair"])
    # headband across the forehead with a gold plate + lightning glyph
    capsule(d, hp(-5.2, 3.2), hp(4.8, 3.4), 2.8, 2.6, pal["headband"])
    line(d, hp(-4.8, 3.6), hp(4.2, 3.8), col(pal["headband_lo"]), 1) if False else None
    rect(d, *[hp(2.2, 2.4)[0] - 2, hp(2.2, 2.4)[1] - 2], hp(2.2, 2.4)[0] + 2, hp(2.2, 2.4)[1] + 1, pal["gold"])
    dot(d, *hp(2.2, 2.2), pal["armor_lo"], 2)
    dot(d, *hp(2.2, 2.6), pal["gold_hi"], 1)
    line(d, hp(-4.8, 5.0), hp(0.6, 5.5), col(pal["hair_hi"]), 1)
    # eye: fierce yellow iris
    face = ctx["pose"].get("face", "normal")
    ex, ey = hp(3.4, -0.2)
    if face in ("hurt", "dead"):
        line(d, (ex - 1, ey - 1), (ex + 1, ey + 1), col(pal["armor_lo"]), 1)
        line(d, (ex - 1, ey + 1), (ex + 1, ey - 1), col(pal["armor_lo"]), 1)
    elif face == "closed":
        line(d, (ex - 1, ey + 1), (ex + 2, ey + 1), col(pal["armor_lo"]), 1)
    else:
        rect(d, ex - 1, ey, ex + 1, ey + 1, pal["armor_lo"])
        dot(d, ex, ey, pal["eye"], 2)
        dot(d, ex + 1, ey, "#fffbe0", 1)
        # slanted brow
        line(d, (ex - 2, ey - 2), (ex + 2, ey - 1), col(pal["hair"]), 1)
        line(d, (ex + 2, ey - 1), (ex + 3, ey - 2), col(pal["hair"]), 1)
        # mouth
        mx, my = hp(4.2, -3.4)
        line(d, (mx - 1, my + (1 if face == "angry" else 0)), (mx + 1, my), col(pal["mouth"]), 1)


def jin_weapon(d, ctx):
    pose = ctx["pose"]
    draw_katana(d, ctx["grip"], ctx["wdir"], 38.0, JIN_PAL, curve=1.0, wide=3.8, handle_len=10.0,
                glow=pose.get("sword_glow", 0) >= 1, glint=pose.get("sword_glow", 0) >= 2, glow_key="lightning")


def jin_anims():
    A = {}
    ARC = ["#ffffff", "#fff3a0", "#ffe066"]
    ARC2 = ["#fffbe0", "#ffd84a", "#c98a1e"]
    BOLT = "#fff3a0"
    # idle 4: iai stance, lightning crawling around the scabbard
    base = P(dx=-3, lean=6, leg_n=knee(22, 12), leg_f=knee(-20, 12), arm_n=(18, 52), arm_f=(-6, 36), weapon=50, htilt=-1, face="normal")
    fr = []
    for i in range(4):
        s = math.sin(2 * math.pi * i / 4)
        fx = []
        if i in (0, 1, 3):
            fx = [dict(kind="bolt", z="back", pts=[(-8, -52), (-15, -62), (-8, -70), (-17, -80), (-11, -90 + 2 * i)], c=BOLT, w=2, alpha=200 - 60 * i),
                  dict(kind="spark", z="back", cx=-22, cy=-68, s=2, c="#ffffff", c2=BOLT, alpha=200)]
        else:
            fx = [dict(kind="spark", z="back", cx=-14, cy=-62, s=3, c="#fffbe0", c2=BOLT, alpha=180)]
        fr.append(dp(base, bob=round(s * 1.0), lean=6 + 1.0 * s, arm_n=(18 + 1.5 * s, 52 + 2.5 * s), weapon=50 + 2.5 * s,
                     arm_f=(-6 - 1.5 * s, 36 + 2 * s), wind=3 * s, htilt=-1 + 1.0 * s, fx=fx))
    A["idle"] = dict(frames=fr, fps=6, loop=True)

    # walk 6: measured stride, hand resting near the hilt
    n_th = [24, 12, -6, -20, -6, 12]
    n_bd = [20, 14, 16, 28, 44, 38]
    legs = arm_cycle_legs(n_th, n_bd, 6)
    fr = []
    for i in range(6):
        s = math.sin(2 * math.pi * i / 6)
        fx = [dict(kind="bolt", z="back", pts=[(-8, -50), (-14, -58), (-8, -66), (-15, -74)], c=BOLT, w=2, alpha=170)] if i in (1, 4) else []
        fr.append(P(dx=-3 + round(0.8 * s), lean=7 + 1.2 * s, leg_n=legs[i][0], leg_f=legs[i][1], arm_n=(18 + 2 * s, 52 + 3 * s),
                    arm_f=(-8 - 6 * s, 32 - 5 * s), weapon=48 + 3 * s, htilt=-2, wind=8 + 4 * s, face="normal", fx=fx))
    A["walk"] = dict(frames=fr, fps=7, loop=True)

    # windup 4: iai coil — sword drawn back low
    A["windup"] = dict(frames=[
        P(dx=-3, lean=9, leg_n=knee(24, 26), leg_f=knee(-24, 16), arm_n=(-6, -28), arm_f=(42, 70), weapon=-146, htilt=-1, face="angry", wind=2,
          fx=[dict(kind="glint", cx=-16, cy=-44, s=3, c="#fffbe0", c2="#ffe066")]),
        P(dx=-5, lean=15, leg_n=knee(30, 38), leg_f=knee(-30, 22), arm_n=(-16, -42), arm_f=(38, 66), weapon=-156, htilt=1, face="angry", wind=-2,
          fx=[dict(kind="glint", cx=-18, cy=-46, s=4, c="#ffffff", c2="#ffe066"),
              dict(kind="spark", z="back", cx=-20, cy=-52, s=3, c="#fff3a0", c2="#ffe066")]),
        P(dx=-6, lean=18, leg_n=knee(32, 44), leg_f=knee(-32, 26), arm_n=(-22, -52), arm_f=(36, 64), weapon=-162, htilt=2, face="angry", wind=-4,
          fx=[dict(kind="glint", cx=-18, cy=-50, s=5, c="#ffffff", c2="#ffe066"),
              dict(kind="bolt", z="back", pts=[(-18, -84), (-26, -70), (-18, -60), (-28, -46), (-20, -34)], c=BOLT, w=2, alpha=220),
              dict(kind="ring", z="back", cx=0, cy=-54, r0=26, r1=34, n=14, c=["#ffe066", "#fffbe0"], alpha=150)]),
        P(dx=-6, lean=19, leg_n=knee(32, 46), leg_f=knee(-32, 26), arm_n=(-22, -54), arm_f=(36, 62), weapon=-164, htilt=2, face="angry", wind=-3, sword_glow=2,
          fx=[dict(kind="glint", cx=-18, cy=-52, s=6, c="#ffffff", c2="#ffe066"),
              dict(kind="ring", z="back", cx=0, cy=-54, r0=28, r1=38, n=16, c=["#ffe066", "#fffbe0"], alpha=190)]),
    ], fps=9, loop=False)

    # attack 4: 神速の居合 — explosive lightning draw slash
    A["attack"] = dict(frames=[
        P(dx=-6, lean=18, leg_n=knee(32, 44), leg_f=knee(-32, 24), arm_n=(4, -14), arm_f=(40, 62), weapon=-96, htilt=1, face="angry", wind=6, sword_glow=1,
          fx=[dict(kind="arc", z="back", cx=0, cy=-48, r=42, a0=-108, a1=-170, w=10, c=ARC2, alpha=160)]),
        P(dx=-5, lean=18, leg_n=knee(38, 34), leg_f=knee(-34, 12), arm_n=(38, 28), two_hand=True, grip_back=8, weapon=42, ik_bend=-1, htilt=3, face="angry", wind=18, cloth_amp=1.5, sword_glow=1,
          fx=[dict(kind="arc", cx=3, cy=-52, r=46, a0=-160, a1=52, w=15, c=ARC, alpha=250),
              dict(kind="arc", cx=3, cy=-52, r=38, a0=-134, a1=26, w=9, c=ARC2, alpha=185),
              dict(kind="bolt", z="back", pts=[(-24, -86), (-12, -72), (-26, -60), (-10, -46), (-18, -32)], c=BOLT, w=2, alpha=240),
              dict(kind="bolt", z="back", pts=[(34, -78), (22, -64), (36, -52), (24, -38), (34, -26)], c="#fffbe0", w=2, alpha=240),
              dict(kind="streak", z="back", x=-8, y=34, len=28, c="#ffe066", alpha=200, w=2),
              dict(kind="spark", cx=40, cy=-22, s=7, c="#ffffff", c2="#ffe066")]),
        P(dx=-6, lean=24, leg_n=knee(42, 46), leg_f=knee(-36, 14), arm_n=(30, 16), two_hand=True, grip_back=8, weapon=40, ik_bend=-1, htilt=6, face="angry", wind=12, cloth_amp=1.4, sword_glow=1,
          fx=[dict(kind="arc", cx=2, cy=-46, r=45, a0=-36, a1=88, w=11, c=ARC, alpha=180),
              dict(kind="bolt", z="back", pts=[(28, -60), (38, -50), (28, -40), (38, -28), (30, -18)], c="#fff3a0", w=2, alpha=200),
              dict(kind="spark", cx=36, cy=-12, s=5, c="#ffffff", c2="#ffe066"),
              dict(kind="dust", cx=12, cy=-8, puffs=[(0, 0, 6, "#c8d0e4"), (10, -3, 4, "#8a94b4"), (-8, -2, 4, "#a8b4d0")])]),
        P(dx=-3, lean=9, leg_n=knee(28, 24), leg_f=knee(-26, 14), arm_n=(24, 50), arm_f=(-8, 22), weapon=52, htilt=1, face="normal", wind=6, cloth_amp=1.2,
          fx=[dict(kind="spark", z="back", cx=-18, cy=-56, s=3, c="#fff3a0", c2="#ffe066", alpha=200)]),
    ], fps=11, loop=False)

    A["recover"] = dict(frames=[
        P(dx=-3, lean=8, leg_n=knee(26, 20), leg_f=knee(-24, 14), arm_n=(22, 52), arm_f=(-8, 30), weapon=52, htilt=0, wind=4, cloth_amp=1.1),
        dp(base),
        dp(base, bob=1),
    ], fps=9, loop=False)

    # cast 4: 天雷招来 — sword raised, columns of lightning
    A["cast"] = dict(frames=[
        P(dx=-6, lean=2, leg_n=knee(24, 28), leg_f=knee(-26, 18), arm_n=(34, 64), two_hand=True, grip_back=8, weapon=92, ik_bend=-1, htilt=-1, face="angry", wind=4, cloth_amp=1.2, sword_glow=1,
          fx=[dict(kind="ring", z="back", cx=0, cy=-58, r0=26, r1=32, n=14, c=["#ffe066", "#fffbe0"], alpha=150),
              dict(kind="bolt", z="back", pts=[(-38, -114), (-26, -98), (-34, -82), (-20, -66), (-26, -48)], c=BOLT, w=2, alpha=200),
              dict(kind="glint", cx=16, cy=-58, s=4, c="#fffbe0", c2="#ffe066")]),
        P(dx=-4, lean=-2, leg_n=knee(24, 32), leg_f=knee(-26, 20), arm_n=(66, 96), two_hand=True, grip_back=8, weapon=140, ik_bend=-1, htilt=-3, face="angry", wind=8, cloth_amp=1.5, sword_glow=2,
          fx=[dict(kind="ring", z="back", cx=0, cy=-58, r0=36, r1=44, n=18, c=["#ffe066", "#fffbe0"], alpha=190),
              dict(kind="bolt", z="back", pts=[(-38, -114), (-24, -98), (-34, -82), (-18, -66), (-26, -46)], c=BOLT, w=2, alpha=235),
              dict(kind="bolt", z="back", pts=[(34, -114), (20, -96), (30, -80), (16, -64), (22, -46)], c="#fffbe0", w=2, alpha=235),
              dict(kind="glint", z="back", cx=6, cy=-72, s=6, c="#ffffff", c2="#ffe066")]),
        P(dx=-4, lean=-3, bob=-2, leg_n=knee(24, 34), leg_f=knee(-26, 20), arm_n=(70, 100), two_hand=True, grip_back=8, weapon=146, ik_bend=-1, htilt=-5, face="angry", wind=12, cloth_amp=1.8, sword_glow=2,
          fx=[dict(kind="ring", z="back", cx=0, cy=-58, r0=46, r1=56, n=24, c=["#ffe066", "#fffbe0", "#ffffff"], alpha=235),
              dict(kind="ring", z="back", cx=0, cy=-58, r0=28, r1=38, n=18, c=["#ffffff", "#fff3a0"], alpha=200),
              dict(kind="burst", z="back", cx=0, cy=-60, r=30, n=12, c=["#ffffff", "#ffe066"], alpha=220),
              dict(kind="bolt", z="back", pts=[(-40, -114), (-24, -98), (-36, -82), (-18, -64), (-26, -44)], c=BOLT, w=2, alpha=255),
              dict(kind="bolt", z="back", pts=[(38, -114), (22, -96), (34, -80), (16, -62), (24, -44)], c="#ffffff", w=2, alpha=255),
              dict(kind="bolt", z="back", pts=[(4, -116), (-10, -100), (6, -86), (-8, -72)], c=BOLT, w=2, alpha=240),
              dict(kind="spark", z="back", cx=-34, cy=-66, s=6, c="#ffffff", c2="#ffe066"),
              dict(kind="spark", z="back", cx=34, cy=-64, s=6, c="#ffffff", c2="#ffe066")]),
        P(dx=-6, lean=3, leg_n=knee(24, 24), leg_f=knee(-24, 16), arm_n=(32, 60), two_hand=True, grip_back=8, weapon=88, ik_bend=-1, htilt=-1, face="angry", wind=5, cloth_amp=1.3, sword_glow=1,
          fx=[dict(kind="bolt", z="back", pts=[(-34, -104), (-24, -90), (-32, -76), (-22, -62)], c=BOLT, w=2, alpha=140)]),
    ], fps=8, loop=False)

    # dash 3: 雷遁 — lightning step
    A["dash"] = dict(frames=[
        P(dx=-5, lean=28, leg_n=knee(44, 42), leg_f=knee(-38, 28), arm_n=(-24, -48), two_hand=True, grip_back=8, weapon=-34, ik_bend=1, htilt=-6, face="angry", wind=24, cloth_amp=1.6,
          fx=[dict(kind="streak", z="back", x=-8, y=24, len=24, c="#fff3a0", alpha=190, w=2),
              dict(kind="bolt", z="back", pts=[(-40, -52), (-30, -44), (-22, -52), (-10, -44), (0, -50)], c=BOLT, w=2, alpha=210),
              dict(kind="dust", z="back", cx=-12, cy=-8, puffs=[(-30, 0, 5, "#c8d0e4"), (-38, -5, 4, "#8a94b4")])]),
        P(dx=-1, lean=36, leg_n=knee(54, 38), leg_f=knee(-50, 26), arm_n=(-30, -54), two_hand=True, grip_back=8, weapon=-30, ik_bend=1, htilt=-9, face="angry", wind=34, cloth_amp=1.9,
          fx=[dict(kind="streak", z="back", x=-8, y=20, len=38, c="#ffffff", alpha=220, w=2),
              dict(kind="streak", z="back", x=-10, y=32, len=42, c="#ffe066", alpha=200, w=2),
              dict(kind="streak", z="back", x=-12, y=44, len=30, c="#bfe8ff", alpha=170),
              dict(kind="bolt", z="back", pts=[(-44, -56), (-32, -46), (-22, -56), (-10, -46), (4, -54)], c=BOLT, w=2, alpha=240),
              dict(kind="bolt", z="back", pts=[(-40, -24), (-28, -16), (-18, -24), (-6, -14)], c="#fffbe0", w=2, alpha=220),
              dict(kind="dust", z="back", cx=-14, cy=-8, puffs=[(-34, 0, 6, "#d4dcf0"), (-44, -5, 4, "#8a94b4"), (-28, -9, 3, "#b0bcd8")])]),
        P(dx=2, lean=22, leg_n=knee(42, 34), leg_f=knee(-34, 22), arm_n=(-18, -40), two_hand=True, grip_back=8, weapon=-22, ik_bend=1, htilt=-4, face="angry", wind=20, cloth_amp=1.4,
          fx=[dict(kind="streak", z="back", x=-8, y=28, len=24, c="#ffe066", alpha=160, w=2),
              dict(kind="spark", z="back", cx=-24, cy=-44, s=4, c="#ffffff", c2="#ffe066", alpha=200)]),
    ], fps=13, loop=False)

    A["hurt"] = dict(frames=human_hurt(150, arm_n=(30, 76), arm_f=(-50, -10), dx=-5, lean=-14, wind=-10, spark_c="#ffe95c", s=1.5), fps=10, loop=False)
    A["stagger"] = dict(frames=human_stagger(155, arm_n=(6, 78), arm_f=(-60, -28), dx=-6, lean=-18, wind=-12, spark_c="#fff3a0", s=1.5), fps=8, loop=False)
    dfr = human_death(150, scale=1.5, arm_hang=(30, 76), arm_f=(-50, -10), wind=-10, dust_c="#b8c0d8",
                      arm_lying=(165, 145), arm_f_lying=(150, 130), spark_c="#ffe95c",
                      final_fx=[dict(kind="spark", cx=-28, cy=-10, s=5, c="#fffbe0", c2="#ffe066"),
                                dict(kind="bolt", items=None, pts=[(-30, -14), (-22, -20), (-16, -12), (-8, -18)], c=BOLT, w=1, alpha=180)])
    tune_boss_death(dfr, 1.5, dx=-10.0, py=-16.0, leg_lying=(75, 115), leg_lying_f=(68, 110))
    A["death"] = dict(frames=dfr, fps=8, loop=False)

    # phase 4: 雷帝顕現 — the saint ascends with a pillar of lightning
    A["phase"] = dict(frames=[
        P(dx=-5, lean=12, leg_n=knee(26, 36), leg_f=knee(-28, 22), arm_n=(50, 84), two_hand=True, grip_back=8, weapon=-116, ik_bend=1, htilt=1, face="angry", wind=10, cloth_amp=1.4, sword_glow=1,
          fx=[dict(kind="ring", z="back", cx=0, cy=-58, r0=34, r1=42, n=16, c=["#ffe066", "#fffbe0"], alpha=160),
              dict(kind="bolt", z="back", pts=[(-36, -114), (-24, -98), (-34, -82), (-20, -66)], c=BOLT, w=2, alpha=210)]),
        P(dx=-4, lean=2, leg_n=knee(26, 38), leg_f=knee(-28, 24), arm_n=(62, 94), two_hand=True, grip_back=8, weapon=134, ik_bend=-1, htilt=-4, face="angry", wind=16, cloth_amp=1.8, sword_glow=2,
          fx=[dict(kind="ring", z="back", cx=0, cy=-58, r0=44, r1=54, n=22, c=["#ffe066", "#fffbe0", "#ffffff"], alpha=225),
              dict(kind="ring", z="back", cx=0, cy=-58, r0=26, r1=36, n=16, c=["#ffffff", "#fff3a0"], alpha=190),
              dict(kind="burst", z="back", cx=0, cy=-60, r=26, n=12, c=["#ffffff", "#ffe066"], alpha=210),
              dict(kind="bolt", z="back", pts=[(-40, -114), (-24, -98), (-36, -82), (-18, -64), (-26, -44)], c=BOLT, w=2, alpha=255),
              dict(kind="bolt", z="back", pts=[(38, -114), (22, -96), (34, -80), (16, -62), (24, -44)], c="#ffffff", w=2, alpha=255),
              dict(kind="glint", z="back", cx=4, cy=-72, s=7, c="#ffffff", c2="#ffe066")]),
        P(dx=-4, lean=-3, bob=-2, leg_n=knee(26, 40), leg_f=knee(-28, 26), arm_n=(72, 102), two_hand=True, grip_back=8, weapon=150, ik_bend=-1, htilt=-6, face="angry", wind=22, cloth_amp=1.95, sword_glow=2,
          fx=[dict(kind="ring", z="back", cx=0, cy=-58, r0=48, r1=56, n=26, c=["#ffe066", "#fffbe0", "#ffffff"], alpha=240),
              dict(kind="ring", z="back", cx=0, cy=-58, r0=30, r1=40, n=18, c=["#ffffff", "#fff3a0"], alpha=205),
              dict(kind="burst", z="back", cx=0, cy=-60, r=36, n=14, c=["#ffffff", "#ffe066"], alpha=225),
              dict(kind="bolt", z="back", pts=[(-40, -114), (-24, -98), (-36, -82), (-18, -64), (-26, -44)], c=BOLT, w=2, alpha=255),
              dict(kind="bolt", z="back", pts=[(38, -114), (22, -96), (34, -80), (16, -62), (24, -44)], c="#ffffff", w=2, alpha=255),
              dict(kind="bolt", z="back", pts=[(4, -116), (-10, -100), (6, -86), (-8, -72), (2, -60)], c=BOLT, w=2, alpha=245),
              dict(kind="spark", z="back", cx=-34, cy=-70, s=6, c="#ffffff", c2="#ffe066"),
              dict(kind="spark", z="back", cx=34, cy=-68, s=6, c="#ffffff", c2="#ffe066"),
              dict(kind="glint", z="back", cx=0, cy=-76, s=9, c="#ffffff", c2="#ffe066")]),
        P(dx=-4, lean=0, leg_n=knee(26, 34), leg_f=knee(-28, 22), arm_n=(60, 92), two_hand=True, grip_back=8, weapon=130, ik_bend=-1, htilt=-2, face="angry", wind=14, cloth_amp=1.5, sword_glow=2,
          fx=[dict(kind="ring", z="back", cx=0, cy=-58, r0=34, r1=44, n=16, c=["#ffe066", "#fffbe0"], alpha=150)]),
    ], fps=7, loop=False)
    return A


def make_jinrai():
    return register(dict(
        key="boss_jinrai", frame=128, origin=(0.5, 0.9375), anchor=(64, 120), pal=JIN_PAL,
        geom=boss_geom(thigh=19.0, shin=19.0, sole=3.0, torso=33.0, neck=3.0, arm_l1=14.0, arm_l2=14.0,
                       arm_w=(7.4, 6.6, 6.4, 5.2), hand_r=3.0, hip_split=2.2, sh_w=22.0, sh_near=0.14, sh_far=0.30,
                       sh_y=2.5, torso_w_bot=17.0, torso_w_top=24.0, thigh_w=8.4, shin_w=7.2, head_rx=8.4, head_ry=8.6,
                       head_off=1.8, foot_len=7.0, foot_h=4.0, neck_w=5.4, leg_hi=True, arm_hi=True, knee_guard=True),
        back=jin_back, outfit=jin_outfit, head=jin_head, front=lambda d, c: None, weapon=jin_weapon,
        anims=jin_anims(), label="Jinrai", outline=(8, 12, 28),
    ))


make_jinrai()


# ==================== BOSS 5: RASETSU (鬼哭の魔王・羅刹) ===================

RAS_PAL = dict(
    skin="#2c2238", skin_hi="#4a3a5c", eye="#ff4d8a", mouth="#100814", hair="#14101c", hair_hi="#3a2c4c",
    torso="#221a2e", torso_hi="#3a2e4c", armor="#1d1626", armor_hi="#382c4a", armor_lo="#0f0b16",
    pants="#1a1424", arm="#2a2038", hand="#b8a8a0", bracer="#3a2e4c", boot="#100c18", knee="#c9a45c",
    cape="#20121f", cape_inner="#6a1a32", cape_hi="#a82a44", gold="#c9a45c", crimson="#c42846",
    crimson_hi="#ff5c78", violet="#a04cff", violet_hi="#e0b0ff", energy="#ff4d6d",
    bone="#e6dcc8", bone_lo="#a89a90", skull="#efe6d2", skull_lo="#a89a90", horn="#d8ccc0",
    horn_lo="#7a6c78", horn_tip="#ff6a7e", blade="#3a3652", blade_hi="#6c6890", edge="#b8b2d8",
    guard="#4a3e5c", handle="#1a1424", crack="#c04cff", crack_hot="#ff4d6d", spirit="#c04cff",
    sash="#7a1e36", scarf_handle="#1a1424",
)


def draw_skull(d, cx, cy, s, pal, glow="#c04cff"):
    """Chunky pixel skull (s = half-width)."""
    ell(d, cx, cy - s * 0.1, s, s * 0.92, pal["skull"])
    rect(d, cx - s * 0.62, cy + s * 0.45, cx + s * 0.62, cy + s * 1.12, pal["skull"])
    ell(d, cx - s * 0.25, cy + s * 0.55, s * 0.3, s * 0.35, pal["skull_lo"])
    # eye sockets + glow
    ew = max(1.6, s * 0.36)
    ell(d, cx - s * 0.40, cy - s * 0.08, ew, ew * 0.9, "#140c1c")
    ell(d, cx + s * 0.42, cy - s * 0.08, ew, ew * 0.9, "#140c1c")
    dot(d, cx - s * 0.42, cy - s * 0.1, glow, 2 if s >= 4 else 1)
    dot(d, cx + s * 0.40, cy - s * 0.1, glow, 2 if s >= 4 else 1)
    # nose + teeth
    poly(d, [(cx, cy + s * 0.18), (cx - s * 0.18, cy + s * 0.48), (cx + s * 0.18, cy + s * 0.48)], "#140c1c")
    for off in (-0.3, 0.0, 0.3):
        line(d, (cx + s * off, cy + s * 0.62), (cx + s * off, cy + s * 1.1), col(pal["skull_lo"]), 1)
    line(d, (cx - s * 0.55, cy + s * 0.62), (cx + s * 0.55, cy + s * 0.62), col(pal["skull_lo"]), 1)


def draw_greatsword(d, grip, wdir, length, pal, width=11.0, handle=9.5, glow=None):
    """Massive jagged demon greatsword with energy cracks and a skull guard."""
    wperp = (wdir[1], -wdir[0])
    # handle
    p0 = add(grip, wdir, -handle)
    capsule(d, p0, grip, 4.8, 5.2, pal["handle"])
    for t in (-0.8, -0.4, 0.2):
        q = add(grip, wdir, handle * t)
        capsule(d, add(q, wperp, 2.6), add(q, wperp, -2.6), 1.8, 1.8, pal["gold"])
    ell(d, p0[0], p0[1], 3.0, 3.0, pal["gold"])
    dot(d, p0[0], p0[1], pal["crimson"], 2)
    # jagged cross guard
    g0 = add(add(grip, wdir, 1.6), wperp, width * 0.92)
    g1 = add(add(grip, wdir, 1.6), wperp, -width * 0.92)
    capsule(d, g0, g1, 4.4, 4.4, pal["armor"])
    capsule(d, add(grip, wdir, 1.6), add(g0, wdir, -1.0), 3.0, 1.6, pal["gold"])
    capsule(d, add(grip, wdir, 1.6), add(g1, wdir, -1.0), 3.0, 1.6, pal["gold"])
    for sgn in (1, -1):
        gb = add(add(grip, wdir, 1.6), wperp, width * 0.92 * sgn)
        gtip = add(add(gb, wperp, 3.6 * sgn), wdir, 0.8)
        poly(d, [add(gb, wdir, -2.6), gtip, add(gb, wdir, 3.2)], pal["edge"])
    # skull boss at the guard centre
    sg = add(grip, wdir, 2.4)
    ell(d, sg[0], sg[1], 4.0, 4.0, pal["armor_lo"])
    draw_skull(d, sg[0], sg[1] - 0.4, 3.0, pal, glow=pal["violet_hi"] if glow else pal["crimson"])
    # blade body: wide base tapering to a hooked tip, jagged on the wperp-negative edge
    base = add(grip, wdir, 4.0)
    stations = [(0.0, 1.0), (0.16, 1.04), (0.36, 0.98), (0.56, 0.88), (0.74, 0.74), (0.88, 0.52)]
    spine, edge_pts, mids = [], [], []
    for t, w in stations:
        c = add(base, wdir, length * t)
        spine.append(add(c, wperp, width * 0.50 * w))
        edge_pts.append(add(c, wperp, -width * 0.50 * w))
        mids.append(c)
    tip = add(base, wdir, length + 5.0)
    # full silhouette
    body = spine + [tip] + edge_pts[::-1]
    poly(d, body, pal["blade"])
    # lighter spine half
    poly(d, spine + [tip] + mids[::-1], pal["blade_hi"])
    # bright cutting edge
    for i in range(len(edge_pts) - 1):
        line(d, edge_pts[i], edge_pts[i + 1], col(pal["edge"]), 1)
    line(d, edge_pts[-1], tip, col(pal["edge"]), 2)
    # saw teeth along the cutting edge
    for t, ln in ((0.24, 4.4), (0.44, 4.0), (0.63, 3.4), (0.80, 2.8)):
        c = add(base, wdir, length * t)
        w = lerp(1.0, 0.6, t)
        e = add(c, wperp, -width * 0.50 * w)
        tooth_a = add(add(c, wdir, -3.2), wperp, -width * 0.50 * w)
        tooth_b = add(add(c, wdir, 3.0), wperp, -width * 0.50 * w)
        tooth_tip = add(e, wperp, -ln)
        poly(d, [tooth_a, tooth_tip, tooth_b], pal["blade"])
        line(d, tooth_tip, tooth_b, col(pal["edge"]), 1)
    # fuller groove and burning cracks
    line(d, add(mids[0], wperp, 1.0), add(mids[-1], wperp, 0.5), col(pal["armor_lo"]), 1)
    crack_c = pal["crack_hot"] if glow else pal["crack"]
    crack_c2 = pal["crack"] if glow else shade(pal["crack"], -0.2)
    zz = [(0.10, -2.2), (0.20, 1.8), (0.30, -2.6), (0.42, 1.4), (0.52, -1.8), (0.64, 1.0), (0.74, -1.2), (0.84, 0.4)]
    prev = None
    for t, off in zz:
        q = add(add(base, wdir, length * t), wperp, off)
        if prev is not None:
            line(d, prev, q, col(crack_c if (int(t * 100) // 10) % 2 == 0 else crack_c2), 2 if t > 0.2 else 1)
        prev = q
    # small branch cracks
    for t, off, d_off in ((0.30, -2.6, 2.2), (0.52, -1.8, -2.2), (0.74, -1.2, 1.4)):
        q = add(add(base, wdir, length * t), wperp, off)
        line(d, q, add(q, wperp, d_off), col(crack_c2), 1)
    if glow:
        # violet edge fire when awakened
        for i in range(0, len(edge_pts) - 1, 2):
            line(d, add(edge_pts[i], wperp, -1.0), add(edge_pts[i + 1], wperp, -1.0), col(pal["violet_hi"], 180), 1)
        ell(d, tip[0], tip[1], 1.6, 1.6, pal["crimson_hi"])


def ras_back(d, ctx):
    pal = RAS_PAL
    pose = ctx["pose"]
    ph = ctx["phase"]
    wind = pose.get("wind", 0.0)
    amp = pose.get("cloth_amp", 1.0)
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    # tattered cape: main dark layer + ragged crimson overlay
    cwidths = [20, 23, 21, 15, 5]
    start = add(add(ctx["S"], ctx["perp"], -6.5), ctx["up"], 5.0)
    pts = ribbon_pts(start, -102.0 + wind * 0.45, 7.4, 4, ph * 0.75, 3.8 * amp, 0.8, curve=-0.03)
    draw_ribbon(d, pts, cwidths, [pal["cape"], shade(pal["cape"], 0.10), pal["cape"], pal["cape_inner"]])
    for i in range(1, 4):
        w0, w1 = cwidths[i], cwidths[i + 1]
        p0 = add(pts[i], (0, w0 * 0.10))
        p1 = add(pts[i + 1], (0, w1 * 0.10))
        capsule(d, p0, p1, w0 * 0.26, w1 * 0.24, pal["cape_hi"] if i == 3 else shade(pal["cape_inner"], 0.1))
    # ragged crimson strip layer
    pts2 = ribbon_pts(add(start, (-1.5, 3.0)), -94.0 + wind * 0.5, 6.2, 3, ph * 0.75 + 1.7, 4.6 * amp, 1.05, curve=0.04)
    draw_ribbon(d, pts2, [12, 13, 9, 3.5], [pal["cape_inner"], shade(pal["cape_inner"], -0.2), pal["cape_hi"]])
    for i in (1, 2):
        line(d, add(pts2[i], (0, 2.6)), add(pts2[i + 1], (0, 1.6)), col(pal["cape_hi"]), 1)
    # far horn (behind the helm)
    h0 = add(add(H, hperp, -2.0), hup, 7.0)
    h1 = add(h0, vec(148, 5.5))
    h2 = add(h1, vec(174, 4.6))
    capsule(d, h0, h1, 5.0, 3.8, pal["horn_lo"])
    capsule(d, h1, h2, 3.8, 1.4, pal["horn_lo"])
    # orbiting skull wisps with violet fire
    for k, (ox, oy, s, phs) in enumerate(((-26, -62, 4.2, 0.0), (20, -76, 3.6, 2.4))):
        px = ctx["ax"] + ox + math.sin(ph * 0.8 + phs) * 4.0
        py = ctx["ay"] + oy + math.cos(ph * 0.7 + phs) * 3.0
        _flame(d, px, py + s * 1.4, s * 1.1, s * 2.2, [pal["violet"], pal["violet_hi"]])
        draw_skull(d, px, py, s, pal, glow=pal["violet_hi"] if k == 0 else pal["crimson_hi"])
    # aura wisps around the shoulders
    if pose.get("sword_glow", 0) >= 1:
        for k, (ox, oy, w, h) in enumerate(((-16, 18, 5.0, 12.0), (10, 14, 4.4, 10.0))):
            _flame(d, ctx["S"][0] + ox, ctx["S"][1] + oy, w, h + 2 * math.sin(ph + k), [pal["violet"], pal["violet_hi"]])


def ras_outfit(d, ctx):
    pal = RAS_PAL
    tp = ctx["torso_pt"]
    perp = ctx["perp"]
    # black under-cuirass
    poly(d, [tp(0.48, -14.0), tp(0.48, 14.0), tp(0.02, 15.5), tp(0.02, -15.5)], pal["armor_lo"])
    # layered black iron breastplate
    rows = ((0.95, 13.0, pal["armor_lo"]), (0.89, 13.8, pal["armor_hi"]), (0.79, 13.8, pal["armor"]),
            (0.68, 13.2, pal["armor_hi"]), (0.57, 12.2, pal["armor"]), (0.48, 11.0, pal["armor_lo"]))
    for k, (u, w, c) in enumerate(rows):
        capsule(d, tp(u, -w), tp(u, w), 5.6, 5.6, c)
        line(d, tp(u - 0.03, -w + 1.2), tp(u - 0.03, w - 1.2), col(shade(c, -0.36)), 1)
        if k in (1, 2, 3, 4):
            line(d, tp(u + 0.035, -w + 2.0), tp(u + 0.035, w - 2.0), col(pal["crimson"] if k % 2 else pal["crimson_hi"]), 1)
    # centre black plate with crimson piping
    capsule(d, tp(0.90, -4.8), tp(0.50, -4.2), 8.0, 7.0, pal["armor_lo"])
    line(d, tp(0.92, -4.8), tp(0.51, -4.2), col(pal["crimson"]), 1)
    line(d, tp(0.92, -1.6), tp(0.51, -1.4), col(pal["crimson"]), 1)
    # chest skull emblem
    sc = tp(0.72, 1.4)
    ell(d, sc[0], sc[1], 6.6, 6.2, pal["armor_lo"])
    draw_skull(d, sc[0], sc[1] - 0.6, 4.8, pal, glow=pal["violet_hi"] if ctx["pose"].get("sword_glow", 0) >= 1 else pal["crimson_hi"])
    # glowing cracks radiating across the cuirass
    cracks = [
        [tp(0.86, -7.0), tp(0.80, -5.2), tp(0.84, -3.4), tp(0.76, -2.2)],
        [tp(0.66, 8.8), tp(0.62, 6.8), tp(0.68, 5.2), tp(0.60, 3.6)],
        [tp(0.56, -9.6), tp(0.52, -8.0), tp(0.58, -6.6)],
    ]
    for ci, crack in enumerate(cracks):
        for i in range(len(crack) - 1):
            line(d, crack[i], crack[i + 1], col(pal["crack_hot"] if ci == 0 else pal["crack"]), 2 if i == 0 else 1)
            if i == 0:
                line(d, crack[i], crack[i + 1], col("#ffffff"), 1) if False else None
    # gold rivets
    for u, w in ((0.89, 10.0), (0.79, 10.4), (0.68, 9.8), (0.57, 9.0), (0.89, -9.6), (0.79, -10.0)):
        q = tp(u, w)
        dot(d, q[0] - 0.5, q[1] - 0.5, pal["gold"], 2)
    # war belt with crimson sash and skull buckle
    capsule(d, tp(0.38, -14.0), tp(0.38, 14.0), 6.6, 6.6, pal["armor_lo"])
    capsule(d, tp(0.44, -13.0), tp(0.44, 13.0), 2.0, 2.0, pal["crimson"])
    capsule(d, tp(0.33, -12.6), tp(0.33, 12.6), 2.2, 2.2, pal["sash"])
    sc2 = tp(0.38, 1.8)
    ell(d, sc2[0], sc2[1], 5.8, 5.4, pal["gold"])
    ell(d, sc2[0], sc2[1], 4.2, 4.0, pal["armor_lo"])
    draw_skull(d, sc2[0], sc2[1] - 0.4, 3.4, pal, glow=pal["crimson_hi"])
    # layered tassets with bone spikes
    for sgn, c in ((-1, pal["armor"]), (1, pal["armor_hi"])):
        a = tp(0.34, 10.8 * sgn)
        b = (a[0] + 2.0, a[1] + 16.0)
        capsule(d, a, b, 11.6, 10.0, pal["armor_lo"])
        capsule(d, add(a, (0.0, 1.2)), add(b, (-0.5, -2.0)), 10.4, 8.8, c)
        line(d, add(a, (0.0, 6.0)), add(b, (-0.5, 1.0)), col(pal["crimson"]), 2)
        line(d, add(a, (-2.6, 10.4)), add(b, (-3.0, 5.4)), col(pal["armor_lo"]), 1)
        line(d, add(a, (-2.6, 1.6)), add(a, (2.8, 1.6)), col(pal["gold"]), 1)
        # bone spike jutting from the tasset
        sp0 = add(b, (-2.0, -3.0))
        sp1 = add(sp0, (-5.5 if sgn < 0 else 4.0, 5.6))
        capsule(d, sp0, sp1, 3.2, 1.0, pal["bone"])
        # crack glow
        line(d, add(a, (1.0, 4.0)), add(b, (0.5, 0.0)), col(pal["crack"]), 1)
    # massive near-side pauldron with skull and three bone spikes
    q = ctx["shN"]
    ell(d, q[0] - 3.0, q[1] + 3.4, 15.2, 11.2, pal["armor_lo"])
    for ox, oy, rx_, ry_, c in ((-3.8, 2.8, 13.8, 9.6, pal["armor"]), (-4.4, 1.0, 12.4, 8.0, pal["armor_hi"]),
                                (-5.2, -0.6, 8.8, 5.0, pal["armor"])):
        ell(d, q[0] + ox, q[1] + oy, rx_, ry_, c)
    line(d, (q[0] - 15.6, q[1] + 10.4), (q[0] + 8.4, q[1] + 9.8), col(pal["gold"]), 2)
    line(d, (q[0] - 12.4, q[1] + 7.2), (q[0] + 6.0, q[1] + 6.8), col(pal["crimson"]), 1)
    # pauldron skull
    draw_skull(d, q[0] - 4.6, q[1] + 1.4, 4.4, pal, glow=pal["violet_hi"] if ctx["pose"].get("sword_glow", 0) >= 1 else pal["crimson_hi"])
    # three horns/spikes on the pauldron
    for off, ang, ln in ((-12.5, 228, 9.0), (-7.0, 208, 12.0), (-1.0, 192, 9.5)):
        b = add(q, (off, -0.5))
        tip = add(b, vec(ang, ln))
        nx, ny = vec(ang - 90, 3.2)
        poly(d, [(b[0] + nx, b[1] + ny + 2.4), tip, (b[0] - nx, b[1] - ny + 2.4)], pal["bone"])
        dot(d, tip[0] + 0.2, tip[1] + 2.0, pal["crimson"], 2)
        line(d, add(b, (0, 2.0)), add(tip, (0.8, 1.6)), col(pal["bone_lo"]), 1)
    # collar spikes behind the head
    for ox in (-10.0, 9.0):
        b = tp(0.95, ox)
        tip = (b[0] + (-2.0 if ox < 0 else 2.4), b[1] - 7.0)
        poly(d, [(b[0] - 3.0, b[1] + 1.0), tip, (b[0] + 3.0, b[1] + 1.0)], pal["bone"])


def ras_head(d, ctx):
    pal = RAS_PAL
    H, hup, hperp = ctx["H"], ctx["hup"], ctx["hperp"]
    rx, ry = ctx["g"]["head_rx"], ctx["g"]["head_ry"]

    def hp(u, v):
        return (H[0] + hperp[0] * u + hup[0] * v, H[1] + hperp[1] * u + hup[1] * v)

    # dark helm / hood shell
    ell(d, *hp(-1.0, 1.4), rx * 1.06, ry * 1.02, pal["armor"])
    ell(d, *hp(-3.0, 3.0), rx * 0.68, ry * 0.56, pal["armor_hi"])
    # crown / brow plate
    poly(d, [hp(-6.8, 5.6), hp(-3.4, 10.0), hp(1.2, 10.8), hp(5.8, 7.6), hp(6.4, 4.2), hp(0.6, 6.2), hp(-5.4, 3.6)], pal["armor_lo"])
    line(d, hp(-4.8, 6.4), hp(3.8, 7.6), col(pal["gold"]), 1)
    # skull mask face (ivory)
    ell(d, *hp(1.6, -0.6), rx * 0.74, ry * 0.82, pal["skull"])
    ell(d, *hp(0.0, -3.2), rx * 0.62, ry * 0.44, pal["skull_lo"])
    poly(d, [hp(0.0, -2.0), hp(5.4, -2.6), hp(5.2, -7.4), hp(2.6, -9.4), hp(-0.6, -8.0), hp(-1.8, -4.8)], pal["skull"])
    # cheekbone shadow
    line(d, hp(-0.4, -1.6), hp(1.8, -3.0), col(pal["skull_lo"]), 2)
    # deep eye sockets with violet/crimson embers
    face = ctx["pose"].get("face", "normal")
    ex, ey = hp(3.0, 1.8)
    glowc = pal["violet_hi"] if ctx["pose"].get("sword_glow", 0) >= 1 else pal["crimson_hi"]
    if face in ("hurt", "dead", "closed"):
        ell(d, ex - 0.8, ey, 3.0, 2.6, "#140c1c")
        line(d, (ex - 3.2, ey + 0.4), (ex + 2.0, ey + 0.4), col(pal["skull_lo"]), 1)
        if face != "closed":
            line(d, (ex - 2, ey - 1), (ex + 1, ey + 1), col(pal["crimson"]), 1)
    else:
        ell(d, ex - 0.8, ey, 3.2, 2.9, "#140c1c")
        ell(d, ex - 0.6, ey, 1.6, 1.8, pal["crimson"])
        rect(d, ex - 1.2, ey - 1.2, ex, ey, "#ffe0e8")
        dot(d, ex + 0.8, ey, glowc, 2)
        # second, smaller eye socket behind (skull-like)
        ell(d, *hp(0.0, 1.4), 2.2, 2.2, "#140c1c")
        dot(d, hp(0.0, 1.4)[0], hp(0.0, 1.4)[1], glowc, 1)
        # heavy brow
        poly(d, [hp(0.2, 4.6), hp(6.0, 3.4), hp(5.8, 1.8), hp(1.4, 2.6)], pal["skull_lo"])
        line(d, hp(0.4, 4.2), hp(5.4, 3.2), col(pal["armor_lo"]), 1)
    # fanged maw
    mx, my = hp(2.6, -6.2)
    poly(d, [(mx - 4.6, my - 1.2), (mx + 3.8, my - 1.8), (mx + 3.2, my + 2.2), (mx - 3.8, my + 2.4)], "#140c1c")
    for ox in (-3.4, -1.2, 1.2, 3.0):
        poly(d, [(mx + ox - 0.9, my - 1.4), (mx + ox, my - 3.8), (mx + ox + 0.9, my - 1.4)], pal["skull"])
    for ox in (-2.4, 0.2, 2.4):
        poly(d, [(mx + ox - 0.9, my + 2.2), (mx + ox, my + 4.6), (mx + ox + 0.9, my + 2.2)], pal["skull"])
    # horizontal jaw plate
    capsule(d, hp(-1.4, -9.6), hp(4.8, -10.0), 2.8, 2.4, pal["armor_hi"])
    # cracks in the mask glowing violet
    line(d, hp(4.6, 4.8), hp(5.6, 2.6), col(pal["crack"]), 1)
    line(d, hp(5.6, 2.6), hp(4.8, 1.2), col(pal["crack_hot"]), 1)
    # horn ring + near great horn
    h0 = hp(0.8, 9.0)
    h1 = add(h0, vec(150, 5.2))
    h2 = add(h1, vec(166, 5.0))
    h3 = add(h2, vec(186, 3.4))
    capsule(d, h0, h1, 6.6, 5.4, pal["horn"])
    capsule(d, h1, h2, 5.4, 3.8, pal["horn"])
    capsule(d, h2, h3, 3.8, 1.6, pal["horn"])
    line(d, add(h0, (1.2, -1.4)), add(h1, (1.2, -1.2)), col(pal["horn_lo"]), 1)
    capsule(d, add(h0, (0.6, -3.2)), add(h0, (0.6, 3.0)), 2.6, 2.6, pal["gold"])
    dot(d, h3[0] - 0.4, h3[1] + 0.8, pal["crimson"], 2)
    # central crown horn
    c0 = hp(0.2, 9.6)
    c1 = add(c0, vec(182, 4.2))
    c2 = add(c1, vec(190, 3.2))
    capsule(d, c0, c1, 4.6, 3.4, pal["horn"])
    capsule(d, c1, c2, 3.4, 1.4, pal["horn"])
    capsule(d, add(c0, (0, -2.6)), add(c0, (0, 2.4)), 2.2, 2.2, pal["gold"])
    # small crown spikes
    for ang, ln in ((130, 4.6), (112, 4.0)):
        b = hp(-4.8, 8.2)
        tip = add(b, vec(ang, ln))
        poly(d, [(b[0] - 1.8, b[1] + 1.6), tip, (b[0] + 1.8, b[1] + 1.6)], pal["bone"])


def ras_weapon(d, ctx):
    pose = ctx["pose"]
    draw_greatsword(d, ctx["grip"], ctx["wdir"], 42.0, RAS_PAL, width=11.0, handle=9.5,
                    glow=pose.get("sword_glow", 0) >= 1)


def ras_anims():
    A = {}
    ARC_C = ["#ffffff", "#ff9ab0", "#ff2e5c"]
    ARC_V = ["#ffffff", "#e0b0ff", "#a04cff"]
    ARC_CV = ["#ffe0f0", "#ff5c8c", "#a04cff"]
    VFLAME = [RAS_PAL["violet"], RAS_PAL["violet_hi"]]
    CFLAME = [RAS_PAL["energy"], "#ffb0c0"]
    # idle 4: towering, sword low in front, cape breathing
    base = P(dx=-14, lean=9, leg_n=knee(26, 26), leg_f=knee(-26, 22), arm_n=(16, 36), two_hand=True, grip_back=10,
             weapon=52, ik_bend=-1, htilt=2, face="angry", sword_glow=1)
    fr = []
    for i in range(4):
        s = math.sin(2 * math.pi * i / 4)
        fr.append(dp(base, bob=round(s * 1.4), lean=9 + 1.4 * s, arm_n=(16 + 1.5 * s, 36 + 2 * s), weapon=52 - 1.6 * s,
                     wind=3 * s, htilt=2 + 1.0 * s,
                     fx=[dict(kind="flame", z="back", cx=0, cy=-6, items=[(-26, 0, VFLAME, 5, 9 + 2 * s), (22, 0, CFLAME, 4, 8 + 1.5 * s)], alpha=200)]))
    A["idle"] = dict(frames=fr, fps=5, loop=True)

    # walk 6
    n_th = [22, 10, -6, -20, -6, 10]
    n_bd = [24, 18, 20, 34, 50, 42]
    legs = arm_cycle_legs(n_th, n_bd, 6)
    fr = []
    for i in range(6):
        s = math.sin(2 * math.pi * i / 6)
        fr.append(P(dx=-14 + round(0.8 * s), lean=10 + 1.4 * s, leg_n=legs[i][0], leg_f=legs[i][1], arm_n=(16 + 1.5 * s, 36 + 2 * s),
                    two_hand=True, grip_back=10, weapon=51 - 1.6 * s, ik_bend=-1, htilt=2, wind=3 * s + 2, face="angry", sword_glow=1,
                    fx=[dict(kind="flame", z="back", cx=0, cy=-6, items=[(-26, 0, VFLAME, 5, 10), (22, 0, CFLAME, 4, 8)], alpha=190),
                        dict(kind="dust", z="back", cx=-14, cy=-8, puffs=[(-30, 0, 6, "#6a5a78"), (-38, -5, 4, "#4a3c5c")], alpha=170)] if i in (0, 3) else
                       [dict(kind="flame", z="back", cx=0, cy=-6, items=[(-26, 0, VFLAME, 5, 9), (22, 0, CFLAME, 4, 8)], alpha=180)]))
    A["walk"] = dict(frames=fr, fps=6, loop=True)

    # windup 4: heaving the greatsword up and back
    A["windup"] = dict(frames=[
        P(dx=-12, lean=5, leg_n=knee(26, 32), leg_f=knee(-28, 22), arm_n=(44, 72), two_hand=True, grip_back=10, weapon=-70, ik_bend=1, htilt=0, face="angry", wind=2, sword_glow=1,
          fx=[dict(kind="flame", z="back", cx=0, cy=-8, items=[(-24, 0, VFLAME, 5, 12), (22, 0, CFLAME, 4, 10)], alpha=200)]),
        P(dx=-11, lean=-3, leg_n=knee(22, 40), leg_f=knee(-30, 26), arm_n=(64, 96), two_hand=True, grip_back=10, weapon=-112, ik_bend=1, htilt=-3, face="angry", wind=-2, sword_glow=1,
          fx=[dict(kind="ring", z="back", cx=0, cy=-56, r0=26, r1=32, n=14, c=["#a04cff", "#e0b0ff"], alpha=150),
              dict(kind="flame", z="back", cx=0, cy=-8, items=[(-24, 0, VFLAME, 6, 15), (22, 0, CFLAME, 5, 12)], alpha=220),
              dict(kind="glint", cx=-8, cy=-64, s=4, c="#ffffff", c2="#c04cff")]),
        P(dx=-10, lean=-6, leg_n=knee(20, 44), leg_f=knee(-32, 28), arm_n=(74, 108), two_hand=True, grip_back=10, weapon=-130, ik_bend=1, htilt=-4, face="angry", wind=-4, sword_glow=2,
          fx=[dict(kind="ring", z="back", cx=0, cy=-58, r0=34, r1=44, n=18, c=["#a04cff", "#e0b0ff"], alpha=190),
              dict(kind="glint", cx=2, cy=-76, s=6, c="#ffffff", c2="#ff5c8c"),
              dict(kind="flame", z="back", cx=0, cy=-8, items=[(-24, 0, VFLAME, 6, 18), (22, 0, CFLAME, 5, 14)], alpha=235)]),
        P(dx=-10, lean=-5, leg_n=knee(20, 44), leg_f=knee(-32, 28), arm_n=(72, 106), two_hand=True, grip_back=10, weapon=-128, ik_bend=1, htilt=-3, face="angry", wind=-3, sword_glow=2,
          fx=[dict(kind="ring", z="back", cx=0, cy=-58, r0=30, r1=38, n=16, c=["#a04cff", "#e0b0ff"], alpha=170),
              dict(kind="flame", z="back", cx=0, cy=-8, items=[(-24, 0, VFLAME, 6, 16), (22, 0, CFLAME, 5, 13)], alpha=220)]),
    ], fps=8, loop=False)

    # attack 4: 鬼哭断 — colossal diagonal cleave
    A["attack"] = dict(frames=[
        P(dx=-12, lean=4, leg_n=knee(24, 38), leg_f=knee(-30, 24), arm_n=(54, 82), two_hand=True, grip_back=10, weapon=-82, ik_bend=1, htilt=-2, face="angry", wind=4, sword_glow=1,
          fx=[dict(kind="arc", z="back", cx=0, cy=-50, r=42, a0=-112, a1=-170, w=10, c=ARC_V, alpha=160)]),
        P(dx=-15, lean=18, leg_n=knee(38, 40), leg_f=knee(-36, 14), arm_n=(28, 18), two_hand=True, grip_back=10, weapon=46, ik_bend=-1, htilt=3, face="angry", wind=16, cloth_amp=1.4, sword_glow=1,
          fx=[dict(kind="arc", cx=2, cy=-54, r=48, a0=-160, a1=54, w=15, c=ARC_C, alpha=250),
              dict(kind="arc", cx=2, cy=-54, r=40, a0=-136, a1=26, w=9, c=ARC_CV, alpha=190),
              dict(kind="arc", cx=2, cy=-54, r=32, a0=-116, a1=10, w=6, c=ARC_V, alpha=140),
              dict(kind="streak", z="back", x=-8, y=36, len=28, c="#ff5c8c", alpha=200, w=2),
              dict(kind="flame", z="back", cx=0, cy=-8, items=[(-26, 0, VFLAME, 6, 18), (22, 0, CFLAME, 5, 14)], alpha=230),
              dict(kind="spark", cx=40, cy=-22, s=8, c="#ffffff", c2="#ff5c8c"),
              dict(kind="spark", cx=-30, cy=-58, s=5, c="#e0b0ff", c2="#a04cff")]),
        P(dx=-17, lean=24, leg_n=knee(42, 52), leg_f=knee(-38, 18), arm_n=(24, 14), two_hand=True, grip_back=10, weapon=52, ik_bend=-1, htilt=6, face="angry", wind=10, cloth_amp=1.3, sword_glow=1,
          fx=[dict(kind="arc", cx=0, cy=-44, r=44, a0=-36, a1=90, w=12, c=ARC_CV, alpha=185),
              dict(kind="arc", cx=0, cy=-44, r=36, a0=-12, a1=66, w=7, c=ARC_V, alpha=140),
              dict(kind="dust", cx=8, cy=-8, puffs=[(-4, 0, 8, "#7a6a8a"), (10, -4, 6, "#4a3c5c"), (20, 0, 5, "#6a5a78"), (-14, -2, 5, "#5a4a6c")]),
              dict(kind="bolt", z="back", pts=[(-30, -10), (-18, -20), (-8, -10), (4, -22), (16, -10), (24, -18)], c="#ff5c8c", w=2, alpha=230),
              dict(kind="spark", cx=34, cy=-10, s=7, c="#ffffff", c2="#ff5c8c"),
              dict(kind="flame", z="back", cx=0, cy=-8, items=[(-24, 0, VFLAME, 6, 16), (20, 0, CFLAME, 5, 12)], alpha=220)]),
        P(dx=-16, lean=11, leg_n=knee(28, 28), leg_f=knee(-26, 18), arm_n=(16, 36), two_hand=True, grip_back=10, weapon=51, ik_bend=-1, htilt=2, face="angry", wind=4, sword_glow=1,
          fx=[dict(kind="dust", cx=8, cy=-8, puffs=[(0, 0, 5, "#5a4a6c"), (8, -2, 3, "#3a2e4c")]),
              dict(kind="flame", z="back", cx=0, cy=-6, items=[(-24, 0, VFLAME, 5, 11), (20, 0, CFLAME, 4, 9)], alpha=200)]),
    ], fps=10, loop=False)

    A["recover"] = dict(frames=[
        P(dx=-17, lean=14, leg_n=knee(32, 32), leg_f=knee(-30, 22), arm_n=(17, 36), two_hand=True, grip_back=10, weapon=51, ik_bend=-1, htilt=3, face="angry", wind=3, sword_glow=1,
          fx=[dict(kind="flame", z="back", cx=0, cy=-6, items=[(-24, 0, VFLAME, 5, 11)], alpha=180)]),
        dp(base, bob=1),
        dp(base),
    ], fps=8, loop=False)

    # cast 4: 鬼哭招来 — raises the blade, pillars of violet flame
    A["cast"] = dict(frames=[
        P(dx=-12, lean=6, leg_n=knee(28, 36), leg_f=knee(-28, 24), arm_n=(44, 74), two_hand=True, grip_back=10, weapon=-72, ik_bend=1, htilt=0, face="angry", wind=6, cloth_amp=1.3, sword_glow=1,
          fx=[dict(kind="ring", z="back", cx=0, cy=-58, r0=28, r1=36, n=16, c=["#a04cff", "#e0b0ff"], alpha=150),
              dict(kind="flame", z="back", cx=0, cy=-8, items=[(-24, 0, VFLAME, 6, 16), (22, 0, CFLAME, 5, 13)], alpha=215)]),
        P(dx=-11, lean=0, leg_n=knee(28, 40), leg_f=knee(-30, 26), arm_n=(64, 98), two_hand=True, grip_back=10, weapon=-122, ik_bend=1, htilt=-3, face="angry", wind=10, cloth_amp=1.7, sword_glow=2,
          fx=[dict(kind="ring", z="back", cx=0, cy=-58, r0=38, r1=48, n=20, c=["#a04cff", "#e0b0ff"], alpha=195),
              dict(kind="ring", z="back", cx=0, cy=-58, r0=22, r1=30, n=14, c=["#ff5c8c", "#ffb0c0"], alpha=165),
              dict(kind="flame", z="back", cx=0, cy=-8, items=[(-24, 0, VFLAME, 8, 26), (-4, 2, CFLAME, 7, 22), (18, 0, VFLAME, 7, 24), (30, 2, CFLAME, 6, 18)], alpha=240),
              dict(kind="glint", z="back", cx=0, cy=-76, s=6, c="#ffffff", c2="#e0b0ff")]),
        P(dx=-11, lean=-3, bob=-1, leg_n=knee(28, 42), leg_f=knee(-30, 28), arm_n=(74, 108), two_hand=True, grip_back=10, weapon=-134, ik_bend=1, htilt=-5, face="angry", wind=14, cloth_amp=1.9, sword_glow=2,
          fx=[dict(kind="ring", z="back", cx=0, cy=-58, r0=46, r1=56, n=24, c=["#a04cff", "#e0b0ff", "#ffffff"], alpha=235),
              dict(kind="ring", z="back", cx=0, cy=-58, r0=28, r1=38, n=18, c=["#ff5c8c", "#ffb0c0"], alpha=200),
              dict(kind="burst", z="back", cx=0, cy=-60, r=32, n=12, c=["#ffffff", "#c04cff"], alpha=220),
              dict(kind="flame", z="back", cx=0, cy=-8, items=[(-28, 0, VFLAME, 9, 32), (-10, 2, CFLAME, 8, 28), (8, 0, VFLAME, 8, 30), (24, 2, CFLAME, 8, 24), (0, -8, ["#e0b0ff", "#ffffff"], 6, 16)], alpha=250),
              dict(kind="glint", z="back", cx=0, cy=-80, s=8, c="#ffffff", c2="#c04cff"),
              dict(kind="spark", z="back", cx=-36, cy=-62, s=6, c="#ffffff", c2="#a04cff"),
              dict(kind="spark", z="back", cx=36, cy=-60, s=6, c="#ffe0f0", c2="#ff5c8c")]),
        P(dx=-12, lean=5, leg_n=knee(28, 34), leg_f=knee(-28, 22), arm_n=(46, 76), two_hand=True, grip_back=10, weapon=-64, ik_bend=1, htilt=1, face="angry", wind=6, cloth_amp=1.3, sword_glow=1,
          fx=[dict(kind="flame", z="back", cx=0, cy=-8, items=[(-24, 0, VFLAME, 6, 15), (22, 0, CFLAME, 5, 12)], alpha=200)]),
    ], fps=8, loop=False)

    # dash 3: shadow rush
    A["dash"] = dict(frames=[
        P(dx=-14, lean=26, leg_n=knee(40, 42), leg_f=knee(-38, 28), arm_n=(16, 8), two_hand=True, grip_back=10, weapon=-96, ik_bend=1, htilt=-4, face="angry", wind=24, cloth_amp=1.6, sword_glow=1,
          fx=[dict(kind="streak", z="back", x=-8, y=26, len=26, c="#c04cff", alpha=190, w=2),
              dict(kind="flame", z="back", cx=0, cy=-8, items=[(-24, 0, VFLAME, 6, 16), (22, 0, CFLAME, 5, 12)], alpha=220),
              dict(kind="dust", z="back", cx=-14, cy=-8, puffs=[(-28, 0, 6, "#6a5a78"), (-36, -5, 4, "#4a3c5c")])]),
        P(dx=-11, lean=36, leg_n=knee(52, 40), leg_f=knee(-48, 28), arm_n=(12, 4), two_hand=True, grip_back=10, weapon=-104, ik_bend=1, htilt=-8, face="angry", wind=34, cloth_amp=1.8, sword_glow=1,
          fx=[dict(kind="streak", z="back", x=-6, y=22, len=40, c="#ffffff", alpha=220, w=2),
              dict(kind="streak", z="back", x=-8, y=34, len=44, c="#c04cff", alpha=200, w=2),
              dict(kind="streak", z="back", x=-10, y=46, len=32, c="#ff5c8c", alpha=180),
              dict(kind="bolt", z="back", pts=[(-44, -26), (-32, -18), (-22, -28), (-10, -18), (2, -26)], c="#c04cff", w=2, alpha=220),
              dict(kind="flame", z="back", cx=0, cy=-8, items=[(-26, 0, VFLAME, 7, 20), (20, 0, CFLAME, 6, 16)], alpha=235),
              dict(kind="dust", z="back", cx=-16, cy=-8, puffs=[(-32, 0, 7, "#7a6a8a"), (-42, -5, 5, "#4a3c5c"), (-26, -9, 4, "#5a4a6c")])]),
        P(dx=-13, lean=22, leg_n=knee(42, 36), leg_f=knee(-34, 22), arm_n=(18, 10), two_hand=True, grip_back=10, weapon=-88, ik_bend=1, htilt=-4, face="angry", wind=20, cloth_amp=1.4, sword_glow=1,
          fx=[dict(kind="streak", z="back", x=-8, y=28, len=26, c="#c04cff", alpha=160, w=2),
              dict(kind="flame", z="back", cx=0, cy=-8, items=[(-24, 0, VFLAME, 5, 13)], alpha=200)]),
    ], fps=12, loop=False)

    A["hurt"] = dict(frames=human_hurt(160, arm_n=(28, 74), arm_f=(34, 56), dx=-2, lean=-8, wind=-8, spark_c="#ff8ab0", s=1.55), fps=9, loop=False)
    A["stagger"] = dict(frames=human_stagger(162, arm_n=(8, 76), arm_f=(18, 42), dx=-3, lean=-14, wind=-10, spark_c="#e0b0ff", s=1.55), fps=8, loop=False)
    dfr = human_death(150, scale=1.55, arm_hang=(28, 74), arm_f=(34, 56), wind=-10, dust_c="#6a5a78",
                      arm_lying=(165, 145), arm_f_lying=(150, 130), spark_c="#ff8ab0",
                      final_fx=[dict(kind="spark", items=None, cx=-28, cy=-10, s=5, c="#ffffff", c2="#c04cff"),
                                dict(kind="flame", items=[(-24, -10, VFLAME, 5, 12), (2, -10, CFLAME, 4, 9)], alpha=200)])
    tune_boss_death(dfr, 1.55, dx=-12.0, py=-21.0, leg_lying=(40, 80), leg_lying_f=(55, 100))
    A["death"] = dict(frames=dfr, fps=7, loop=False)

    # phase 4: 羅刹顕現 — true demon king form
    A["phase"] = dict(frames=[
        P(dx=-12, lean=10, leg_n=knee(30, 40), leg_f=knee(-30, 24), arm_n=(40, 68), two_hand=True, grip_back=10, weapon=-76, ik_bend=1, htilt=0, face="angry", wind=8, cloth_amp=1.4, sword_glow=2,
          fx=[dict(kind="ring", z="back", cx=0, cy=-58, r0=34, r1=42, n=18, c=["#a04cff", "#e0b0ff"], alpha=160),
              dict(kind="flame", z="back", cx=0, cy=-8, items=[(-26, 0, VFLAME, 7, 20), (22, 0, CFLAME, 6, 16)], alpha=225)]),
        P(dx=-11, lean=2, leg_n=knee(30, 42), leg_f=knee(-32, 26), arm_n=(62, 96), two_hand=True, grip_back=10, weapon=-118, ik_bend=1, htilt=-3, face="angry", wind=14, cloth_amp=1.8, sword_glow=2,
          fx=[dict(kind="ring", z="back", cx=0, cy=-58, r0=44, r1=54, n=22, c=["#a04cff", "#e0b0ff", "#ffffff"], alpha=225),
              dict(kind="ring", z="back", cx=0, cy=-58, r0=26, r1=36, n=16, c=["#ff5c8c", "#ffb0c0"], alpha=190),
              dict(kind="burst", z="back", cx=0, cy=-60, r=28, n=12, c=["#ffffff", "#c04cff"], alpha=210),
              dict(kind="flame", z="back", cx=0, cy=-8, items=[(-28, 0, VFLAME, 9, 30), (-8, 2, CFLAME, 8, 26), (10, 0, VFLAME, 8, 28), (26, 2, CFLAME, 7, 22)], alpha=245),
              dict(kind="glint", z="back", cx=-2, cy=-76, s=7, c="#ffffff", c2="#e0b0ff")]),
        P(dx=-11, lean=-3, bob=-1, leg_n=knee(30, 44), leg_f=knee(-32, 28), arm_n=(78, 112), two_hand=True, grip_back=10, weapon=-134, ik_bend=1, htilt=-6, face="angry", wind=20, cloth_amp=1.95, sword_glow=2,
          fx=[dict(kind="ring", z="back", cx=0, cy=-58, r0=48, r1=56, n=26, c=["#a04cff", "#e0b0ff", "#ffffff"], alpha=240),
              dict(kind="ring", z="back", cx=0, cy=-58, r0=30, r1=40, n=18, c=["#ff5c8c", "#ffb0c0"], alpha=205),
              dict(kind="burst", z="back", cx=0, cy=-60, r=38, n=14, c=["#ffffff", "#c04cff"], alpha=225),
              dict(kind="flame", z="back", cx=0, cy=-8, items=[(-30, 0, VFLAME, 10, 36), (-12, 2, CFLAME, 9, 32), (6, 0, VFLAME, 9, 34), (22, 2, CFLAME, 9, 28), (34, 4, VFLAME, 7, 22), (0, -10, ["#e0b0ff", "#ffffff"], 7, 18)], alpha=250),
              dict(kind="glint", z="back", cx=0, cy=-82, s=9, c="#ffffff", c2="#c04cff"),
              dict(kind="spark", z="back", cx=-36, cy=-66, s=7, c="#ffffff", c2="#a04cff"),
              dict(kind="spark", z="back", cx=36, cy=-64, s=7, c="#ffe0f0", c2="#ff5c8c")]),
        P(dx=-11, lean=0, leg_n=knee(30, 38), leg_f=knee(-30, 24), arm_n=(70, 104), two_hand=True, grip_back=10, weapon=-126, ik_bend=1, htilt=-3, face="angry", wind=12, cloth_amp=1.6, sword_glow=2,
          fx=[dict(kind="ring", z="back", cx=0, cy=-58, r0=34, r1=44, n=18, c=["#a04cff", "#e0b0ff"], alpha=160),
              dict(kind="flame", z="back", cx=0, cy=-8, items=[(-26, 0, VFLAME, 7, 20), (22, 0, CFLAME, 6, 17)], alpha=215)]),
    ], fps=7, loop=False)
    return A


def make_rasetsu():
    return register(dict(
        key="boss_rasetsu", frame=128, origin=(0.5, 0.9375), anchor=(64, 120), pal=RAS_PAL,
        geom=boss_geom(thigh=19.0, shin=18.0, sole=4.0, torso=40.0, neck=4.0, arm_l1=18.0, arm_l2=18.0,
                       arm_w=(12.0, 10.5, 10.5, 9.0), hand_r=5.4, hip_split=5.0, sh_w=34.0, sh_near=0.22, sh_far=0.30,
                       sh_y=3.0, torso_w_bot=29.0, torso_w_top=38.0, torso_bulge=4.5, thigh_w=13.5, shin_w=11.5,
                       head_rx=12.0, head_ry=11.5, head_off=2.4, foot_len=10.0, foot_h=5.5, neck_w=9.5, leg_hi=False, arm_hi=False, knee_guard=True),
        back=ras_back, outfit=ras_outfit, head=ras_head, front=lambda d, c: None, weapon=ras_weapon,
        anims=ras_anims(), label="Rasetsu", outline=(10, 6, 16),
    ))


make_rasetsu()


# ---------------------------------------------------------------------------
# Sprite-sheet assembly + metadata
# ---------------------------------------------------------------------------


def build_sheet(spec):
    anims = spec["anims"]
    rows = max(a["row"] for a in anims.values()) + 1
    W = spec["frame"]
    sheet = Image.new("RGBA", (COLS * W, rows * W), (0, 0, 0, 0))
    issues = []
    for name, a in anims.items():
        frames = a["frames"]
        row = a["row"]
        if len(frames) > COLS:
            issues.append(f"{spec['key']}.{name}: {len(frames)} frames > {COLS}")
        phase0 = (row * 1.37) % 6.28
        for i, pose in enumerate(frames):
            if len(pose) == 0:
                continue
            phase = phase0 + i * 0.9 * pose.get("cloth_speed", 1.0)
            img = render_character(spec, pose, phase)
            arr = np.array(img)
            # bounds check
            xs = np.where(arr[..., 3] > 0)[1]
            ys = np.where(arr[..., 3] > 0)[0]
            if len(xs):
                if xs.min() <= 0 or xs.max() >= W - 1 or ys.min() <= 0 or ys.max() >= W - 1:
                    issues.append(f"{spec['key']}.{name}[{i}] touches frame edge x={xs.min()}..{xs.max()} y={ys.min()}..{ys.max()}")
            sheet.paste(img, (i * W, row * W))
    return sheet, rows, issues


def write_sprites(only=None):
    SPRITES_DIR.mkdir(parents=True, exist_ok=True)
    meta = {}
    all_issues = []
    for key, spec in SPECS.items():
        if only and key != only:
            continue
        for row, (name, a) in enumerate(spec["anims"].items()):
            a["row"] = row
        sheet, rows, issues = build_sheet(spec)
        sheet.save(SPRITES_DIR / f"{key}.png", optimize=True)
        meta[key] = dict(
            file=f"res://assets/sprites/{key}.png", frame_w=spec["frame"], frame_h=spec["frame"],
            origin=[spec["origin"][0], spec["origin"][1]],
            animations={n: dict(row=a["row"], frames=len(a["frames"]), fps=a["fps"], loop=bool(a["loop"]))
                        for n, a in spec["anims"].items()},
        )
        all_issues += issues
    if not only:
        # preserve contract key order
        ordered = {k: meta[k] for k in SPEC_ORDER if k in meta}
        (SPRITES_DIR / "sprites.json").write_text(json.dumps(ordered, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    return all_issues


SPEC_ORDER = ["player", "ashigaru", "ronin", "archer", "shinobi", "brute", "sohei", "onmyoji",
              "boss_aorashi", "boss_enma", "boss_sekka", "boss_jinrai", "boss_rasetsu"]


# ---------------------------------------------------------------------------
# Preview (labels are ASCII because we have no Japanese pixel font in Pillow)
# ---------------------------------------------------------------------------


def build_art_preview():
    if not SPECS:
        return
    try:
        font = ImageFont.load_default()
    except Exception:
        font = None
    keys = [k for k in SPEC_ORDER if k in SPECS]
    scale = 2
    cell = 128 * 2  # largest frame at 2x
    picks_player = ["idle", "run", "light1", "light2", "light3", "heavy", "ultimate", "parry"]
    picks_enemy = ["idle", "walk", "windup", "attack", "cast", "dash", "death"]
    picks_boss = ["idle", "walk", "windup", "attack", "cast", "phase", "death"]
    cols = 8
    row_h = cell + 16
    W = max(1200, cols * cell + 30)
    H = 46 + len(keys) * row_h
    canvas = Image.new("RGBA", (W, H), (18, 21, 34, 255))
    d = ImageDraw.Draw(canvas)
    d.text((16, 12), "BLADE ECHO - sprite contact sheet (2x, key poses)", fill=(242, 234, 215), font=font)
    for r, key in enumerate(keys):
        spec = SPECS[key]
        y0 = 40 + r * row_h
        d.text((8, y0 + cell // 2), key[:9], fill=(242, 210, 138), font=font)
        picks = picks_player if key == "player" else (picks_boss if spec["frame"] == 128 else picks_enemy)
        for c, an in enumerate(picks):
            if an not in spec["anims"]:
                continue
            a = spec["anims"][an]
            frames = a["frames"]
            key_frames = {"idle": 0, "walk": 1, "run": 1, "windup": len(frames) - 1, "attack": len(frames) // 2,
                          "cast": len(frames) // 2 + 1 if len(frames) > 2 else len(frames) // 2,
                          "dash": len(frames) // 2, "phase": len(frames) // 2 + 1 if len(frames) > 2 else len(frames) // 2,
                          "death": len(frames) // 2 + 1 if len(frames) > 3 else len(frames) // 2,
                          "light1": 1, "light2": 1, "light3": 2, "heavy": 2, "ultimate": 4, "parry": 1}
            fi = min(len(frames) - 1, key_frames.get(an, len(frames) // 2))
            img = render_character(spec, frames[fi], 1.3 + fi * 0.9)
            if spec["frame"] == 96:
                padded = Image.new("RGBA", (128, 128), (0, 0, 0, 0))
                padded.paste(img, (16, 16))
                img = padded
            big = img.resize((128 * 2, 128 * 2), Image.NEAREST)
            x = 30 + c * cell
            # checker / panel
            d.rectangle((x, y0, x + cell - 6, y0 + cell - 4), fill=(27, 34, 58, 255))
            d.rectangle((x, y0 + cell - 80, x + cell - 6, y0 + cell - 4), fill=(35, 43, 72, 255))
            canvas.alpha_composite(big, (x, y0))
            d.text((x + 6, y0 + cell - 20), f"{an}", fill=(154, 164, 189), font=font)
    DOCS_DIR.mkdir(parents=True, exist_ok=True)
    canvas.convert("RGB").save(DOCS_DIR / "art_preview.png", optimize=True)


# ===========================================================================
# BACKGROUND ART
# ===========================================================================

BW, BH = 640, 360
BAYER4 = (np.array([[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]], dtype=np.float32) + 0.5) / 16.0 - 0.5


def bayer_tiled(h, w):
    return np.tile(BAYER4, (h // 4 + 1, w // 4 + 1))[:h, :w]


def gradient_array(stops, levels=18, dither=0.9, w=BW, h=BH):
    ys = np.linspace(0.0, 1.0, h, dtype=np.float32)
    pos = [s[0] for s in stops]
    cols = [hx(s[1]) if isinstance(s[1], str) else s[1] for s in stops]
    arr = np.zeros((h, w, 3), dtype=np.float32)
    for c in range(3):
        arr[..., c] = np.interp(ys, pos, [q[c] for q in cols])[:, None]
    step = 255.0 / (levels - 1)
    q = arr / step + bayer_tiled(h, w) * (dither * 1.15)
    q = np.clip(np.round(q), 0, levels - 1) * step
    return Image.fromarray(q.astype(np.uint8), "RGB").convert("RGBA")


def blend_field(img, field, rgb, max_alpha=0.5, steps=5, dither=0.7):
    """Composite a colored light/mist field onto an RGBA/RGB image with banded, dithered alpha."""
    a_np = np.asarray(img.convert("RGBA")).astype(np.float32)
    h, w = field.shape
    f = np.clip(field, 0.0, 1.0)
    q = np.floor(f * steps + bayer_tiled(h, w) * dither + 0.5) / steps
    q = np.clip(q, 0.0, 1.0) * max_alpha
    c = np.array(rgb if not isinstance(rgb, str) else hx(rgb), dtype=np.float32)
    a_np[..., :3] = a_np[..., :3] * (1.0 - q[..., None]) + c[None, None, :] * q[..., None]
    out = Image.fromarray(np.clip(a_np, 0, 255).astype(np.uint8), "RGBA")
    return out


def grid_xy(w=BW, h=BH):
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    return xx, yy


def efield(xx, yy, cx, cy, rx, ry):
    t = ((xx - cx) / rx) ** 2 + ((yy - cy) / ry) ** 2
    return np.clip(1.0 - t, 0.0, 1.0)


def radial_field(xx, yy, cx, cy, r, power=2.0):
    d = np.sqrt((xx - cx) ** 2 + (yy - cy) ** 2) / r
    return np.clip(1.0 - d, 0.0, 1.0) ** power


def cloud_field(xx, yy, blobs, ripple_amp=0.25, ripple_freq=3.0, seed=0):
    f = np.zeros_like(xx)
    for (cx, cy, rx, ry) in blobs:
        f = np.maximum(f, efield(xx, yy, cx, cy, rx, ry))
    if ripple_amp > 0:
        ph = seed * 1.7
        rip = 0.72 + ripple_amp * (0.6 * np.sin(xx / 23.0 + ph) + 0.4 * np.sin(xx / 9.0 + ph * 2.0)) * np.clip(1.0 - np.abs(yy - np.mean([b[1] for b in blobs])) / 80.0, 0.3, 1.0)
        f = np.clip(f * rip, 0.0, 1.0)
    return f


def paint_moon(img, cx, cy, r, base, shade, hi, crater_col, craters, rim_dir=(-0.6, -0.6), rim_w=3.0, dither=0.35):
    w, h = img.size
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    dx, dy = xx - cx, yy - cy
    dist = np.sqrt(dx * dx + dy * dy)
    disc = dist <= r
    layer = np.zeros((h, w, 4), dtype=np.uint8)
    b = hx(base) if isinstance(base, str) else base
    s = hx(shade) if isinstance(shade, str) else shade
    hh = hx(hi) if isinstance(hi, str) else hi
    cc = hx(crater_col) if isinstance(crater_col, str) else crater_col
    base_arr = np.zeros((h, w, 3), dtype=np.float32)
    base_arr[...] = np.array(b, dtype=np.float32)
    # shaded lower-left terminator with a dithered boundary
    tx = (dx + 0.34 * r) / (0.94 * r)
    ty = (dy - 0.16 * r) / (0.94 * r)
    tval = tx * tx + ty * ty
    sd = disc & (tval <= 1.0 + bayer_tiled(h, w) * (dither * 2.0))
    base_arr[sd] = np.array(s, dtype=np.float32)
    # craters
    for (ox, oy, cr, mul) in craters:
        m = disc & (((dx - ox) ** 2 + (dy - oy) ** 2) <= cr * cr)
        ccol = np.array(cc if mul >= 1 else tuple(int(v * (0.86 if mul < 1 else 1.0)) for v in cc), dtype=np.float32)
        base_arr[m] = ccol * mul if mul < 1 else ccol
        # little lit crescent on each crater's upper-right rim
        m2 = disc & (((dx - ox - 0.8) ** 2 + (dy - oy - 0.8) ** 2) <= (cr * 0.72) ** 2)
        base_arr[m & ~m2] = np.array(hh, dtype=np.float32) * 0.92
    # rim highlight on the lit side
    rim = disc & (dist >= r - rim_w) & ((dx * rim_dir[0] + dy * rim_dir[1]) > 0.18 * r)
    base_arr[rim] = np.array(hh, dtype=np.float32)
    layer[disc, :3] = np.clip(base_arr[disc], 0, 255).astype(np.uint8)
    layer[disc, 3] = 255
    return Image.alpha_composite(img, Image.fromarray(layer, "RGBA"))


def add_stars(img, rng, n, ymax, cols=("#f4f0e0", "#bfe8f4", "#8fe7ff"), alpha_range=(70, 220), xmax=BW):
    layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for _ in range(n):
        x = rng.randint(0, xmax - 1)
        y = int((rng.random() ** 1.35) * ymax)
        c = hx(rng.choice(cols))
        a = rng.randint(*alpha_range)
        if rng.random() < 0.86:
            d.point((x, y), fill=col(c, a))
        else:
            s = 2 if rng.random() < 0.6 else 1
            d.rectangle((x, y, x + s, y + s), fill=col(c, a))
            if rng.random() < 0.35:
                d.point((x - 1, y + 1), fill=col(c, a // 2))
                d.point((x + s + 1, y + 1), fill=col(c, a // 2))
                d.point((x + 1, y - 1), fill=col(c, a // 2))
                d.point((x + 1, y + s + 1), fill=col(c, a // 2))
    return Image.alpha_composite(img, layer)


def add_soft_clouds(img, field, rgb, max_alpha, steps=5, dither=0.8):
    return blend_field(img, field, rgb, max_alpha, steps, dither)


def add_particles(layer, rng, n, cols, y0, y1, x0=0, x1=BW, size_choices=(1, 1, 1, 2), alpha_range=(120, 240), sway=0):
    d = ImageDraw.Draw(layer)
    for _ in range(n):
        x = rng.randint(x0, x1 - 1)
        y = rng.randint(y0, y1 - 1)
        s = rng.choice(size_choices)
        c = hx(rng.choice(cols))
        a = rng.randint(*alpha_range)
        if sway:
            x += int(math.sin(y * 0.11 + rng.random() * 6.0) * sway)
        d.rectangle((x, y, x + s - 1, y + s - 1), fill=col(c, a))
        if s == 2 and rng.random() < 0.4:
            d.point((x, y), fill=col("#ffffff", min(255, a + 20)))


# ---------------------------------------------------------------------------
# Sky layers
# ---------------------------------------------------------------------------


def sky_bamboo():
    W, H = BW, BH
    xx, yy = grid_xy()
    rng = random.Random(1101)
    img = gradient_array([(0.0, "#050a16"), (0.25, "#091524"), (0.48, "#0f2636"), (0.70, "#163e48"),
                          (0.86, "#1f5150"), (1.0, "#173c40")], levels=18, dither=0.95)
    img = add_stars(img, rng, 170, 215, ["#f2f0e2", "#c8ece8", "#8fe7ff", "#ffffff"], (60, 200))
    # moon halo
    img = blend_field(img, radial_field(xx, yy, 432, 104, 190, 2.2), "#8fd8d0", 0.34, steps=7, dither=0.9)
    img = blend_field(img, radial_field(xx, yy, 432, 104, 105, 1.8), "#c8f0e4", 0.32, steps=6, dither=0.8)
    craters = [(-20, -12, 10, 1.0), (14, 6, 8, 0.94), (5, 26, 7, 0.9), (-26, 20, 6, 0.9), (28, -20, 5, 1.0),
               (-6, -30, 4, 0.94), (30, 22, 4, 0.9), (-34, -2, 4, 1.0)]
    img = paint_moon(img, 432, 104, 60, "#e9f2e3", "#b4d5cb", "#ffffff", "#cfe4d8", craters, rim_dir=(-0.65, -0.65), rim_w=3.0)
    # soft night clouds around the moon and horizon
    c1 = cloud_field(xx, yy, [(390, 142, 130, 14), (460, 136, 90, 11), (300, 150, 120, 10)], 0.3, seed=1)
    img = blend_field(img, c1, "#0b2232", 0.55, steps=5, dither=0.8)
    c2 = cloud_field(xx, yy, [(140, 118, 130, 12), (60, 124, 80, 9), (590, 82, 80, 9)], 0.35, seed=2)
    img = blend_field(img, c2, "#122c40", 0.42, steps=5, dither=0.8)
    c3 = cloud_field(xx, yy, [(470, 168, 120, 12), (330, 176, 110, 9), (580, 160, 90, 9)], 0.3, seed=3)
    img = blend_field(img, c3, "#1c4854", 0.45, steps=5, dither=0.8)
    # low mist glow at the horizon
    mist = np.exp(-((yy - 236.0 - 7.0 * np.sin(xx / 61.0) - 3.0 * np.sin(xx / 23.0)) / 26.0) ** 2)
    img = blend_field(img, mist, "#4a9a92", 0.42, steps=6, dither=0.85)
    mist2 = np.exp(-((yy - 250.0 - 5.0 * np.sin(xx / 47.0 + 1.0)) / 18.0) ** 2)
    img = blend_field(img, mist2, "#8fd8cc", 0.25, steps=5, dither=0.8)
    # faint teal haze streaks
    streak = np.clip(np.sin(yy / 7.0 + np.sin(xx / 90.0) * 1.4) * 0.5 + 0.5, 0, 1) ** 6 * np.exp(-((yy - 222) / 40.0) ** 2)
    img = blend_field(img, streak, "#7fe7d8", 0.12, steps=4, dither=0.7)
    return img.convert("RGB")


def sky_castle():
    W, H = BW, BH
    xx, yy = grid_xy()
    rng = random.Random(2202)
    img = gradient_array([(0.0, "#140813"), (0.20, "#2a0d1c"), (0.40, "#561822"), (0.58, "#8c2a24"),
                          (0.74, "#c64c2c"), (0.85, "#ef8a3e"), (0.94, "#f2a252"), (1.0, "#9a3a26")], levels=20, dither=0.95)
    img = add_stars(img, rng, 45, 110, ["#ffe2b8", "#ffc890", "#f4e0cc"], (40, 130))
    # low sun / fireball haze
    img = blend_field(img, radial_field(xx, yy, 468, 206, 170, 2.0), "#ff9a4a", 0.42, steps=7, dither=0.9)
    img = blend_field(img, radial_field(xx, yy, 468, 206, 80, 1.8), "#ffd27a", 0.5, steps=6, dither=0.8)
    img = paint_moon(img, 468, 206, 30, "#ffe2a0", "#ffb05a", "#fff6d8", "#ffc878", [(-8, -6, 6, 0.95), (9, 4, 5, 0.92), (2, 12, 4, 0.9)],
                     rim_dir=(-0.6, -0.7), rim_w=2.0)
    # dark smoke clouds across the top, belly lit by the fires below
    up = cloud_field(xx, yy, [(120, 52, 190, 34), (330, 40, 170, 30), (540, 64, 170, 36), (60, 82, 110, 20)], 0.35, seed=4)
    img = blend_field(img, up, "#1c0d18", 0.72, steps=5, dither=0.85)
    up2 = cloud_field(xx, yy, [(250, 98, 170, 20), (470, 112, 140, 18), (80, 118, 110, 16)], 0.4, seed=5)
    img = blend_field(img, up2, "#39161e", 0.55, steps=5, dither=0.85)
    lit = cloud_field(xx, yy, [(180, 126, 150, 10), (420, 132, 120, 10), (590, 120, 90, 9)], 0.4, seed=6)
    img = blend_field(img, lit, "#ff8a4a", 0.30, steps=5, dither=0.8)
    mid = cloud_field(xx, yy, [(100, 168, 160, 12), (340, 178, 150, 10), (560, 160, 120, 12)], 0.35, seed=7)
    img = blend_field(img, mid, "#7a2620", 0.42, steps=5, dither=0.8)
    midlit = cloud_field(xx, yy, [(100, 174, 150, 6), (340, 184, 140, 5), (560, 166, 110, 6)], 0.35, seed=8)
    img = blend_field(img, midlit, "#ffb05a", 0.32, steps=5, dither=0.8)
    # smoke columns rising behind the horizon
    for i, (cx, top, wdt) in enumerate(((150, 70, 46), (330, 90, 54), (585, 60, 40))):
        col_f = np.zeros_like(xx)
        for k in range(5):
            cy = 226 - k * (226 - top) / 5.0
            cxk = cx + np.sin(k * 1.2 + i * 2.0) * 26.0
            col_f = np.maximum(col_f, efield(xx, yy, cxk, cy, wdt * (0.55 + 0.15 * k), 28 + k * 4))
        img = blend_field(img, col_f, "#241019", 0.42, steps=4, dither=0.8)
    # fire glow at the horizon
    fire = np.exp(-((yy - 238.0 - 8.0 * np.sin(xx / 57.0 + 0.4) - 4.0 * np.sin(xx / 19.0)) / 20.0) ** 2)
    img = blend_field(img, fire, "#ffb24a", 0.46, steps=7, dither=0.9)
    fire2 = np.exp(-((yy - 248.0) / 11.0) ** 2)
    img = blend_field(img, fire2, "#ff7a3a", 0.4, steps=5, dither=0.8)
    # drifting embers and ash flecks
    part, d = new_layer(W, H)
    add_particles(part, rng, 130, ["#ffcf6a", "#ff9a3c", "#ff6a2e", "#ffe2a0", "#ffdf8a"], 120, 300, 0, W, (1, 1, 1, 2), (90, 230), sway=10)
    add_particles(part, rng, 50, ["#2a1218", "#3a1820"], 70, 240, 0, W, (1, 2, 2), (110, 190), sway=14)
    img = Image.alpha_composite(img, part)
    return img.convert("RGB")


def sky_ice():
    W, H = BW, BH
    xx, yy = grid_xy()
    rng = random.Random(3303)
    img = gradient_array([(0.0, "#08152e"), (0.22, "#112a52"), (0.46, "#1f4878"), (0.66, "#3e72a2"),
                          (0.82, "#77a7cb"), (0.93, "#b6d8ec"), (1.0, "#cfe6f4")], levels=20, dither=0.95)
    img = add_stars(img, rng, 95, 175, ["#f2f8ff", "#bfe8ff", "#8fdcff"], (60, 190))
    # aurora curtains (periodic-looking over the static sky)
    for i, (y0, amp, k, ph, hh, colr, ma) in enumerate((
            (52, 18, 1.0, 0.4, 66, "#54e0c4", 0.34), (78, 22, 2.0, 2.1, 54, "#8fe7ff", 0.30),
            (44, 15, 1.0, 4.0, 48, "#a48cff", 0.26), (108, 16, 2.0, 5.2, 34, "#6ae8c0", 0.22))):
        yc = y0 + amp * np.sin(xx / W * 2 * math.pi * k + ph) + 6.0 * np.sin(xx / W * 2 * math.pi * (k * 2 + 1) + ph * 1.7)
        top = yc - hh
        band = np.clip((yy - top) / np.maximum(8.0, yc - top), 0.0, 1.0) * np.clip((yc - yy) / 6.0 + 0.15, 0.0, 1.0)
        rays = 0.55 + 0.45 * np.sin(xx / 9.0 + np.sin(xx / 70.0 + ph) * 2.0)
        band = np.clip(band * rays * np.clip(1.15 - (xx / W) * 0.55, 0.2, 1.0), 0.0, 1.0)
        img = blend_field(img, band, colr, ma, steps=6, dither=0.85)
    # pale winter sun with halo
    img = blend_field(img, radial_field(xx, yy, 498, 84, 140, 2.2), "#cfe8ff", 0.36, steps=7, dither=0.9)
    img = blend_field(img, radial_field(xx, yy, 498, 84, 74, 1.7), "#eef8ff", 0.42, steps=6, dither=0.8)
    img = paint_moon(img, 498, 84, 32, "#f4f9f4", "#cfe2ee", "#ffffff", "#dce8f0", [(-8, -4, 5, 0.92), (7, 8, 4, 0.94), (-2, 12, 3, 0.9)],
                     rim_dir=(-0.6, -0.65), rim_w=2.0)
    # cold cloud bands and horizon haze
    c1 = cloud_field(xx, yy, [(160, 150, 150, 12), (340, 160, 120, 10), (580, 148, 100, 10)], 0.3, seed=11)
    img = blend_field(img, c1, "#2c527c", 0.34, steps=5, dither=0.8)
    c2 = cloud_field(xx, yy, [(90, 190, 150, 12), (300, 196, 140, 10), (510, 188, 130, 12), (630, 194, 80, 8)], 0.32, seed=12)
    img = blend_field(img, c2, "#cfe4f2", 0.34, steps=5, dither=0.8)
    c3 = cloud_field(xx, yy, [(200, 212, 160, 9), (450, 216, 150, 8), (600, 208, 90, 8)], 0.3, seed=13)
    img = blend_field(img, c3, "#7aa6c8", 0.36, steps=5, dither=0.8)
    haze = np.exp(-((yy - 238.0 - 5.0 * np.sin(xx / 63.0)) / 18.0) ** 2)
    img = blend_field(img, haze, "#dff0fa", 0.42, steps=6, dither=0.85)
    # high snow motes / ice sparkle
    part, d = new_layer(W, H)
    add_particles(part, rng, 70, ["#ffffff", "#dff4ff", "#bfe8ff"], 60, 240, 0, W, (1, 1, 2), (80, 190))
    img = Image.alpha_composite(img, part)
    return img.convert("RGB")


def sky_storm():
    W, H = BW, BH
    xx, yy = grid_xy()
    rng = random.Random(4404)
    img = gradient_array([(0.0, "#05071a"), (0.28, "#0d1230"), (0.52, "#171d46"), (0.76, "#222650"),
                          (0.92, "#262a4a"), (1.0, "#14172c")], levels=18, dither=0.95)
    img = add_stars(img, rng, 40, 70, ["#dfe6ff", "#bfd0ff"], (40, 110))
    # lightning glow regions behind the clouds
    img = blend_field(img, radial_field(xx, yy, 186, 84, 170, 2.0), "#ffe066", 0.30, steps=7, dither=0.9)
    img = blend_field(img, radial_field(xx, yy, 532, 70, 120, 2.0), "#ffe066", 0.22, steps=6, dither=0.9)
    # heavy storm clouds
    g1 = cloud_field(xx, yy, [(90, 46, 170, 36), (270, 34, 190, 32), (460, 44, 190, 34), (610, 62, 110, 30)], 0.36, seed=21)
    img = blend_field(img, g1, "#1d2248", 0.82, steps=5, dither=0.85)
    g2 = cloud_field(xx, yy, [(180, 86, 160, 22), (390, 96, 150, 20), (580, 84, 120, 22), (40, 100, 90, 16)], 0.4, seed=22)
    img = blend_field(img, g2, "#2a2f5c", 0.62, steps=5, dither=0.85)
    litc = cloud_field(xx, yy, [(180, 92, 120, 14), (300, 60, 100, 12), (530, 80, 90, 12), (450, 52, 80, 10)], 0.5, seed=23)
    img = blend_field(img, litc, "#bfc0d8", 0.26, steps=5, dither=0.8)
    g3 = cloud_field(xx, yy, [(60, 142, 150, 16), (260, 156, 140, 16), (470, 146, 150, 14), (630, 156, 90, 14)], 0.35, seed=24)
    img = blend_field(img, g3, "#343a66", 0.5, steps=5, dither=0.85)
    g3lit = cloud_field(xx, yy, [(70, 148, 130, 7), (250, 162, 120, 6), (470, 152, 130, 6)], 0.4, seed=25)
    img = blend_field(img, g3lit, "#ffe066", 0.22, steps=5, dither=0.8)
    # lightning bolts: wide glow pass, mid pass, bright core
    bolts = [
        ([(196, 12), (176, 44), (190, 66), (154, 98), (170, 120), (132, 154), (148, 172), (128, 204)], 3),
        ([(520, 26), (536, 52), (522, 70), (550, 96), (538, 116), (558, 142)], 2),
        ([(360, 118), (350, 138), (364, 152), (352, 174)], 2),
    ]
    branches = [
        [(176, 44), (206, 60), (200, 80), (222, 94)],
        [(190, 66), (164, 76), (158, 96)],
        [(170, 120), (196, 134), (190, 150), (208, 166)],
        [(536, 52), (560, 64), (554, 82)],
        [(550, 96), (574, 108), (566, 126)],
    ]
    for pass_i, (width, mul, color) in enumerate(((9, 0.12, "#ffe066"), (5, 0.25, "#ffe066"), (3, 0.75, "#fff3a0"), (1, 1.0, "#ffffff"))):
        gl, gd = new_layer(W, H)
        for pts, wgt in bolts:
            wdt = max(1, int(round(width * (1.0 if wgt == 3 else 0.72))))
            gd.line([(int(px), int(py)) for px, py in pts], fill=col(hx(color), int(255 * mul)), width=wdt, joint="curve")
        if pass_i in (1, 2, 3):
            for pts in branches:
                wdt = max(1, int(round(width * 0.55)))
                gd.line([(int(px), int(py)) for px, py in pts], fill=col(hx(color), int(235 * mul)), width=wdt, joint="curve")
        img = Image.alpha_composite(img, gl)
    # flash halos near the strike zones
    img = blend_field(img, radial_field(xx, yy, 170, 124, 60, 1.8), "#fff3a0", 0.22, steps=5, dither=0.8)
    # horizon electric haze
    haze = np.exp(-((yy - 236.0 - 5.0 * np.sin(xx / 53.0 + 0.6)) / 20.0) ** 2)
    img = blend_field(img, haze, "#ffe066", 0.20, steps=6, dither=0.85)
    # rain streaks (subtle, mostly upper half)
    part, d = new_layer(W, H)
    for _ in range(110):
        x = rng.randint(-20, W + 10)
        y = rng.randint(0, 240)
        ln = rng.randint(5, 11)
        d.line((x, y, x - int(ln * 0.45), y + ln), fill=col("#9ab0d8", rng.randint(35, 80)), width=1)
    img = Image.alpha_composite(img, part)
    return img.convert("RGB")


def sky_citadel():
    W, H = BW, BH
    xx, yy = grid_xy()
    rng = random.Random(5505)
    img = gradient_array([(0.0, "#06030a"), (0.22, "#130611"), (0.46, "#2e0916"), (0.68, "#560f1e"),
                          (0.84, "#8a1b28"), (0.93, "#6a1422"), (1.0, "#3a0b16")], levels=20, dither=0.95)
    img = add_stars(img, rng, 55, 130, ["#ffb0b8", "#ffe0d0", "#a84c6c"], (40, 140))
    # eclipse corona
    img = blend_field(img, radial_field(xx, yy, 426, 104, 190, 2.2), "#ff3048", 0.34, steps=7, dither=0.9)
    img = blend_field(img, radial_field(xx, yy, 426, 104, 110, 1.8), "#ff6a4a", 0.36, steps=6, dither=0.85)
    # jagged corona flares
    flare_layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    fd = ImageDraw.Draw(flare_layer)
    for k in range(20):
        a = 2 * math.pi * k / 20 + 0.13
        ln = 74 + 14 * math.sin(k * 2.3) + (8 if k % 3 == 0 else 0)
        wdt = 0.075 if k % 2 == 0 else 0.05
        pts = [(426 + math.cos(a - wdt) * 58, 104 + math.sin(a - wdt) * 58),
               (426 + math.cos(a) * ln, 104 + math.sin(a) * ln),
               (426 + math.cos(a + wdt) * 58, 104 + math.sin(a + wdt) * 58)]
        poly(fd, pts, col("#ff5a4a", 170 if k % 3 == 0 else 110))
    img = Image.alpha_composite(img, flare_layer)
    # eclipsed disc: crimson rim, black body, hot inner ring
    img = paint_moon(img, 426, 104, 62, "#ff8a5c", "#ff4a52", "#ffe0b0", "#c8363e", [], rim_dir=(0.6, 0.65), rim_w=4.0)
    img = paint_moon(img, 426, 104, 57, "#1a0812", "#0c040a", "#3a1024", "#2a0c18",
                     [(-16, -10, 12, 0.8), (12, 14, 10, 0.85), (20, -18, 7, 0.85), (-22, 18, 8, 0.8), (0, 30, 6, 0.85)],
                     rim_dir=(0.7, 0.7), rim_w=2.2)
    # fiery corona sparks around the rim
    dl = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    dd = ImageDraw.Draw(dl)
    for k in range(44):
        a = rng.random() * 2 * math.pi
        rr = 64 + rng.random() * 26
        x = 426 + math.cos(a) * rr
        y = 104 + math.sin(a) * rr
        c = hx(rng.choice(["#ff8a5c", "#ffb070", "#ff4a52", "#ffe0b0"]))
        dd.point((int(x), int(y)), fill=col(c, rng.randint(130, 240)))
        if rng.random() < 0.3:
            dd.point((int(x + 1), int(y)), fill=col(c, 120))
    img = Image.alpha_composite(img, dl)
    # dark clouds crossing the eclipse and filling the sky
    c1 = cloud_field(xx, yy, [(130, 62, 190, 26), (330, 84, 140, 18), (560, 50, 160, 28)], 0.38, seed=31)
    img = blend_field(img, c1, "#12060f", 0.72, steps=5, dither=0.85)
    c2 = cloud_field(xx, yy, [(360, 148, 170, 16), (540, 156, 120, 16), (90, 160, 140, 16)], 0.35, seed=32)
    img = blend_field(img, c2, "#1c0814", 0.6, steps=5, dither=0.85)
    c2lit = cloud_field(xx, yy, [(360, 154, 140, 7), (540, 162, 100, 6), (95, 166, 110, 6)], 0.4, seed=33)
    img = blend_field(img, c2lit, "#c83444", 0.26, steps=5, dither=0.8)
    c3 = cloud_field(xx, yy, [(150, 196, 160, 12), (410, 204, 150, 10), (600, 192, 100, 12)], 0.3, seed=34)
    img = blend_field(img, c3, "#3a0c1c", 0.5, steps=5, dither=0.8)
    # hellish horizon glow
    glow = np.exp(-((yy - 236.0 - 7.0 * np.sin(xx / 59.0 + 0.9) - 3.0 * np.sin(xx / 21.0)) / 22.0) ** 2)
    img = blend_field(img, glow, "#ff3a4a", 0.42, steps=7, dither=0.9)
    glow2 = np.exp(-((yy - 250.0) / 12.0) ** 2)
    img = blend_field(img, glow2, "#ff7a4a", 0.28, steps=5, dither=0.8)
    # drifting embers
    part, d = new_layer(W, H)
    add_particles(part, rng, 150, ["#ff6a5c", "#ffcf6a", "#ff3a4a", "#ffb090", "#c04cff"], 110, 310, 0, W, (1, 1, 2, 2), (100, 240), sway=12)
    img = Image.alpha_composite(img, part)
    return img.convert("RGB")


# ---------------------------------------------------------------------------
# Parallax layer helpers
# ---------------------------------------------------------------------------


def layer_alpha_field(layer, field, rgb, max_alpha, steps=5, dither=0.8):
    h, w = field.shape
    f = np.clip(field, 0.0, 1.0)
    q = np.clip(np.floor(f * steps + bayer_tiled(h, w) * dither + 0.5) / steps, 0.0, 1.0) * max_alpha
    a = (q * 255.0).astype(np.uint8)
    c = hx(rgb) if isinstance(rgb, str) else rgb
    tmp = np.zeros((h, w, 4), dtype=np.uint8)
    tmp[..., 0], tmp[..., 1], tmp[..., 2], tmp[..., 3] = c[0], c[1], c[2], a
    return Image.alpha_composite(layer, Image.fromarray(tmp, "RGBA"))


def periodic_ridge(base_y, waves, w=BW):
    x = np.arange(w, dtype=np.float32)
    y = np.full(w, float(base_y), dtype=np.float32)
    for (cycles, amp, phase, kind) in waves:
        t = x / w * cycles + phase
        if kind == "tri":
            v = 1.0 - 2.0 * np.abs((t % 1.0) - 0.5)
            v = 1.0 - v  # peaks where t hits integer+? use inverted triangle
            v = -v + 1.0
        elif kind == "abs":
            v = np.abs(np.sin(t * math.pi))
        else:
            v = 0.5 + 0.5 * np.sin(2 * math.pi * t)
        y -= amp * v
    return y


def ridge_layer(yline, col_top, col_bot, bottom=252, hi=None, hi_w=1.5, dither=0.6, levels=10, alpha=255, snow=None,
                snow_depth=0.0):
    yy, xx = np.mgrid[0:BH, 0:BW].astype(np.float32)
    yl = yline[None, :]
    mask = (yy >= yl) & (yy <= bottom)
    ct = np.array(hx(col_top) if isinstance(col_top, str) else col_top, dtype=np.float32)
    cb = np.array(hx(col_bot) if isinstance(col_bot, str) else col_bot, dtype=np.float32)
    denom = max(1.0, float(bottom - np.min(yline)))
    t = np.clip((yy - yl) / denom, 0.0, 1.0)
    step = 1.0 / (levels - 1)
    tq = np.clip(np.round(t / step + bayer_tiled(BH, BW) * dither), 0, levels - 1) * step
    arr = np.zeros((BH, BW, 4), dtype=np.uint8)
    rgb = ct[None, None, :] * (1 - tq[..., None]) + cb[None, None, :] * tq[..., None]
    arr[..., :3] = np.clip(rgb, 0, 255).astype(np.uint8)
    arr[..., 3] = np.where(mask, alpha, 0).astype(np.uint8)
    if hi is not None:
        hc = np.array(hx(hi) if isinstance(hi, str) else hi, dtype=np.float32)
        edge = mask & ((yy - yl) < hi_w)
        arr[edge, :3] = hc.astype(np.uint8)
    if snow is not None and snow_depth > 0:
        sc = np.array(hx(snow) if isinstance(snow, str) else snow, dtype=np.float32)
        depth = snow_depth * (0.55 + 0.45 * np.sin(xx * 0.09 + np.sin(xx * 0.021) * 2.0))
        sm = mask & ((yy - yl) <= depth + bayer_tiled(BH, BW) * 3.0)
        arr[sm, :3] = sc.astype(np.uint8)
    return Image.fromarray(arr, "RGBA")


def draw_pagoda(d, x, base_y, tiers=3, body_w=50, body_h=20, roof_w=78, roof_h=8, body_c="#2a1418", roof_c="#1c0d12",
                edge_c="#6a2a28", win_c="#ffb04a", dx=0, alpha=255, spire=True, shrink=0.82, floors_gap=0.2):
    y = float(base_y)
    bc = col(hx(body_c), alpha)
    rc = col(hx(roof_c), alpha)
    for t in range(tiers):
        w = body_w * (shrink ** t)
        h = body_h * (0.93 ** t)
        rw = roof_w * (shrink ** t)
        cx = x + dx
        # body
        rect(d, cx - w / 2, y - h, cx + w / 2, y, bc)
        if win_c:
            wc = col(hx(win_c), alpha)
            for k in (-1, 1):
                wx = cx + k * w * 0.22
                rect(d, wx - 2, y - h * 0.68, wx + 1, y - h * 0.40, wc)
            if t == 0:
                rect(d, cx - 4, y - h * 0.86, cx + 3, y - h * 0.5, col(shade(hx(body_c), -0.3), alpha))
        # upturned roof
        ry = y - h
        pts = [(cx - rw / 2, ry + 3), (cx - rw / 2 - 5, ry - 2), (cx - rw * 0.30, ry - roof_h), (cx + rw * 0.30, ry - roof_h),
               (cx + rw / 2 + 5, ry - 2), (cx + rw / 2, ry + 3), (cx + rw * 0.30, ry + 5), (cx - rw * 0.30, ry + 5)]
        poly(d, pts, rc)
        if edge_c:
            ec = col(hx(edge_c), alpha)
            line(d, (cx - rw / 2 - 5, ry - 2), (cx - rw * 0.30, ry - roof_h), ec, 1)
            line(d, (cx - rw * 0.30, ry - roof_h), (cx + rw * 0.30, ry - roof_h), ec, 1)
            line(d, (cx + rw * 0.30, ry - roof_h), (cx + rw / 2 + 5, ry - 2), ec, 1)
            line(d, (cx - rw / 2, ry + 3), (cx + rw / 2, ry + 3), col(shade(hx(roof_c), -0.3), alpha), 1)
        y = ry - roof_h + roof_h * floors_gap
    if spire:
        cx = x + dx
        line(d, (cx, y), (cx, y - 13), col(hx(roof_c), alpha), 2)
        dot(d, cx - 1, y - 15, col(hx(edge_c or roof_c), alpha), 2)
        dot(d, cx - 1, y - 6, col(hx(edge_c or roof_c), alpha), 2)


def draw_torii(d, x, base_y, h, w, c, c_hi=None, dx=0, alpha=255, pillar_w=None):
    cc = col(hx(c), alpha)
    hi = col(hx(c_hi), alpha) if c_hi else None
    cx = x + dx
    pw = pillar_w or max(4, int(w * 0.085))
    top = base_y - h
    # pillars (slight inward lean at top)
    for sgn in (-1, 1):
        bx = cx + sgn * w * 0.38
        tx = cx + sgn * w * 0.34
        poly(d, [(tx - pw / 2, top + h * 0.12), (tx + pw / 2, top + h * 0.12), (bx + pw / 2 + 1, base_y), (bx - pw / 2 - 1, base_y)], cc)
        rect(d, bx - pw / 2 - 2, base_y - 4, bx + pw / 2 + 2, base_y, cc)
        if hi:
            line(d, (tx + pw / 2 - 1, top + h * 0.12), (bx + pw / 2, base_y - 2), hi, 1)
    # nuki (lower crossbeam)
    y_n = top + h * 0.30
    rect(d, cx - w * 0.44, y_n, cx + w * 0.44, y_n + max(4, h * 0.06), cc)
    if hi:
        line(d, (cx - w * 0.44, y_n), (cx + w * 0.44, y_n), hi, 1)
    # kasagi (curved top lintel) with upturned ends
    y_t = top
    th = max(5, h * 0.075)
    pts = [(cx - w * 0.56, y_t - 1), (cx - w * 0.50, y_t + th), (cx + w * 0.50, y_t + th), (cx + w * 0.56, y_t - 1),
           (cx + w * 0.46, y_t + th * 0.3), (cx + w * 0.30, y_t + th * 0.5), (cx - w * 0.30, y_t + th * 0.5),
           (cx - w * 0.46, y_t + th * 0.3)]
    poly(d, pts, cc)
    rect(d, cx - w * 0.47, y_t + th, cx + w * 0.47, y_t + th + max(3, th * 0.55), cc)
    if hi:
        line(d, (cx - w * 0.50, y_t + th), (cx + w * 0.50, y_t + th), hi, 1)
    # centre tablet
    rect(d, cx - max(2, w * 0.035), y_t + th * 0.4, cx + max(2, w * 0.035), y_n, cc)


def draw_ice_spire(d, x, base, h, w, dx, cols, lean=0.0, alpha=255):
    dark, mid, light, hi = [col(hx(c), alpha) for c in cols]
    cx = x + dx
    tipx = cx + lean
    left = (cx - w / 2, base)
    lsh = (cx - w * 0.32 + lean * 0.55, base - h * 0.55)
    tip = (tipx, base - h)
    rsh = (cx + w * 0.30 + lean * 0.50, base - h * 0.60)
    right = (cx + w / 2, base)
    poly(d, [left, lsh, tip, rsh, right], mid)
    poly(d, [left, lsh, tip, (cx, base)], dark)
    poly(d, [tip, rsh, right, (cx, base)], light)
    line(d, tip, lsh, hi, 1)
    line(d, tip, (cx + w * 0.08, base - h * 0.25), hi, 1)
    line(d, (cx, base), (cx - w * 0.1, base - h * 0.45), dark, 1)


def draw_dead_tree(d, x, base, h, dx, c, c_hi, seed=0, alpha=255):
    rng = random.Random(seed)
    cc = col(hx(c), alpha)
    hi = col(hx(c_hi), alpha)
    cx = x + dx

    def branch(x0, y0, ang, length, width, depth):
        x1 = x0 + math.sin(math.radians(ang)) * length
        y1 = y0 - math.cos(math.radians(ang)) * length
        d.line((int(round(x0)), int(round(y0)), int(round(x1)), int(round(y1))), fill=cc, width=max(1, int(round(width))))
        if width >= 2:
            d.line((int(round(x0 + 1)), int(round(y0)), int(round(x1 + 1)), int(round(y1))), fill=hi, width=1)
        if depth <= 0:
            return
        n = 2 if depth > 1 else rng.choice((1, 2))
        for k in range(n):
            da = rng.choice((-1, 1)) * rng.uniform(22, 42)
            branch(x1, y1, ang + da, length * rng.uniform(0.55, 0.72), width * 0.62, depth - 1)

    branch(cx, base, rng.uniform(-6, 6), h * 0.42, 4, 3)


def wrap_x(fn):
    for off in (-BW, 0, BW):
        fn(off)


# ---------------------------------------------------------------------------
# Far layers (tileable, low contrast)
# ---------------------------------------------------------------------------


def far_bamboo():
    layer = Image.new("RGBA", (BW, BH), (0, 0, 0, 0))
    y1 = periodic_ridge(212, [(1, 20, 0.25, "tri"), (2, 16, 0.55, "tri"), (3, 9, 0.1, "sin"), (5, 5, 0.4, "sin")])
    r1 = ridge_layer(y1, "#1b4753", "#12313e", bottom=254, hi="#2f6a70", hi_w=1.6, dither=0.6, levels=9, alpha=238)
    layer = Image.alpha_composite(layer, r1)
    xx, yy = grid_xy()
    mist = np.exp(-((yy - 226.0 - 5.0 * np.sin(xx / 57.0)) / 13.0) ** 2)
    layer = layer_alpha_field(layer, mist, "#3f8788", 0.36, steps=5, dither=0.8)
    y2 = periodic_ridge(238, [(2, 15, 0.15, "tri"), (3, 11, 0.55, "tri"), (1, 9, 0.8, "sin"), (5, 4, 0.3, "sin")])
    r2 = ridge_layer(y2, "#143b44", "#0d2934", bottom=254, hi="#245862", hi_w=1.4, dither=0.6, levels=9, alpha=250)
    layer = Image.alpha_composite(layer, r2)
    mist2 = np.exp(-((yy - 246.0 - 3.0 * np.sin(xx / 43.0 + 1.0)) / 8.0) ** 2)
    layer = layer_alpha_field(layer, mist2, "#5aa09a", 0.28, steps=5, dither=0.8)
    return layer


def far_castle():
    layer = Image.new("RGBA", (BW, BH), (0, 0, 0, 0))
    xx, yy = grid_xy()
    glow = np.exp(-((yy - 238.0 - 6.0 * np.sin(xx / 61.0)) / 24.0) ** 2)
    layer = layer_alpha_field(layer, glow, "#ff8a4a", 0.30, steps=6, dither=0.85)
    y1 = periodic_ridge(231, [(1, 15, 0.2, "tri"), (2, 13, 0.6, "tri"), (3, 7, 0.1, "sin"), (5, 4, 0.45, "sin")])
    r1 = ridge_layer(y1, "#2c1319", "#1f0d13", bottom=254, hi="#4a2022", hi_w=1.4, dither=0.6, levels=8, alpha=242)
    layer = Image.alpha_composite(layer, r1)
    d = ImageDraw.Draw(layer)
    # distant burning keeps
    specs = [
        (134, 233, 3, 34, 13, 54, 6, "#2a1218", "#1d0d12", "#6a2824"),
        (472, 234, 4, 44, 15, 68, 7, "#2a1218", "#1b0c11", "#74302a"),
        (608, 233, 2, 26, 11, 42, 5, "#2a1218", "#1d0d12", "#5a2422"),
    ]
    for (x, by, tiers, bw, bh, rw, rh, bc, rc, ec) in specs:
        wrap_x(lambda dx, x=x, by=by, tiers=tiers, bw=bw, bh=bh, rw=rw, rh=rh, bc=bc, rc=rc, ec=ec:
               draw_pagoda(d, x, by, tiers, bw, bh, rw, rh, bc, rc, ec, win_c="#ffb04a", dx=dx, alpha=240))
    # tiny wall / roofs along the ridge
    for x in (60, 240, 330, 560):
        wrap_x(lambda dx, x=x: (rect(d, x - 16 + dx, 226, x + 16 + dx, 234, col("#241016", 235)),
                                poly(d, [(x - 22 + dx, 227), (x - 12 + dx, 221), (x + 12 + dx, 221), (x + 22 + dx, 227)], col("#1a0b10", 235))))
    mist = np.exp(-((yy - 241.0 - 4.0 * np.sin(xx / 49.0 + 0.7)) / 10.0) ** 2)
    layer = layer_alpha_field(layer, mist, "#c05a34", 0.28, steps=5, dither=0.8)
    # smoke lit from below
    smoke = cloud_field(xx, yy, [(100, 206, 120, 9), (350, 200, 130, 8), (560, 208, 110, 9)], 0.3, seed=41)
    layer = layer_alpha_field(layer, smoke, "#3a1a1e", 0.42, steps=5, dither=0.8)
    return layer


def far_ice():
    layer = Image.new("RGBA", (BW, BH), (0, 0, 0, 0))
    xx, yy = grid_xy()
    y1 = periodic_ridge(233, [(2, 54, 0.12, "tri"), (3, 36, 0.48, "tri"), (5, 18, 0.2, "tri"), (7, 9, 0.65, "sin"), (11, 4, 0.3, "sin")])
    r1 = ridge_layer(y1, "#7ea8c8", "#3f668c", bottom=254, hi="#cfe6f6", hi_w=2.0, dither=0.65, levels=10, alpha=240,
                     snow="#d8ecfa", snow_depth=13.0)
    layer = Image.alpha_composite(layer, r1)
    mist = np.exp(-((yy - 228.0 - 4.0 * np.sin(xx / 59.0)) / 12.0) ** 2)
    layer = layer_alpha_field(layer, mist, "#cfe4f4", 0.34, steps=5, dither=0.8)
    y2 = periodic_ridge(241, [(2, 20, 0.45, "tri"), (4, 13, 0.1, "tri"), (7, 7, 0.6, "sin"), (1, 6, 0.2, "sin")])
    r2 = ridge_layer(y2, "#50769c", "#2f5078", bottom=254, hi="#a8cce8", hi_w=1.5, dither=0.6, levels=9, alpha=248,
                     snow="#c2e0f4", snow_depth=6.0)
    layer = Image.alpha_composite(layer, r2)
    mist2 = np.exp(-((yy - 247.0 - 3.0 * np.sin(xx / 41.0 + 0.4)) / 8.0) ** 2)
    layer = layer_alpha_field(layer, mist2, "#e6f4fc", 0.34, steps=5, dither=0.8)
    return layer


def far_storm():
    layer = Image.new("RGBA", (BW, BH), (0, 0, 0, 0))
    xx, yy = grid_xy()
    y1 = periodic_ridge(232, [(2, 22, 0.2, "tri"), (4, 13, 0.55, "tri"), (1, 9, 0.8, "sin"), (5, 5, 0.3, "sin")])
    r1 = ridge_layer(y1, "#1b2246", "#0e1230", bottom=254, hi="#2f3a66", hi_w=1.5, dither=0.6, levels=8, alpha=244)
    layer = Image.alpha_composite(layer, r1)
    d = ImageDraw.Draw(layer)
    # distant pagodas and torii
    wrap_x(lambda dx: draw_pagoda(d, 108, 234, 3, 32, 12, 50, 6, "#161c3c", "#0f1430", "#3a4676", win_c="#c8b44a", dx=dx, alpha=242))
    wrap_x(lambda dx: draw_pagoda(d, 520, 235, 4, 42, 13, 64, 7, "#161c3c", "#0f1430", "#3d4a7a", win_c="#d8c45a", dx=dx, alpha=242))
    wrap_x(lambda dx: draw_torii(d, 300, 236, 46, 54, "#1a2042", "#3a4676", dx=dx, alpha=240, pillar_w=4))
    wrap_x(lambda dx: draw_pagoda(d, 404, 234, 2, 24, 10, 38, 5, "#161c3c", "#0f1430", "#384470", win_c="#c8b44a", dx=dx, alpha=236))
    # high thin cloud strip behind landmarks for depth
    smoke = cloud_field(xx, yy, [(140, 226, 130, 8), (360, 232, 140, 7), (580, 224, 110, 8)], 0.3, seed=44)
    layer = layer_alpha_field(layer, smoke, "#2f3568", 0.42, steps=5, dither=0.8)
    # faint electric rim mist
    mist = np.exp(-((yy - 244.0 - 3.0 * np.sin(xx / 47.0 + 1.2)) / 9.0) ** 2)
    layer = layer_alpha_field(layer, mist, "#8a86a8", 0.22, steps=5, dither=0.8)
    return layer


def far_citadel():
    layer = Image.new("RGBA", (BW, BH), (0, 0, 0, 0))
    xx, yy = grid_xy()
    glow = np.exp(-((yy - 236.0 - 6.0 * np.sin(xx / 59.0 + 0.9)) / 22.0) ** 2)
    layer = layer_alpha_field(layer, glow, "#ff3a4a", 0.24, steps=6, dither=0.85)
    y1 = periodic_ridge(233, [(3, 44, 0.2, "tri"), (5, 24, 0.45, "tri"), (2, 20, 0.7, "tri"), (7, 10, 0.1, "sin"), (11, 5, 0.6, "sin")])
    r1 = ridge_layer(y1, "#35101f", "#1a0814", bottom=254, hi="#7a2032", hi_w=1.6, dither=0.65, levels=9, alpha=244)
    layer = Image.alpha_composite(layer, r1)
    d = ImageDraw.Draw(layer)
    # spired demon keeps: tall narrow towers with thorn-like spires
    def spired_keep(x, base, h, w, dx, tiers, body_c, roof_c, edge_c, alpha=242):
        cx = x + dx
        y = base
        for t in range(tiers):
            ww = w * (0.82 ** t)
            hh = h * 0.20
            rect(d, cx - ww / 2, y - hh, cx + ww / 2, y, col(hx(body_c), alpha))
            # roof spike
            poly(d, [(cx - ww / 2 - 5, y - hh + 2), (cx - ww * 0.28, y - hh - 7), (cx, y - hh - 15), (cx + ww * 0.28, y - hh - 7), (cx + ww / 2 + 5, y - hh + 2)], col(hx(roof_c), alpha))
            line(d, (cx - ww / 2 - 5, y - hh + 2), (cx, y - hh - 15), col(hx(edge_c), alpha), 1)
            line(d, (cx, y - hh - 15), (cx + ww / 2 + 5, y - hh + 2), col(hx(edge_c), alpha), 1)
            if t == 1:
                rect(d, cx - 2, y - hh * 0.65, cx + 1, y - hh * 0.32, col("#ff6a5c", alpha))
            y -= hh + 9
        line(d, (cx, y), (cx, y - 12), col(hx(roof_c), alpha), 2)
        line(d, (cx - 4, y - 6), (cx + 4, y - 6), col(hx(roof_c), alpha), 2)

    wrap_x(lambda dx: spired_keep(128, 236, 66, 34, dx, 3, "#220a16", "#140610", "#8a2234"))
    wrap_x(lambda dx: spired_keep(430, 237, 92, 44, dx, 4, "#220a16", "#140610", "#96263a"))
    wrap_x(lambda dx: spired_keep(598, 236, 54, 28, dx, 3, "#220a16", "#140610", "#7a1e30"))
    # jagged distant thorn wall
    for x in (60, 255, 320, 540):
        wrap_x(lambda dx, x=x: poly(d, [(x - 22 + dx, 236), (x - 8 + dx, 216), (x + 2 + dx, 234), (x + 12 + dx, 214), (x + 24 + dx, 236)], col("#180812", 240)))
    smoke = cloud_field(xx, yy, [(120, 222, 140, 8), (380, 218, 140, 8), (590, 224, 100, 7)], 0.3, seed=45)
    layer = layer_alpha_field(layer, smoke, "#34101e", 0.45, steps=5, dither=0.8)
    mist = np.exp(-((yy - 243.0 - 4.0 * np.sin(xx / 45.0 + 0.3)) / 9.0) ** 2)
    layer = layer_alpha_field(layer, mist, "#b03048", 0.24, steps=5, dither=0.8)
    return layer


# ---------------------------------------------------------------------------
# Mid layers (tileable landmarks, dark / low contrast so gameplay stays readable)
# ---------------------------------------------------------------------------


def _bamboo_stalk(d, x, top, base, w, col_main, col_hi, col_node, dx, alpha=255):
    cx = x + dx
    rect(d, cx, top, cx + w - 1, base, col(col_main, alpha))
    rect(d, cx + w - 2, top + 2, cx + w - 1, base, col(col_hi, alpha))
    rect(d, cx, top, cx + 1, base, col(shade(col_main, -0.2), alpha))
    y = top + 10
    while y < base:
        rect(d, cx - 1, y, cx + w, y + 1, col(col_node, alpha))
        dot(d, cx + 1, y - 1, col(col_hi, alpha), max(1, w - 4))
        y += 20 + (int(x) % 7)


def _bamboo_leaf_cluster(d, rng, x, y, n, col_main, col_hi, dx, size=9, alpha=240):
    cx = x + dx
    cy = y
    for k in range(n):
        ang = rng.uniform(-160, -20) * (1 if rng.random() < 0.75 else 0.3) + rng.uniform(-25, 25)
        ln = size * rng.uniform(0.75, 1.25)
        a = math.radians(ang)
        tip = (cx + math.cos(a) * ln, cy + math.sin(a) * ln)
        nx, ny = -math.sin(a) * ln * 0.17, math.cos(a) * ln * 0.17
        mid = (cx + math.cos(a) * ln * 0.45, cy + math.sin(a) * ln * 0.45)
        c = col_main if k % 3 else col_hi
        poly(d, [(cx, cy), (mid[0] + nx, mid[1] + ny), tip, (mid[0] - nx, mid[1] - ny)], col(c, alpha))
        if k == 0:
            line(d, (cx, cy), tip, col(col_hi, alpha), 1)


def _stone_lantern(d, x, base, dx, col_main, col_hi, glow_c=None, alpha=245, h=30):
    cx = x + dx
    y = base
    # base / post / platform / light box / roof / finial
    rect(d, cx - 7, y - 4, cx + 7, y, col(col_main, alpha))
    rect(d, cx - 3, y - 16, cx + 3, y - 4, col(col_main, alpha))
    line(d, (cx + 2, y - 15), (cx + 2, y - 5), col(col_hi, alpha), 1)
    rect(d, cx - 7, y - 19, cx + 7, y - 16, col(col_main, alpha))
    rect(d, cx - 5, y - 26, cx + 5, y - 19, col(col_main, alpha))
    if glow_c:
        rect(d, cx - 2, y - 25, cx + 2, y - 21, col(glow_c, alpha))
    else:
        rect(d, cx - 2, y - 25, cx + 2, y - 21, col("#0a1a1c", alpha))
    poly(d, [(cx - 10, y - 25), (cx - 5, y - 30), (cx + 5, y - 30), (cx + 10, y - 25), (cx + 7, y - 25), (cx - 7, y - 25)], col(col_main, alpha))
    line(d, (cx - 5, y - 30), (cx + 5, y - 30), col(col_hi, alpha), 1)
    dot(d, cx - 1, y - 33, col(col_main, alpha), 2)


def mid_bamboo():
    layer = Image.new("RGBA", (BW, BH), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rng = random.Random(71)
    # far lighter stalks
    for i in range(9):
        x = int(18 + i * 71 + rng.randint(-16, 16))
        w = rng.randint(3, 4)
        top = rng.randint(118, 168)
        wrap_x(lambda dx, x=x, w=w, top=top: _bamboo_stalk(d, x, top, 256, w, "#143b3c", "#1e5550", "#0d2a2c", dx, 205))
    # main bamboo stalks
    for i in range(22):
        x = int(10 + i * 29 + rng.randint(-9, 9))
        w = rng.choice((4, 5, 5, 6, 7))
        top = rng.randint(88, 148) if i % 3 else rng.randint(60, 96)
        main = rng.choice(("#0f2e30", "#123638", "#14403e", "#0d282b"))
        wrap_x(lambda dx, x=x, w=w, top=top, main=main: _bamboo_stalk(d, x, top, 257, w, main, "#235a56", "#092024", dx, 242))
    # leaf clusters — concentrated in the upper canopy and flanks, sparse in the low centre
    for i in range(26):
        x = rng.randint(0, BW - 1)
        y = rng.randint(64, 188)
        if 250 < x < 470 and 150 < y < 215:
            y -= 60
        n = rng.randint(3, 5)
        cm = rng.choice(("#0e3032", "#124044", "#16484a", "#0c2a2e"))
        wrap_x(lambda dx, x=x, y=y, n=n, cm=cm, i=i: _bamboo_leaf_cluster(d, random.Random(900 + i), x, y, n, cm, "#27705f", dx, 8, 235))
    # shrine torii on the left third
    wrap_x(lambda dx: draw_torii(d, 116, 256, 84, 88, "#0c2226", "#285654", dx=dx, alpha=246, pillar_w=7))
    wrap_x(lambda dx: draw_torii(d, 118, 256, 34, 52, "#0b1e22", "#1f4a48", dx=dx, alpha=238, pillar_w=3))
    # stone lanterns and low shrubs
    wrap_x(lambda dx: _stone_lantern(d, 376, 258, dx, "#0e282a", "#285a58", glow_c="#ffcf8a", alpha=244, h=30))
    wrap_x(lambda dx: _stone_lantern(d, 588, 258, dx, "#0e282a", "#285a58", glow_c="#ffcf8a", alpha=244, h=26))
    for (x, w) in ((30, 30), (198, 24), (322, 20), (448, 34), (540, 22), (630, 26)):
        wrap_x(lambda dx, x=x, w=w: ell(d, x + dx, 257, w, 9, col("#0c2528", 235)))
    # ground mist / depth band
    xx, yy = grid_xy()
    mist = np.exp(-((yy - 249.0 - 4.0 * np.sin(xx / 53.0 + 0.2)) / 10.0) ** 2)
    layer = layer_alpha_field(layer, mist, "#2f6c68", 0.30, steps=5, dither=0.8)
    # subtle dark fade below the horizon line so the floor transition is quiet
    fade = np.clip((yy - 250.0) / 8.0, 0.0, 1.0)
    layer = layer_alpha_field(layer, fade, "#0c2022", 0.85, steps=3, dither=0.5)
    return layer


def mid_castle():
    layer = Image.new("RGBA", (BW, BH), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rng = random.Random(72)
    # stone rampart wall (periodic bricks)
    wall_top = 220
    # crenellations (merlons)
    for x in range(0, BW, 32):
        rect(d, x + 3, wall_top - 10, x + 21, wall_top, col("#2a1418", 245))
        rect(d, x + 3, wall_top - 10, x + 21, wall_top - 9, col("#4a2224", 245))
        rect(d, x + 3, wall_top - 10, x + 4, wall_top, col("#1b0d10", 245))
        rect(d, x + 21, wall_top - 10, x + 24, wall_top, col("#1a0b10", 245))
    for row in range(4):
        y0 = wall_top + row * 9
        rect(d, 0, y0, BW - 1, y0 + 8, col("#2c1519", 245))
        off = 12 if row % 2 else 0
        for x in range(-off, BW, 24):
            for xx_ in (x, x + BW):
                rect(d, xx_ + 1, y0 + 1, xx_ + 22, y0 + 7, col(rng.choice(("#2e161a", "#2a1317", "#31191c")), 245))
                line(d, (xx_ + 1, y0 + 1), (xx_ + 22, y0 + 1), col("#4a2224", 235), 1)
                line(d, (xx_, y0), (xx_, y0 + 8), col("#180a0e", 245), 1)
                line(d, (xx_, y0 + 8), (xx_ + 24, y0 + 8), col("#180a0e", 245), 1)
                if rng.random() < 0.3:
                    line(d, (xx_ + 18, y0 + 2), (xx_ + 20, y0 + 6), col("#1c0d11", 230), 1)
    rect(d, 0, wall_top - 1, BW - 1, wall_top, col("#4a2224", 240))
    # gate shadow (dark arch) left of the tower
    rect(d, 268, 226, 312, 258, col("#1a0c10", 248))
    poly(d, [(268, 226), (278, 213), (302, 213), (312, 226)], col("#150a0d", 248))
    # castle keep
    wrap_x(lambda dx: draw_pagoda(d, 498, 230, 4, 82, 24, 126, 11, "#2e151a", "#1b0c11", "#74302a", win_c="#ffb04a", dx=dx, alpha=247, spire=True))
    # banners on poles
    for x, h in ((82, 48), (226, 42), (604, 46)):
        def banner(dx, x=x, h=h):
            cx = x + dx
            line(d, (cx, 258 - h - 8), (cx, 258), col("#160a0d", 245), 3)
            line(d, (cx + 2, 258 - h - 8), (cx + 2, 258), col("#3a1a20", 235), 1)
            pts = [(cx + 3, 258 - h), (cx + 17, 258 - h + 2), (cx + 22, 258 - h + 8), (cx + 15, 258 - h + 30), (cx + 9, 258 - h + 24), (cx + 3, 258 - h + 34)]
            poly(d, pts, col("#5c1a22", 245))
            poly(d, [(cx + 3, 258 - h), (cx + 9, 258 - h + 1), (cx + 9, 258 - h + 26), (cx + 3, 258 - h + 34)], col("#43141c", 245))
            line(d, (cx + 3, 258 - h), (cx + 18, 258 - h + 2), col("#8a2a2c", 240), 1)
            # ember mon
            ell(d, cx + 10, 258 - h + 13, 3.2, 4.2, col("#e8642e", 235))
            ell(d, cx + 10, 258 - h + 13, 1.6, 2.2, col("#ffcf6a", 235))
        wrap_x(banner)
    # burning braziers
    for x, by in ((180, 214), (420, 214), (566, 200)):
        def brazier(dx, x=x, by=by):
            cx = x + dx
            poly(d, [(cx - 9, by), (cx + 9, by), (cx + 6, by + 8), (cx - 6, by + 8)], col("#1a0d10", 246))
            line(d, (cx - 8, by), (cx + 8, by), col("#5a2a24", 240), 1)
            line(d, (cx - 5, by + 8), (cx - 7, by + 16), col("#1a0d10", 246), 2)
            line(d, (cx + 5, by + 8), (cx + 7, by + 16), col("#1a0d10", 246), 2)
            _flame(d, cx, by - 2, 10, 18, ["#ff6a2e", "#ffb04a", "#ffe98a"], 240)
            _flame(d, cx - 7, by - 1, 6, 11, ["#e8542c", "#ff9a3c"], 230)
            _flame(d, cx + 6, by - 1, 5, 9, ["#e8542c", "#ff9a3c"], 230)
        wrap_x(brazier)
    # warm glow fields near braziers
    xx, yy = grid_xy()
    gf = np.zeros_like(xx)
    for gx, gy in ((180, 204), (420, 204), (566, 192)):
        gf = np.maximum(gf, radial_field(xx, yy, gx, gy, 34, 2.0))
    layer = layer_alpha_field(layer, gf, "#ff9a4c", 0.22, steps=5, dither=0.8)
    # low smoke/fog near the ground
    mist = np.exp(-((yy - 250.0 - 4.0 * np.sin(xx / 49.0 + 0.6)) / 9.0) ** 2)
    layer = layer_alpha_field(layer, mist, "#7a2e28", 0.26, steps=5, dither=0.8)
    fade = np.clip((yy - 252.0) / 6.0, 0.0, 1.0)
    layer = layer_alpha_field(layer, fade, "#180b0e", 0.85, steps=3, dither=0.5)
    return layer


def mid_ice():
    layer = Image.new("RGBA", (BW, BH), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rng = random.Random(73)
    xx, yy = grid_xy()
    # far snow bank base
    yb = periodic_ridge(252, [(2, 5, 0.2, "sin"), (3, 4, 0.6, "sin"), (5, 2.5, 0.1, "sin")])
    bank = ridge_layer(yb, "#7fa8c8", "#3e6288", bottom=258, hi="#c8e4f6", hi_w=2.0, dither=0.5, levels=8, alpha=240)
    layer = Image.alpha_composite(layer, bank)
    d = ImageDraw.Draw(layer)
    # ice spires, clustered at the flanks with smaller ones mid
    clusters = [
        (52, 258, [(0, 112, 30, -4), (-24, 72, 20, -8), (24, 84, 22, 5), (-40, 44, 16, -10), (38, 52, 16, 6)]),
        (152, 258, [(0, 74, 22, 3), (-18, 50, 16, -4), (20, 46, 14, 6)]),
        (296, 258, [(0, 44, 16, -2), (16, 32, 12, 4)]),
        (414, 258, [(0, 56, 18, 3), (-16, 38, 13, -5)]),
        (522, 258, [(0, 92, 26, 4), (-22, 62, 18, -5), (24, 54, 17, 8), (-38, 36, 13, -8)]),
        (612, 258, [(0, 68, 22, -3), (-20, 48, 15, -6), (18, 40, 13, 6)]),
    ]
    for (bx, by, spires) in clusters:
        for (ox, h, w, lean) in spires:
            cols = ("#244868", "#3f6e96", "#6fa2c8", "#c0e2f6")
            wrap_x(lambda dx, ox=ox, h=h, w=w, lean=lean, bx=bx, by=by, cols=cols: draw_ice_spire(d, bx + ox, by + 2, h, w, dx, cols, lean, 242))
    # snow mounds in front of spire bases
    for (x, w, h) in ((50, 46, 10), (160, 30, 7), (300, 24, 6), (420, 26, 6), (560, 48, 11), (626, 24, 6)):
        wrap_x(lambda dx, x=x, w=w, h=h: (ell(d, x + dx, 256, w, h, col("#6f98bc", 242)), ell(d, x + dx - 4, 252, w * 0.7, h * 0.55, col("#b8d8ee", 238))))
    # dead pines
    for (x, h, seed) in ((224, 84, 5), (358, 64, 9), (474, 92, 13), (648, 70, 17)):
        wrap_x(lambda dx, x=x, h=h, seed=seed: draw_dead_tree(d, x, 256, h, dx, "#162e48", "#2f5478", seed, 246))
    # scattered snow flecks and drifting haze
    for _ in range(70):
        x, y = rng.randint(0, BW - 1), rng.randint(120, 244)
        dot(d, x, y, col(rng.choice(("#dff2ff", "#bfe0f6", "#ffffff")), rng.randint(70, 170)), 1 if rng.random() < 0.8 else 2)
    mist = np.exp(-((yy - 248.0 - 4.0 * np.sin(xx / 51.0)) / 9.0) ** 2)
    layer = layer_alpha_field(layer, mist, "#bcdcf2", 0.26, steps=5, dither=0.8)
    fade = np.clip((yy - 253.0) / 5.0, 0.0, 1.0)
    layer = layer_alpha_field(layer, fade, "#1e3854", 0.85, steps=3, dither=0.5)
    return layer


def mid_storm():
    layer = Image.new("RGBA", (BW, BH), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rng = random.Random(74)
    xx, yy = grid_xy()
    yb = periodic_ridge(254, [(1, 5, 0.3, "sin"), (3, 4, 0.1, "sin"), (6, 2, 0.5, "sin")])
    bank = ridge_layer(yb, "#1a2044", "#101430", bottom=258, hi="#2c3666", hi_w=1.4, dither=0.5, levels=7, alpha=242)
    layer = Image.alpha_composite(layer, bank)
    d = ImageDraw.Draw(layer)
    # great pagoda on the right
    wrap_x(lambda dx: draw_pagoda(d, 506, 256, 4, 62, 18, 100, 9, "#171d3e", "#0e1330", "#3f4c80", win_c="#ffe066", dx=dx, alpha=247, spire=True))
    # second smaller pagoda roof left-mid
    wrap_x(lambda dx: draw_pagoda(d, 60, 255, 2, 34, 12, 56, 6, "#171d3e", "#0e1330", "#3a4676", win_c="#c8b44a", dx=dx, alpha=244))
    # tall torii
    wrap_x(lambda dx: draw_torii(d, 286, 256, 92, 86, "#2a1e40", "#6a5a98", dx=dx, alpha=246, pillar_w=7))
    # lightning rods with glowing tips and crackles
    for x, top, h in ((178, 196, 58), (418, 188, 66), (614, 204, 50)):
        def rod(dx, x=x, top=top, h=h):
            cx = x + dx
            line(d, (cx, 256), (cx, top), col("#0f1432", 246), 3)
            line(d, (cx - 4, top + 12), (cx + 4, top + 12), col("#0f1432", 246), 2)
            line(d, (cx - 3, top + 26), (cx + 3, top + 26), col("#0f1432", 246), 2)
            # crackling arc at the tip
            pts = [(cx, top), (cx + 7, top - 8), (cx - 2, top - 15), (cx + 9, top - 24)]
            d.line(pts, fill=col("#ffe066", 240), width=2)
            d.line(pts, fill=col("#ffffff", 230), width=1)
            ell(d, cx, top, 3.2, 3.2, col("#ffe066", 250))
            ell(d, cx, top, 1.6, 1.6, col("#ffffff", 255))
        wrap_x(rod)
        gf = radial_field(xx, yy, x, top - 8, 38, 2.0)
        layer = layer_alpha_field(layer, gf, "#ffe066", 0.22, steps=5, dither=0.8)
    # low stone fence/roof silhouettes along base
    for x in (110, 348, 448, 590, 648):
        wrap_x(lambda dx, x=x: poly(d, [(x - 22 + dx, 256), (x - 12 + dx, 244), (x + 12 + dx, 244), (x + 22 + dx, 256)], col("#141a3a", 244)))
    # electric mist near base
    mist = np.exp(-((yy - 249.0 - 3.0 * np.sin(xx / 47.0 + 0.5)) / 8.0) ** 2)
    layer = layer_alpha_field(layer, mist, "#5c629a", 0.24, steps=5, dither=0.8)
    fade = np.clip((yy - 252.0) / 6.0, 0.0, 1.0)
    layer = layer_alpha_field(layer, fade, "#10142a", 0.85, steps=3, dither=0.5)
    return layer


def mid_citadel():
    layer = Image.new("RGBA", (BW, BH), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rng = random.Random(75)
    xx, yy = grid_xy()
    rngb = random.Random(750)
    wall_top = 222
    # battlements
    for x in range(0, BW, 32):
        rect(d, x + 4, wall_top - 12, x + 22, wall_top, col("#1c0b16", 247))
        poly(d, [(x + 7, wall_top - 12), (x + 13, wall_top - 21), (x + 19, wall_top - 12)], col("#160812", 247))
        rect(d, x + 4, wall_top - 12, x + 22, wall_top - 11, col("#5a1828", 245))
        rect(d, x + 22, wall_top - 12, x + 26, wall_top, col("#12070f", 247))
    # obsidian block wall with crimson seams
    for row in range(4):
        y0 = wall_top + row * 9
        rect(d, 0, y0, BW - 1, y0 + 8, col("#21101c", 247))
        off = 16 if row % 2 else 0
        for x in range(-off, BW, 32):
            for xx_ in (x, x + BW):
                rect(d, xx_ + 1, y0 + 1, xx_ + 30, y0 + 7, col(rngb.choice(("#1e0d18", "#24111d", "#1a0b15")), 247))
                line(d, (xx_ + 1, y0 + 1), (xx_ + 30, y0 + 1), col("#4a1728", 235), 1)
                line(d, (xx_, y0), (xx_, y0 + 8), col("#10060d", 247), 1)
                line(d, (xx_, y0 + 8), (xx_ + 32, y0 + 8), col("#10060d", 247), 1)
                if rngb.random() < 0.35:
                    line(d, (xx_ + 12, y0 + 2), (xx_ + 16, y0 + 4), (xx_ + 14, y0 + 7), col(rngb.choice(("#a04cff", "#ff4d6d")), 155), 1)
    rect(d, 0, wall_top - 1, BW - 1, wall_top, col("#5a1828", 240))
    # giant crimson pillars
    for x in (96, 548):
        def pillar(dx, x=x):
            cx = x + dx
            rect(d, cx - 8, 150, cx + 8, 256, col("#5a1424", 248))
            rect(d, cx - 8, 150, cx - 4, 256, col("#380c18", 248))
            rect(d, cx + 5, 150, cx + 8, 256, col("#9a2438", 245))
            rect(d, cx - 10, 146, cx + 10, 154, col("#c9a45c", 246))
            rect(d, cx - 10, 154, cx + 10, 157, col("#7a5a2c", 246))
            rect(d, cx - 10, 250, cx + 10, 258, col("#7a5a2c", 246))
            for yy_ in (176, 204, 232):
                rect(d, cx - 10, yy_, cx + 10, yy_ + 3, col("#7a5a2c", 246))
                dot(d, cx - 2, yy_ + 4, col("#ff4d6d", 210), 2)
            line(d, (cx - 1, 160), (cx - 1, 198), col("#c8384e", 220), 1)
            line(d, (cx - 3, 212), (cx - 1, 238), col("#8a1e30", 230), 1)
        wrap_x(pillar)
    # skull banners
    for x in (212, 378, 636):
        def sbanner(dx, x=x):
            cx = x + dx
            line(d, (cx, 166), (cx, 258), col("#12070f", 246), 3)
            line(d, (cx + 2, 166), (cx + 2, 258), col("#3a1a2a", 235), 1)
            line(d, (cx - 14, 172), (cx + 16, 172), col("#12070f", 246), 3)
            pts = [(cx + 3, 174), (cx + 22, 176), (cx + 25, 204), (cx + 18, 226), (cx + 12, 214), (cx + 5, 234), (cx + 3, 214)]
            poly(d, pts, col("#5e1424", 246))
            poly(d, [(cx + 3, 174), (cx + 10, 175), (cx + 10, 214), (cx + 5, 234), (cx + 3, 214)], col("#3c0c1a", 246))
            line(d, (cx + 3, 174), (cx + 22, 176), col("#a02a40", 240), 1)
            # skull emblem
            scx, scy = cx + 12, 198
            ell(d, scx, scy - 1, 5.2, 4.8, col("#d8cdb8", 245))
            rect(d, scx - 3, scy + 2, scx + 3, scy + 6, col("#d8cdb8", 245))
            dot(d, scx - 3, scy - 1, "#160810", 2)
            dot(d, scx + 1, scy - 1, "#160810", 2)
            dot(d, scx - 3, scy - 1, "#c04cff", 1)
            dot(d, scx + 1, scy - 1, "#c04cff", 1)
            line(d, (scx - 1, scy + 4), (scx - 1, scy + 6), "#160810", 1)
            line(d, (scx + 1, scy + 4), (scx + 1, scy + 6), "#160810", 1)
        wrap_x(sbanner)
    # pikes with impaled skulls
    for x, bx in ((160, 192), (464, 436), (664, 28)):
        def pike(dx, x=x, bx=bx):
            cx, tx = x + dx, bx + dx
            line(d, (cx, 258), (tx, 186), col("#140912", 246), 3)
            line(d, (cx + 2, 258), (tx + 2, 188), col("#3c1a2c", 230), 1)
            ell(d, tx - 1, 186, 5.0, 5.2, col("#cfc4b0", 245))
            rect(d, tx - 4, 189, tx + 2, 194, col("#cfc4b0", 245))
            dot(d, tx - 3, 185, "#160810", 2)
            dot(d, tx + 1, 185, "#160810", 2)
            dot(d, tx - 2, 186, "#ff4d6d", 1)
            dot(d, tx + 2, 186, "#ff4d6d", 1)
        wrap_x(pike)
    # crimson haze and embers
    gf = np.zeros_like(xx)
    for gx, gy in ((96, 248), (548, 248), (378, 232)):
        gf = np.maximum(gf, radial_field(xx, yy, gx, gy, 44, 2.0))
    layer = layer_alpha_field(layer, gf, "#c43a58", 0.18, steps=5, dither=0.8)
    for _ in range(26):
        x, y = rng.randint(0, BW - 1), rng.randint(170, 250)
        dot(d, x, y, col(rng.choice(("#ff6a7a", "#c04cff", "#ffb090")), rng.randint(120, 220)), 1 if rng.random() < 0.75 else 2)
    mist = np.exp(-((yy - 250.0 - 4.0 * np.sin(xx / 49.0 + 0.9)) / 8.0) ** 2)
    layer = layer_alpha_field(layer, mist, "#7a1c36", 0.24, steps=5, dither=0.8)
    fade = np.clip((yy - 252.0) / 6.0, 0.0, 1.0)
    layer = layer_alpha_field(layer, fade, "#100610", 0.85, steps=3, dither=0.5)
    return layer


# ---------------------------------------------------------------------------
# Near layers (sparse, translucent foreground framing)
# ---------------------------------------------------------------------------


def _grass_tuft(d, x, base, h, w, rng, cols, dx, alpha=220, blades=6):
    for k in range(blades):
        bx = x + rng.uniform(-w, w) + dx
        bh = h * rng.uniform(0.55, 1.05)
        lean_ = rng.uniform(-w * 0.55, w * 0.55)
        tip = (bx + lean_, base - bh)
        nx, ny = rng.uniform(1.2, 2.6) * (1 if lean_ > 0 else -1), 0
        c = hx(cols[k % len(cols)])
        poly(d, [(bx - 2.0, base), (tip[0], tip[1]), (bx + 2.0, base)], col(c, alpha))
        line(d, (bx, base), tip, col(shade(c, 0.25), alpha), 1)


def near_bamboo():
    layer = Image.new("RGBA", (BW, BH), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rng = random.Random(81)
    # hanging leaf sprays at the top corners
    for (x, y, sgn, seed) in ((34, 6, 1, 1), (618, 4, -1, 2), (308, 2, 1, 3)):
        r2 = random.Random(seed)
        for k in range(5):
            bx = x + r2.randint(-10, 26) * sgn
            by = y + r2.randint(0, 12)
            _bamboo_leaf_cluster(d, r2, bx, by, 4, "#07181b", "#103034", 0, 17, 235)
            line(d, (bx, 0), (bx, by), col("#07181b", 225), 2)
    # bottom grass tufts (sparse clusters, leaving mid-bottom clear)
    for (x, w, h, n) in ((46, 34, 36, 12), (284, 26, 26, 8), (486, 30, 30, 9), (616, 28, 34, 10)):
        r2 = random.Random(x)
        for k in range(n):
            _grass_tuft(d, x + r2.randint(-w, w), 360, h * r2.uniform(0.7, 1.1), 9, r2, ["#081b1d", "#0c2528", "#103034"], 0, 225, 5)
    # dark foreground rocks at the lower corners
    for (x, y, rx, ry) in ((24, 348, 54, 26), (622, 350, 48, 24)):
        wrap_x(lambda dx, x=x, y=y, rx=rx, ry=ry: (ell(d, x + dx, y, rx, ry, col("#07181b", 238)),
                                                    ell(d, x + dx - 8, y - 6, rx * 0.66, ry * 0.55, col("#0e2a2c", 228)),
                                                    ell(d, x + dx - 14, y - 11, rx * 0.36, ry * 0.28, col("#1c4442", 200))))
        # reeds beside the rocks
        r2 = random.Random(int(x))
        for k in range(8):
            _grass_tuft(d, x + r2.randint(-46, 46), 360, r2.uniform(26, 46), 8, r2, ["#081b1d", "#0e2b2c"], 0, 228, 4)
    return layer


def near_castle():
    layer = Image.new("RGBA", (BW, BH), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rng = random.Random(82)
    # broken fence posts at the far left and right edges
    for (x, base, h, lean_) in ((16, 360, 72, 4), (44, 360, 54, -6), (600, 360, 62, -5), (628, 360, 76, 3)):
        def post(dx, x=x, base=base, h=h, lean_=lean_):
            cx = x + dx
            poly(d, [(cx - 5, base), (cx - 4 + lean_, base - h), (cx + 4 + lean_, base - h), (cx + 6, base)], col("#160b0e", 235))
            line(d, (cx + 3 + lean_ * 0.8, base - h + 2), (cx + 4, base - 4), col("#3a1a18", 220), 1)
            line(d, (cx - 22, base - h * 0.62), (cx + 20, base - h * 0.66), col("#140a0d", 230), 4)
            line(d, (cx - 20, base - h * 0.62 + 1), (cx + 16, base - h * 0.65 + 1), col("#4a201a", 190), 1)
        wrap_x(post)
    # tattered red cloth strips on the outer posts
    for (x, y, w_, h_) in ((10, 296, 16, 44), (594, 300, 15, 40)):
        def strip(dx, x=x, y=y, w_=w_, h_=h_):
            cx = x + dx
            poly(d, [(cx, y), (cx + w_, y + 3), (cx + w_ - 3, y + h_ * 0.6), (cx + w_ - 7, y + h_), (cx + 2, y + h_ * 0.7)], col("#5a1820", 225))
            line(d, (cx, y), (cx + w_, y + 3), col("#8a2a2c", 220), 1)
        wrap_x(strip)
    # grass tufts along the bottom, sparse
    for x in (110, 236, 372, 510, 566):
        r2 = random.Random(x)
        for k in range(6):
            _grass_tuft(d, x + r2.randint(-20, 20), 360, r2.uniform(16, 30), 7, r2, ["#160c0e", "#22110f", "#2e1813"], 0, 215, 4)
    # dark foreground rocks
    for (x, y, rx, ry) in ((72, 352, 38, 20), (556, 353, 42, 18)):
        ell(d, x, y, rx, ry, col("#150b0d", 232))
        ell(d, x - 6, y - 5, rx * 0.62, ry * 0.55, col("#241214", 220))
        line(d, (x - rx * 0.5, y - ry * 0.55), (x, y - ry * 0.85), col("#5a281e", 190), 1)
    # rising embers
    for _ in range(26):
        x, y = rng.randint(0, BW - 1), rng.randint(282, 358)
        c = rng.choice(("#ff9a3c", "#ffcf6a", "#ff6a2e"))
        dot(d, x, y, col(c, rng.randint(120, 220)), 1 if rng.random() < 0.75 else 2)
    return layer


def near_ice():
    layer = Image.new("RGBA", (BW, BH), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rng = random.Random(83)
    # foreground ice crystal clusters at the bottom corners
    for (bx, specs) in ((34, [(-18, 46, 20, -6), (6, 62, 22, 4), (28, 38, 16, 8)]),
                        (608, [(-24, 40, 18, -8), (0, 58, 22, -2), (22, 34, 16, 6)])):
        for (ox, h, w, lean) in specs:
            wrap_x(lambda dx, ox=ox, h=h, w=w, lean=lean, bx=bx: draw_ice_spire(d, bx + ox, 360, h, w, dx, ("#142a44", "#24486e", "#3f6e9a", "#a8d4f2"), lean, 226))
    # snowdrift humps along the bottom edge (low contrast, translucent)
    for (x, rx, ry) in ((110, 60, 14), (250, 48, 10), (410, 54, 11), (530, 44, 10)):
        def drift(dx, x=x, rx=rx, ry=ry):
            ell(d, x + dx, 362, rx, ry, col("#6f98bc", 190))
            ell(d, x + dx - 6, 356, rx * 0.74, ry * 0.62, col("#b8d8ee", 200))
            ell(d, x + dx - 12, 351, rx * 0.38, ry * 0.28, col("#e6f4fc", 190))
        wrap_x(drift)
    # sparse foreground snow motes
    for _ in range(34):
        x, y = rng.randint(0, BW - 1), rng.randint(286, 356)
        dot(d, x, y, col(rng.choice(("#ffffff", "#dff2ff", "#bfe0f6")), rng.randint(70, 160)), 1 if rng.random() < 0.8 else 2)
    return layer


def near_storm():
    layer = Image.new("RGBA", (BW, BH), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rng = random.Random(84)
    # stone lanterns at the edges with dim yellow light
    for (x, h) in ((62, 66), (592, 58)):
        wrap_x(lambda dx, x=x, h=h: _stone_lantern(d, x, 360, dx, "#0d1128", "#2a335c", glow_c="#ffe066", alpha=238, h=h))
    # grass tufts along the bottom
    for x in (150, 250, 378, 470, 520, 640):
        r2 = random.Random(x)
        for k in range(6):
            _grass_tuft(d, x + r2.randint(-18, 18), 360, r2.uniform(16, 30), 7, r2, ["#0c1026", "#131a36", "#1b2444"], 0, 210, 4)
    # dark rock silhouettes
    for (x, rx, ry) in ((132, 29, 14), (486, 35, 15)):
        ell(d, x, 360, rx, ry, col("#0c1026", 228))
        ell(d, x - 5, 356, rx * 0.6, ry * 0.5, col("#1a2244", 210))
    # faint diagonal rain streaks only in the near layer's edges/bottom
    for _ in range(24):
        x = rng.choice((rng.randint(0, 150), rng.randint(490, 640)))
        y = rng.randint(280, 352)
        ln = rng.randint(8, 15)
        d.line((x, y, x - int(ln * 0.45), y + ln), fill=col("#a8b8e0", rng.randint(30, 62)), width=1)
    # tiny puddle glints
    for (x, y, w_) in ((96, 348, 12), (544, 344, 14), (308, 354, 9)):
        line(d, (x - w_, y), (x + w_, y), col("#ffe066", 70), 1)
        line(d, (x - w_ // 2, y + 2), (x + w_ // 2, y + 2), col("#9aa8d8", 55), 1)
    return layer


def near_citadel():
    layer = Image.new("RGBA", (BW, BH), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rng = random.Random(85)
    # jagged foreground spikes / ruined pillars at bottom corners
    for (x, h, w_) in ((20, 58, 26), (52, 34, 18), (610, 52, 24), (632, 66, 22)):
        wrap_x(lambda dx, x=x, h=h, w_=w_: (poly(d, [(x - w_ / 2 + dx, 360), (x - w_ * 0.2 + dx, 360 - h * 0.72), (x + dx, 360 - h), (x + w_ * 0.26 + dx, 360 - h * 0.6), (x + w_ / 2 + dx, 360)], col("#0f0710", 232)),
                                            line(d, (x + dx, 360 - h), (x + w_ * 0.22 + dx, 360 - h * 0.55), col("#6a1a2e", 170), 1)))
    # tattered red banner hanging at the right
    def banner():
        x = 584
        line(d, (x, 248), (x, 360), col("#0d0610", 236), 4)
        line(d, (x - 16, 256), (x + 22, 252), col("#0d0610", 236), 4)
        pts = [(x + 2, 258), (x + 26, 260), (x + 30, 300), (x + 22, 338), (x + 14, 318), (x + 6, 344), (x + 2, 310)]
        poly(d, pts, col("#5a1224", 226))
        poly(d, [(x + 2, 258), (x + 10, 259), (x + 10, 312), (x + 6, 344), (x + 2, 310)], col("#3a0c18", 226))
        line(d, (x + 2, 258), (x + 26, 260), col("#9a2a40", 220), 1)
        ell(d, x + 14, 288, 5.5, 5.0, col("#d8cdb8", 235))
        rect(d, x + 11, 291, x + 17, 296, col("#d8cdb8", 235))
        dot(d, x + 11, 287, "#140810", 2)
        dot(d, x + 16, 287, "#140810", 2)
        dot(d, x + 11, 287, "#c04cff", 1)
        dot(d, x + 16, 287, "#c04cff", 1)
    wrap_x(lambda dx: None)
    banner()
    # bone piles at bottom-left
    for (bx, by) in ((28, 352), (80, 356), (116, 354)):
        ell(d, bx, by, 17, 7, col("#a89a90", 220))
        ell(d, bx - 4, by - 3, 8, 6, col("#d8cdb8", 225))
        ell(d, bx + 8, by - 2, 9, 5, col("#b8aa9c", 215))
        dot(d, bx - 6, by - 4, "#160810", 2)
        dot(d, bx - 2, by - 4, "#160810", 2)
    # scattered small bones
    for (x, y, ln, ang) in ((64, 340, 10, 20), (98, 342, 8, -15), (146, 352, 9, 8)):
        a = math.radians(ang)
        line(d, (x, y), (x + math.cos(a) * ln, y + math.sin(a) * ln), col("#b8aa9c", 200), 2)
        dot(d, x - 1, y - 1, col("#d8cdb8", 210), 2)
        dot(d, x + math.cos(a) * ln - 1, y + math.sin(a) * ln - 1, col("#d8cdb8", 210), 2)
    # grass tufts (withered)
    for x in (160, 286, 402, 500):
        r2 = random.Random(x)
        for k in range(4):
            _grass_tuft(d, x + r2.randint(-14, 14), 360, r2.uniform(12, 22), 6, r2, ["#140a12", "#22101c"], 0, 210, 4)
    # floating violet/crimson motes
    for _ in range(22):
        x, y = rng.randint(0, BW - 1), rng.randint(280, 352)
        c = rng.choice(("#ff6a7a", "#c04cff", "#ffb090", "#ff4d6d"))
        dot(d, x, y, col(c, rng.randint(110, 210)), 1 if rng.random() < 0.75 else 2)
    return layer


# ---------------------------------------------------------------------------
# Floor tiles (64x64, tileable horizontally; top surface at y=0)
# ---------------------------------------------------------------------------

FLOOR_PAL = {
    "bamboo": dict(edge="#b4d090", edge2="#7fae72", band="#4c7358", band2="#3a5a46", body="#22352c", light="#345442",
                   mid="#2b4739", dark="#182a22", deep="#12201a", seam="#13231c", hi="#587a62", accent="#6f9a6a",
                   crack="#0e1a15", style="rock"),
    "castle": dict(edge="#f0a868", edge2="#d0784c", band="#8f4a3a", band2="#6a3630", body="#3a2320", light="#4f302b",
                   mid="#432a25", dark="#261515", deep="#1a0f0f", seam="#170c0c", hi="#7a4a40", accent="#ff8a3c",
                   crack="#120909", style="flag"),
    "ice": dict(edge="#f6fcff", edge2="#dff2ff", band="#b4d8f2", band2="#7faed8", body="#263a52", light="#35567a",
                mid="#2d4868", dark="#1b2c44", deep="#132236", seam="#1a2e46", hi="#7aa8cc", accent="#cfeafc",
                crack="#c4e6fa", style="ice"),
    "storm": dict(edge="#d0d0e4", edge2="#a0a0c0", band="#6c6c90", band2="#4c4c70", body="#2a2a40", light="#36364e",
                  mid="#30304a", dark="#1b1b30", deep="#121226", seam="#101020", hi="#55557a", accent="#8fa8ff",
                  crack="#0e0e1e", style="plank"),
    "citadel": dict(edge="#e88a9c", edge2="#b85a70", band="#7a3448", band2="#4e2234", body="#2c1622", light="#3d2031",
                    mid="#341b29", dark="#1b0d17", deep="#12080f", seam="#12080f", hi="#5e2c42", accent="#ff4d6d",
                    crack="#0d050c", style="flag"),
}


def build_floor(theme):
    pal = FLOOR_PAL[theme]
    rng = random.Random({"bamboo": 201, "castle": 202, "ice": 203, "storm": 204, "citadel": 205}[theme])
    img = Image.new("RGBA", (64, 64), col(pal["body"], 255))
    d = ImageDraw.Draw(img)
    style = pal["style"]
    # vertical body gradient (top = mid, bottom = deep), banded + dithered
    yy, xx = np.mgrid[0:64, 0:64].astype(np.float32)
    t = np.clip((yy - 5.0) / 59.0, 0.0, 1.0)
    c_top = np.array(hx(pal["mid"]), dtype=np.float32)
    c_bot = np.array(hx(pal["deep"]), dtype=np.float32)
    levels = 9
    tq = np.clip(np.round(t * (levels - 1) + bayer_tiled(64, 64) * 0.75), 0, levels - 1) / (levels - 1)
    arr = np.zeros((64, 64, 4), dtype=np.uint8)
    arr[..., :3] = np.clip(c_top[None, None, :] * (1 - tq[..., None]) + c_bot[None, None, :] * tq[..., None], 0, 255).astype(np.uint8)
    arr[..., 3] = 255
    img = Image.fromarray(arr, "RGBA")
    d = ImageDraw.Draw(img)

    def W(fn):
        for off in (-64, 0, 64):
            fn(off)

    if style == "rock":
        # packed dark earth with rounded mossy stones
        stones = [(12, 17, 11, 7), (34, 14, 9, 6), (54, 20, 10, 7), (24, 33, 12, 8), (47, 36, 10, 7), (8, 45, 9, 7),
                  (36, 50, 12, 8), (58, 52, 8, 6), (20, 55, 8, 5)]
        for (sx, sy, rx, ry) in stones:
            W(lambda dx, sx=sx, sy=sy, rx=rx, ry=ry: (
                ell(d, sx + dx, sy, rx, ry, col(pal["mid"], 255)),
                ell(d, sx + dx - 1.5, sy - 1.5, rx - 2.5, ry - 2.2, col(pal["light"], 255)),
                ell(d, sx + dx - 3.0, sy - 2.8, rx * 0.42, ry * 0.34, col(pal["hi"], 220)),
                d.arc((int(sx + dx - rx), int(sy - ry), int(sx + dx + rx), int(sy + ry)), 20, 150, fill=col(pal["seam"], 255), width=1),
            ))
        # moss patches
        for _ in range(24):
            x, y = rng.randint(0, 63), rng.randint(9, 58)
            w_, h_ = rng.randint(2, 5), rng.randint(1, 3)
            W(lambda dx, x=x, y=y, w_=w_, h_=h_: ell(d, x + dx, y, w_, h_, col(pal["accent"] if rng.random() < 0.4 else pal["band"], 190)))
        # roots / hairline cracks
        for (x, y) in ((5, 24), (30, 42), (50, 10), (42, 56)):
            W(lambda dx, x=x, y=y: d.line([(x + dx, y), (x + 3 + dx, y + 4), (x + 2 + dx, y + 8), (x + 6 + dx, y + 11)], fill=col(pal["crack"], 255), width=1))
    elif style == "flag":
        # large dark flagstones 32x16, offset rows
        brick_h = 16
        for row in range(4):
            y0 = 6 + row * brick_h
            off = 16 if row % 2 else 0
            for x in range(-off, 64, 32):
                fillc = pal["light"] if (row + (x // 32)) % 3 == 0 else pal["body"] if (row + (x // 32)) % 3 == 1 else pal["mid"]
                W(lambda dx, x=x, y0=y0, fillc=fillc: (
                    rect(d, x + dx + 1, y0 + 1, x + dx + 30, y0 + brick_h - 2, col(fillc, 255)),
                    line(d, (x + dx + 1, y0 + 1), (x + dx + 30, y0 + 1), col(pal["hi"], 235), 1),
                    line(d, (x + dx + 1, y0 + 1), (x + dx + 1, y0 + brick_h - 2), col(pal["seam"], 255), 1),
                    line(d, (x + dx, y0 + brick_h - 1), (x + dx + 32, y0 + brick_h - 1), col(pal["seam"], 255), 2),
                    d.line([(x + dx + 24, y0 + 4), (x + dx + 20, y0 + 8), (x + dx + 23, y0 + 11)], fill=col(pal["band"], 255), width=1),
                ))
        # glowing cracks / embers in the seams
        if theme == "castle":
            glow_c = "#ff8a3c"
        else:
            glow_c = "#ff4d6d" if rng.random() < 0.5 else "#a04cff"
        for (x, y, pts) in ((10, 14, [(0, 0), (4, 3), (2, 6), (7, 9)]), (42, 30, [(0, 0), (5, 2), (3, 6), (8, 8)]),
                            (22, 47, [(0, 0), (4, 2), (6, 6), (3, 9)]), (56, 54, [(0, 0), (-4, 3), (-2, 7)])):
            W(lambda dx, x=x, y=y, pts=pts: [
                d.line([(x + dx + px, y + py) for px, py in pts], fill=col(pal["seam"], 255), width=1)])
            if (x + y) % 3 != 0:
                W(lambda dx, x=x, y=y, pts=pts: d.line([(x + dx + pts[1][0], y + pts[1][1]), (x + dx + pts[2][0], y + pts[2][1])], fill=col(glow_c, 210), width=1))
        # small rubble specks
        for _ in range(14):
            x, y = rng.randint(0, 63), rng.randint(12, 58)
            dot(d, x, y, col(pal["hi"], 200), 1)
    elif style == "ice":
        # faceted ice slabs with cracks and snow dusting
        facets = [((4, 9), (26, 7), (34, 22), (12, 26)), ((36, 10), (60, 8), (56, 26), (38, 24)),
                  ((0, 30), (22, 28), (30, 44), (8, 48)), ((26, 32), (52, 30), (60, 46), (32, 50)),
                  ((6, 52), (34, 52), (30, 63), (2, 63)), ((38, 54), (62, 52), (60, 63), (40, 63))]
        for k, pts in enumerate(facets):
            c = pal["light"] if k % 2 == 0 else pal["mid"]
            W(lambda dx, pts=pts, c=c: poly(d, [(x + dx, y) for x, y in pts], col(c, 255)))
            W(lambda dx, pts=pts: line(d, (pts[0][0] + dx, pts[0][1]), (pts[1][0] + dx, pts[1][1]), col(pal["hi"], 220), 1))
            W(lambda dx, pts=pts: line(d, (pts[1][0] + dx, pts[1][1]), (pts[2][0] + dx, pts[2][1]), col(pal["dark"], 235), 1))
        # cracks
        for (x, y, pts) in ((18, 12, [(0, 0), (4, 4), (2, 8), (7, 12)]), (46, 18, [(0, 0), (-4, 5), (-1, 9)]),
                            (14, 38, [(0, 0), (5, 3), (7, 8), (11, 10)]), (42, 44, [(0, 0), (-5, 4), (-3, 9), (-7, 12)])):
            W(lambda dx, x=x, y=y, pts=pts: d.line([(x + dx + px, y + py) for px, py in pts], fill=col(pal["crack"], 230), width=1))
        # snow drifts along top body
        for _ in range(18):
            x, y = rng.randint(0, 63), rng.randint(8, 58)
            dot(d, x, y, col(pal["accent"], 170), 1 if rng.random() < 0.7 else 2)
    elif style == "plank":
        # wet dark timber planks
        plank_h = 12
        for row in range(6):
            y0 = 8 + row * plank_h
            c = pal["light"] if row % 3 == 0 else pal["body"] if row % 3 == 1 else pal["mid"]
            W(lambda dx, y0=y0, c=c: (
                rect(d, 0 + dx, y0, 63 + dx, y0 + plank_h - 2, col(c, 255)),
                line(d, (0 + dx, y0), (63 + dx, y0), col(pal["hi"], 190), 1),
                line(d, (0 + dx, y0 + plank_h - 1), (63 + dx, y0 + plank_h - 1), col(pal["seam"], 255), 1),
            ))
            # grain dashes
            for _ in range(5):
                gx = rng.randint(0, 60)
                gy = y0 + rng.randint(2, plank_h - 4)
                W(lambda dx, gx=gx, gy=gy: line(d, (gx + dx, gy), (gx + dx + rng.randint(3, 8), gy), col(pal["dark"], 210), 1))
            # nails at plank joints
            for nx in (8, 40):
                W(lambda dx, nx=nx, y0=y0: dot(d, nx + dx, y0 + 2, col(pal["hi"], 200), 1))
        # wet sheen puddles reflecting electric light
        for (x, y, rx, ry) in ((18, 22, 9, 2.2), (46, 38, 11, 2.4), (28, 56, 8, 2.0), (58, 12, 6, 1.6)):
            W(lambda dx, x=x, y=y, rx=rx, ry=ry: (
                ell(d, x + dx, y, rx, ry, col("#3a4a78", 230)),
                ell(d, x + dx - 1, y - 0.5, rx * 0.6, ry * 0.45, col(pal["accent"], 170)),
                dot(d, x + dx - 2, y - 1, col("#fff3a0", 210), 2),
            ))
        # splinter cracks
        for (x, y) in ((28, 26), (54, 50), (12, 62)):
            W(lambda dx, x=x, y=y: d.line([(x + dx, y), (x + 4 + dx, y + 3), (x + 2 + dx, y + 6)], fill=col(pal["crack"], 245), width=1))

    # --- top surface rows: crisp highlight edge, light band, shadow line ---
    for x in range(64):
        wave = 0
        if (x * 7 + 3) % 19 == 0:
            wave = 0
        # row 0-1 bright edge, with periodic chips showing the second tone
        chip = ((x * 5 + 1) % 23 in (0, 1, 2)) or ((x * 3 + 7) % 17 in (0, 1))
        d.point((x, 0), fill=col(pal["edge2"] if chip else pal["edge"], 255))
        d.point((x, 1), fill=col(pal["edge"] if (x * 11) % 7 in (0, 1) else pal["edge2"], 255))
        d.point((x, 2), fill=col(pal["band"] if (x * 13 + 2) % 5 else pal["edge2"], 255))
        d.point((x, 3), fill=col(pal["band2"] if (x * 7) % 3 else pal["band"], 255))
        d.point((x, 4), fill=col(pal["band2"] if x % 2 == 0 else pal["seam"], 255))
        d.point((x, 5), fill=col(pal["seam"], 255))
    # irregular bright highlights and small chips to make the top edge feel hand-placed
    for _ in range(18):
        x = rng.randint(0, 63)
        dot(d, x, 0, col(pal["edge"], 255), rng.choice((1, 2)))
        if rng.random() < 0.4:
            dot(d, x, 1, col(pal["edge"], 230), 1)
    # pixel-scale pits / specks in the body
    for _ in range(46):
        x, y = rng.randint(0, 63), rng.randint(8, 61)
        dot(d, x, y, col(pal["dark"], 200), 1)
        if rng.random() < 0.35:
            dot(d, x, y - 1, col(pal["hi"], 150), 1)
    # periodic green/colored moss or frost or ember hints along the very top edge
    if theme == "bamboo":
        for x in range(0, 64, 1):
            if (x * 7 + 2) % 11 in (0, 1, 2):
                dot(d, x, 1, col("#6f9a68", 220), 1)
                if (x * 3) % 5 == 0:
                    dot(d, x, 2, col("#3f6a4c", 210), 1)
    elif theme == "ice":
        for x in range(0, 64, 1):
            if (x * 5 + 1) % 9 in (0, 1):
                dot(d, x, 2, col("#ffffff", 240), 1)
                dot(d, x, 3, col("#e0f2ff", 210), 1) if x % 2 else None
    elif theme == "storm":
        for x in range(0, 64, 1):
            if (x * 5 + 3) % 13 in (0, 1):
                dot(d, x, 2, col("#8a8ab0", 230), 1)
    elif theme == "castle":
        for x in range(0, 64, 1):
            if (x * 7 + 5) % 17 in (0, 1):
                dot(d, x, 2, col("#ffcf8a", 220), 1)
    elif theme == "citadel":
        for x in range(0, 64, 1):
            if (x * 7 + 4) % 15 in (0, 1):
                dot(d, x, 2, col("#ff9ab0", 220), 1)
    return img


# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sprites-only", action="store_true")
    ap.add_argument("--bg-only", action="store_true")
    ap.add_argument("--only")
    ap.add_argument("--no-preview", action="store_true")
    args = ap.parse_args()
    t0 = time.time()
    if args.only:
        only_specs = [s for s in args.only.split(",") if s]
        old = dict(SPECS)
        SPECS.clear()
        for s in only_specs:
            if s in old:
                SPECS[s] = old[s]
        issues = write_sprites(only=None if len(only_specs) > 1 else args.only)
        for i in issues:
            print("ISSUE:", i)
        build_art_preview()
        print(f"generated {len(SPECS)} sheet(s) in {time.time() - t0:.1f}s")
        return
    if not args.bg_only:
        issues = write_sprites()
        for i in issues:
            print("ISSUE:", i)
        if not args.no_preview:
            build_art_preview()
        print(f"sprites done ({time.time() - t0:.1f}s)")
    if not args.sprites_only:
        print("backgrounds not implemented yet")
    print(f"total {time.time() - t0:.1f}s")


if __name__ == "__main__":
    main()
