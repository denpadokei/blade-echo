#!/usr/bin/env python3
"""Procedural audio generator for 刃響 — BLADE ECHO.

Synthesizes every music track and sound effect from scratch with numpy only.
All outputs are 22050 Hz, 16-bit PCM, mono WAV files under assets/audio/.

Run from the project root:
    python tools/generate_audio.py

The generator is deterministic: every random source uses a fixed seed derived
from the asset name, so re-running produces byte-identical WAV files.
"""
from __future__ import annotations

import math
import sys
import time
import wave
from pathlib import Path
from typing import Dict, Iterable, List, Optional, Sequence, Tuple

import numpy as np

# ---------------------------------------------------------------------------
# Global constants
# ---------------------------------------------------------------------------
SR = 22050
TWO_PI = 2.0 * math.pi
ROOT = Path(__file__).resolve().parent.parent
OUT_DIR = ROOT / "assets" / "audio"
REPORT_PATH = ROOT / "docs" / "audio_report.txt"
TARGET_PEAK_DB = -1.0
TARGET_PEAK_LIN = 10.0 ** (TARGET_PEAK_DB / 20.0)
SILENCE_DB = 1e-4  # -80 dB linear multiplier for tail gating


def midi_to_hz(midi: float) -> float:
    """Equal-tempered MIDI note number to frequency in Hz (A4 = 69 = 440 Hz)."""
    return 440.0 * 2.0 ** ((float(midi) - 69.0) / 12.0)


# Scales as semitone intervals from the root.
HIRAJOSHI = [0, 2, 3, 7, 8]          # D E F A Bb
IN_SCALE = [0, 1, 5, 7, 10]          # D Eb G A C
YO_SCALE = [0, 2, 5, 7, 9]           # D E G A B
MAJOR_PENTA = [0, 2, 4, 7, 9]        # G A B D E
MINOR_PENTA = [0, 3, 5, 7, 10]       # A C D E G / E G A B D
DORIAN = [0, 2, 3, 5, 7, 9, 10]      # E F# G A B C# D
PHRYGIAN = [0, 1, 3, 5, 7, 8, 10]    # D Eb F G A Bb C
HARMONIC_MINOR = [0, 2, 3, 5, 7, 8, 11]  # D E F G A Bb C#


def deg_midi(root_midi: int, scale: Sequence[int], degree: int) -> int:
    """Map an unbounded scale degree to a MIDI note (negative degrees wrap down)."""
    n = len(scale)
    return int(root_midi) + 12 * (degree // n) + scale[degree % n]


def deg_hz(root_midi: int, scale: Sequence[int], degree: int) -> float:
    return midi_to_hz(deg_midi(root_midi, scale, degree))


# ---------------------------------------------------------------------------
# Basic DSP helpers
# ---------------------------------------------------------------------------
def n_of(dur: float, sr: int = SR) -> int:
    return max(1, int(round(dur * sr)))


def tvec(n: int) -> np.ndarray:
    return np.arange(n, dtype=np.float64) / SR


def fft_band(x: np.ndarray, lo: Optional[float] = None, hi: Optional[float] = None, order: int = 2) -> np.ndarray:
    """Zero-phase Butterworth-magnitude band filter in the frequency domain."""
    x = np.asarray(x, dtype=np.float64)
    n = len(x)
    if n == 0:
        return x
    if n == 1:
        return x.copy()
    X = np.fft.rfft(x)
    f = np.fft.rfftfreq(n, 1.0 / SR)
    H = np.ones_like(f)
    if lo is not None and lo > 0.0:
        H *= 1.0 / np.sqrt(1.0 + (lo / np.maximum(f, 1e-6)) ** (2.0 * order))
        H[0] = 0.0
    if hi is not None and hi < SR * 0.5:
        H *= 1.0 / np.sqrt(1.0 + (f / max(hi, 1.0)) ** (2.0 * order))
    return np.fft.irfft(X * H, n)


def lowpass(x: np.ndarray, fc: float, order: int = 2) -> np.ndarray:
    return fft_band(x, None, fc, order)


def highpass(x: np.ndarray, fc: float, order: int = 2) -> np.ndarray:
    return fft_band(x, fc, None, order)


def soft_sat(x: np.ndarray, drive: float = 1.5) -> np.ndarray:
    """Symmetric tanh saturation (unity small-signal gain)."""
    if drive <= 0.0:
        return x
    return np.tanh(x * drive) / drive


def norm_peak(y: np.ndarray, peak: float = 1.0) -> np.ndarray:
    y = np.asarray(y, dtype=np.float64)
    m = float(np.max(np.abs(y))) if len(y) else 0.0
    if m < 1e-12:
        return y
    return y * (peak / m)


def fade_edges(x: np.ndarray, in_ms: float = 1.0, out_ms: float = 4.0) -> np.ndarray:
    y = np.array(x, dtype=np.float64, copy=True)
    n = len(y)
    ni = min(n // 2, max(1, int(round(in_ms * 0.001 * SR))))
    no = min(n // 2, max(1, int(round(out_ms * 0.001 * SR))))
    if ni > 0:
        y[:ni] *= 0.5 - 0.5 * np.cos(np.linspace(0.0, math.pi, ni))
    if no > 0:
        y[-no:] *= 0.5 + 0.5 * np.cos(np.linspace(0.0, math.pi, no))
    return y


def fade_tail(x: np.ndarray, out_ms: float = 8.0) -> np.ndarray:
    y = np.array(x, dtype=np.float64, copy=True)
    n = len(y)
    no = min(n, max(1, int(round(out_ms * 0.001 * SR))))
    y[-no:] *= 0.5 + 0.5 * np.cos(np.linspace(0.0, math.pi, no))
    return y


def add_at(dst: np.ndarray, src: np.ndarray, start_sec: float, gain: float = 1.0) -> None:
    """Mix src into dst starting at start_sec; clips anything beyond dst."""
    if len(src) == 0 or gain == 0.0:
        return
    start = int(round(start_sec * SR))
    n = len(dst)
    if start >= n:
        return
    if start < 0:
        src = src[-start:]
        start = 0
    end = min(n, start + len(src))
    if end > start:
        dst[start:end] += src[: end - start] * gain


def adsr(n: int, a: float, d: float, s: float, r: float) -> np.ndarray:
    """ADSR envelope with cosine attack and cosine release (starts/ends at 0)."""
    e = np.zeros(n, dtype=np.float64)
    if n <= 0:
        return e
    an = min(n, max(1, int(round(a * SR))))
    dn = max(1, int(round(d * SR)))
    rn = min(n, max(1, int(round(r * SR))))
    e[:an] = np.linspace(0.0, 1.0, an, endpoint=False)
    if an < n:
        seg_d = min(dn, n - an)
        k = np.linspace(0.0, 1.0, seg_d, endpoint=True)
        e[an : an + seg_d] = s + (1.0 - s) * np.exp(-4.5 * k) * (1.0 - k) ** 0.0
        if an + seg_d < n:
            e[an + seg_d :] = s
    # Release ramp overlays the last rn samples.
    tail_start = n - rn
    if tail_start < an:
        # Very short note: approximate with a raised-cosine window overall.
        e *= 0.5 - 0.5 * np.cos(np.linspace(0.0, math.pi, n))
        return e
    e[tail_start:] *= 0.5 + 0.5 * np.cos(np.linspace(0.0, math.pi, rn))
    return e


def perc_env(n: int, attack: float, decay: float) -> np.ndarray:
    t = tvec(n)
    return (1.0 - np.exp(-t / max(attack, 1e-5))) * np.exp(-t / max(decay, 1e-5))


# ---------------------------------------------------------------------------
# Oscillators (band-limited additive approximations)
# ---------------------------------------------------------------------------
def _phase(freq, n: int, phase0: float = 0.0) -> np.ndarray:
    if np.ndim(freq) == 0:
        return TWO_PI * float(freq) * np.arange(n, dtype=np.float64) / SR + phase0
    f = np.asarray(freq, dtype=np.float64)
    if len(f) != n:
        raise ValueError("frequency array length mismatch")
    return TWO_PI * np.cumsum(f) / SR + phase0


def _fmax(freq) -> float:
    if np.ndim(freq) == 0:
        return float(freq)
    return float(np.max(np.abs(freq)))


def osc_sine(freq, n: int, phase0: float = 0.0) -> np.ndarray:
    return np.sin(_phase(freq, n, phase0))


def osc_saw(freq, n: int, nh: int = 16, phase0: float = 0.0, detune_cents: float = 0.0) -> np.ndarray:
    f = freq * 2.0 ** (detune_cents / 1200.0) if detune_cents else freq
    nh_eff = max(1, min(nh, int(0.45 * SR / max(_fmax(f), 1e-6))))
    ph = _phase(f, n, phase0)
    y = np.zeros(n, dtype=np.float64)
    for k in range(1, nh_eff + 1):
        y += np.sin(k * ph) / k
    return y * (2.0 / math.pi)


def osc_square(freq, n: int, nh: int = 15, phase0: float = 0.0, detune_cents: float = 0.0) -> np.ndarray:
    f = freq * 2.0 ** (detune_cents / 1200.0) if detune_cents else freq
    nh_eff = max(1, min(nh, int(0.45 * SR / max(_fmax(f), 1e-6))))
    ph = _phase(f, n, phase0)
    y = np.zeros(n, dtype=np.float64)
    for k in range(1, nh_eff + 1, 2):
        y += np.sin(k * ph) / k
    return y * (4.0 / math.pi)


def osc_tri(freq, n: int, nh: int = 9, phase0: float = 0.0) -> np.ndarray:
    fmax = max(_fmax(freq), 1e-6)
    nh_eff = max(1, min(nh, int(0.45 * SR / fmax)))
    ph = _phase(freq, n, phase0)
    y = np.zeros(n, dtype=np.float64)
    for j in range(nh_eff):
        k = 2 * j + 1
        sign = -1.0 if (j % 2) else 1.0
        y += sign * np.sin(k * ph) / (k * k)
    return y * (8.0 / (math.pi ** 2))


# ---------------------------------------------------------------------------
# Instruments
# ---------------------------------------------------------------------------
def ks_pluck(freq: float, dur: float, amp: float = 1.0, t60: float = 1.3,
             bright: float = 0.7, damp: float = 0.5, seed: int = 0,
             snap: float = 0.0, attack_ms: float = 1.4) -> np.ndarray:
    """Karplus-Strong plucked string (koto / shamisen-like), block-vectorized."""
    n = n_of(dur)
    f = max(30.0, float(freq))
    L = max(4, int(round(SR / f - damp)))
    rng = np.random.default_rng(seed)

    # Excitation: low-passed noise with a plucking-position comb.
    exc = rng.uniform(-1.0, 1.0, L)
    if L >= 12:
        cutoff = 500.0 + 5200.0 * float(np.clip(bright, 0.1, 1.0))
        exc = fft_band(exc, 80.0, cutoff, order=1)
        shift = max(1, int(L * 0.18))
        comb = exc.copy()
        comb[shift:] -= 0.65 * exc[:-shift]
        exc = comb
    exc = exc - np.mean(exc)
    m = float(np.max(np.abs(exc)))
    if m < 1e-9:
        exc = rng.uniform(-1.0, 1.0, L)
        m = float(np.max(np.abs(exc)))
    period = exc / m

    g = 10.0 ** (-3.0 * (L / SR) / max(0.05, t60))
    s = float(np.clip(damp, 0.05, 0.95))
    blocks: List[np.ndarray] = []
    cur = period
    total = 0
    while total < n:
        blocks.append(cur)
        total += L
        prev = np.empty(L, dtype=np.float64)
        prev[0] = cur[-1]
        prev[1:] = cur[:-1]
        cur = g * ((1.0 - s) * cur + s * prev)
    y = np.concatenate(blocks)[:n]
    y = norm_peak(y)

    # Short high transient for the pick / plectrum contact.
    if snap > 0.0:
        cn = min(n, n_of(0.03))
        ct = tvec(cn)
        nz = rng.standard_normal(cn) * np.exp(-ct / 0.004)
        nz = highpass(nz, 1800.0, 1)
        y[:cn] += 0.5 * snap * norm_peak(nz) * np.exp(-ct / 0.008)
        y = norm_peak(y)

    # Soften the very first sample and any truncated tail.
    y = fade_edges(y, in_ms=attack_ms, out_ms=min(18.0, dur * 1000.0 * 0.2))
    return y * amp


def flute_note(freq: float, dur: float, amp: float = 1.0, breath: float = 0.16,
               vib: float = 0.006, vib_rate: float = 5.1, attack: float = 0.04,
               release: float = 0.06, bright: float = 0.8, seed: int = 0,
               scoop: float = 0.009) -> np.ndarray:
    """Breathy bansuri/shakuhachi-like flute note."""
    n = n_of(dur)
    t = tvec(n)
    a = min(attack, dur * 0.3)
    r = min(release, dur * 0.35)
    vib_env = np.clip((t - 0.10) / 0.16, 0.0, 1.0)
    # Tiny vibrato + initial pitch scoop up into the note.
    f_t = freq * (1.0 - scoop * np.exp(-t / 0.035)
                  + vib * vib_env * np.sin(TWO_PI * vib_rate * t + 0.35))
    ph = _phase(f_t, n)
    tone = (np.sin(ph) + (0.20 + 0.08 * bright) * np.sin(2.0 * ph + 0.25)
            + (0.06 + 0.07 * bright) * np.sin(3.0 * ph + 0.1)
            + 0.025 * np.sin(4.0 * ph))
    y = 0.62 * tone
    if breath > 0.0:
        rng = np.random.default_rng(seed)
        nz = rng.standard_normal(n)
        nz = fft_band(nz, max(700.0, freq * 1.4), 6800.0, order=1)
        nz = norm_peak(nz)
        # Breath is strongest at the attack and settles to a soft bed.
        b_env = 0.28 + 0.72 * np.exp(-t / 0.075)
        # Slight random flutter.
        flutter = 1.0 + 0.18 * np.sin(TWO_PI * 17.0 * t + 0.7)
        y += nz * breath * b_env * flutter * 0.75
    env = adsr(n, a, 0.05, 0.86, r)
    y = y * env
    y = lowpass(y, 7600.0, 1)
    return fade_edges(y, 0.6, 3.0) * amp


def bell(freq: float, dur: float, amp: float = 1.0, decay: float = 0.8,
         bright: float = 0.65, metal: float = 0.30, attack: float = 0.0025,
         beat: float = 0.0) -> np.ndarray:
    """Inharmonic bell / celesta / glass chime built from decaying partials."""
    n = n_of(dur)
    t = tvec(n)
    f = max(25.0, float(freq))
    partials = [
        (1.0, 1.00, 1.00),
        (2.0, 0.30 + 0.25 * bright, 0.72),
        (2.76, 0.08 + 0.32 * metal, 0.55),
        (4.07, 0.04 + 0.24 * metal, 0.40),
        (5.43, 0.02 + 0.20 * metal, 0.30),
        (6.80, 0.01 + 0.15 * metal, 0.24),
        (8.93, 0.01 + 0.10 * metal, 0.18),
        (11.2, 0.005 + 0.07 * metal, 0.13),
    ]
    y = np.zeros(n, dtype=np.float64)
    at = max(attack, 1e-4)
    for k, (ratio, pa, df) in enumerate(partials):
        pf = f * ratio
        if pf > 0.46 * SR:
            continue
        if k == 0:
            env = (1.0 - np.exp(-t / at)) * np.exp(-t / max(0.02, decay))
        else:
            env = (1.0 - np.exp(-t / (at * 0.75))) * np.exp(-t / max(0.012, decay * df))
        tone = np.sin(TWO_PI * pf * t)
        if beat > 0.0 and k < 4:
            tone = 0.6 * tone + 0.4 * np.sin(TWO_PI * (pf + beat * (1.0 + 0.37 * k)) * t)
        y += pa * tone * env
    y = norm_peak(y)
    y = fade_edges(y, 0.5, min(12.0, dur * 1000.0 * 0.15))
    return y * amp


def pad_chord(freqs: Sequence[float], dur: float, amp: float = 1.0, cutoff: float = 1300.0,
              attack: float = 0.5, release: float = 0.7, detune: float = 6.0,
              nh: int = 5, kind: str = "saw", seed: int = 0) -> np.ndarray:
    """Warm detuned additive pad chord, normalized to a peak of amp."""
    n = n_of(dur)
    t = tvec(n)
    y = np.zeros(n, dtype=np.float64)
    a = min(attack, dur * 0.45)
    r = min(release, dur * 0.45)
    for f in freqs:
        f = float(f)
        for cents in ((-detune, detune) if detune > 0.0 else (0.0,)):
            ff = f * 2.0 ** (cents / 1200.0)
            ph = TWO_PI * ff * t
            if kind == "sine":
                y += np.sin(ph) + 0.22 * np.sin(2.0 * ph + 0.2)
            elif kind == "air":
                y += np.sin(ph) + 0.28 * np.sin(2.0 * ph + 0.15) + 0.10 * np.sin(3.0 * ph)
            else:
                s = np.zeros(n, dtype=np.float64)
                for k in range(1, nh + 1):
                    if k * ff < 0.45 * SR:
                        s += np.sin(k * ph + 0.07 * k) / k
                y += s * (2.0 / math.pi)
    y = fft_band(y, 50.0, cutoff, order=2)
    env = adsr(n, a, 0.35, 0.86, r)
    # Slow amplitude drift so held pads breathe.
    y *= env * (1.0 + 0.045 * np.sin(TWO_PI * 0.19 * t + 0.3))
    y = norm_peak(y)
    return fade_edges(y, 2.0, 6.0) * amp


def organ_chord(freqs: Sequence[float], dur: float, amp: float = 1.0, cutoff: float = 2500.0,
                attack: float = 0.06, release: float = 0.25, seed: int = 0) -> np.ndarray:
    """Drawbar-style additive organ with gentle chorus."""
    n = n_of(dur)
    t = tvec(n)
    y = np.zeros(n, dtype=np.float64)
    for f in freqs:
        f = float(f)
        for cents in (-3.5, 3.5):
            ph = TWO_PI * f * 2.0 ** (cents / 1200.0) * t
            y += (1.00 * np.sin(ph) + 0.58 * np.sin(2.0 * ph) + 0.32 * np.sin(3.0 * ph + 0.1)
                  + 0.20 * np.sin(4.0 * ph) + 0.11 * np.sin(6.0 * ph) + 0.07 * np.sin(8.0 * ph))
    y = fft_band(y, 55.0, cutoff, order=2)
    env = adsr(n, min(attack, dur * 0.3), 0.15, 0.90, min(release, dur * 0.35))
    y *= env * (1.0 + 0.05 * np.sin(TWO_PI * 5.3 * t + 0.4))
    y = norm_peak(y)
    return fade_edges(y, 2.0, 5.0) * amp


def brass_chord(freqs: Sequence[float], dur: float, amp: float = 1.0, cutoff: float = 2300.0,
                attack: float = 0.012, release: float = 0.055, drive: float = 1.3,
                seed: int = 0) -> np.ndarray:
    """Short saw/square brass-section stab."""
    n = n_of(dur)
    t = tvec(n)
    y = np.zeros(n, dtype=np.float64)
    for f in freqs:
        f = float(f)
        for cents in (-5.0, 4.5):
            y += osc_saw(f, n, nh=18, detune_cents=cents) * 0.5
            y += osc_square(f, n, nh=13, detune_cents=cents * 0.5) * 0.28
    y = lowpass(y, cutoff, 2)
    env = adsr(n, min(attack, dur * 0.3), 0.09, 0.58, min(release, dur * 0.3))
    # Horn-like slight brightness swell during the sustain.
    y *= env * (1.0 - 0.18 * np.exp(-t / 0.05))
    y = np.tanh(y * drive * 0.7)
    y = norm_peak(y)
    return fade_edges(y, 1.0, 4.0) * amp


def bass_note(freq: float, dur: float, amp: float = 1.0, cutoff: float = 480.0,
              wave_type: str = "saw", drive: float = 1.0, sub: float = 0.55,
              attack: float = 0.004, release: float = 0.03, decay: float = 0.07,
              sustain: float = 0.65) -> np.ndarray:
    """Mono synth bass (filtered saw/square/tri + sine sub)."""
    n = n_of(dur)
    t = tvec(n)
    f = float(freq)
    if wave_type == "square":
        core = osc_square(f, n, nh=14)
    elif wave_type == "tri":
        core = osc_tri(f, n, nh=9)
    elif wave_type == "dist":
        core = osc_saw(f, n, nh=22) * 0.75 + osc_square(f, n, nh=17) * 0.35
        core = np.tanh(core * 2.6) / 2.6
        core = np.tanh(core * 5.0) * 0.35
    else:
        core = osc_saw(f, n, nh=16)
    core = lowpass(core, cutoff, 2)
    y = core * 0.85 + sub * np.sin(TWO_PI * f * t)
    env = adsr(n, min(attack, dur * 0.25), decay, sustain, min(release, dur * 0.3))
    y *= env
    if drive > 1.0:
        y = np.tanh(y * drive) / drive
    y = norm_peak(y)
    return fade_edges(y, 0.8, 3.0) * amp


def glass_pluck(freq: float, dur: float, amp: float = 1.0, decay: float = 0.075,
                bright: float = 0.85, drive: float = 1.0) -> np.ndarray:
    """Short bright saw/square pluck for fast arpeggios and ostinatos."""
    n = n_of(dur)
    t = tvec(n)
    f = float(freq)
    y = osc_saw(f, n, nh=14) * 0.6 + osc_square(f, n, nh=11) * 0.4
    y = lowpass(y, 900.0 + 3600.0 * bright, 2)
    env = (1.0 - np.exp(-t / 0.002)) * np.exp(-t / max(0.015, decay))
    y *= env
    if drive > 1.0:
        y = np.tanh(y * drive) / drive
    y = norm_peak(y)
    y = fade_edges(y, 0.6, 5.0)
    return y * amp


def wail_lead(freq: float, dur: float, amp: float = 1.0, prev_freq: Optional[float] = None,
              vib: float = 0.011, vib_rate: float = 5.6, cutoff: float = 2500.0,
              breath: float = 0.05, drive: float = 1.4, attack: float = 0.025,
              release: float = 0.07, seed: int = 0, scoop: float = 0.015,
              glide_time: float = 0.04, vib_delay: float = 0.10) -> np.ndarray:
    """Saw/square lead with optional glide and delayed wide vibrato.

    Used for aggressive leads (short attack, no vibrato on fast notes) and for
    wailing/ominous leads (longer notes, wide vibrato, breath noise).
    """
    n = n_of(dur)
    t = tvec(n)
    f = float(freq)
    pf = float(prev_freq) if prev_freq is not None and prev_freq > 0.0 else f * (1.0 - scoop)
    f_t = f + (pf - f) * np.exp(-t / max(0.005, glide_time))
    vib_env = np.clip((t - vib_delay) / 0.18, 0.0, 1.0)
    f_t = f_t * (1.0 + vib * vib_env * np.sin(TWO_PI * vib_rate * t + 0.25 * np.sin(TWO_PI * 0.63 * t + seed)))
    ph = _phase(f_t, n)
    fmax = float(np.max(f_t))
    nh = max(1, min(18, int(0.45 * SR / max(fmax, 1.0))))
    saw = np.zeros(n, dtype=np.float64)
    for k in range(1, nh + 1):
        saw += np.sin(k * ph) / k
    saw *= 2.0 / math.pi
    sq = np.zeros(n, dtype=np.float64)
    for k in range(1, nh + 1, 2):
        sq += np.sin(k * ph) / k
    sq *= 4.0 / math.pi
    tone = 0.62 * saw + 0.34 * sq + 0.25 * np.sin(ph)
    y = fft_band(tone, max(70.0, f * 0.55), cutoff, order=2)
    if breath > 0.0:
        rng = np.random.default_rng(seed)
        nz = fft_band(rng.standard_normal(n), max(600.0, f * 1.5), 6500.0, order=1)
        y += norm_peak(nz) * breath * (0.5 + 0.5 * np.exp(-t / 0.08))
    env = adsr(n, min(attack, dur * 0.28), 0.09, 0.82, min(release, dur * 0.34))
    y *= env
    y = np.tanh(y * drive * 0.9)
    y = norm_peak(y)
    return fade_edges(y, 0.8, 3.5) * amp


# ------------------------------- Percussion --------------------------------
def kick(amp: float = 1.0, f0: float = 112.0, f1: float = 44.0, drop: float = 0.05,
         decay: float = 0.16, click: float = 0.35, seed: int = 0, dur: float = 0.28) -> np.ndarray:
    n = n_of(dur)
    t = tvec(n)
    f_t = f1 + (f0 - f1) * np.exp(-t / drop)
    ph = _phase(f_t, n)
    body = np.sin(ph) * np.exp(-t / decay)
    if decay > 0.15:
        body += 0.22 * np.sin(2.0 * ph + 0.2) * np.exp(-t / (decay * 0.4))
    rng = np.random.default_rng(seed)
    ck = rng.standard_normal(n) * np.exp(-t / 0.0045)
    ck = fft_band(ck, 900.0, 4200.0, order=1)
    y = body + norm_peak(ck) * click * 0.9
    y = np.tanh(y * 1.35)
    y = norm_peak(y)
    return fade_edges(y, 1.2, 14.0) * amp


def taiko(amp: float = 1.0, freq: float = 62.0, decay: float = 0.26, seed: int = 0,
          hard: float = 0.7, dur: float = 0.65) -> np.ndarray:
    """Deep taiko drum: pitched sine drop + skin noise + stick attack."""
    n = n_of(dur)
    t = tvec(n)
    rng = np.random.default_rng(seed)
    f_t = freq * (0.74 + 0.85 * np.exp(-t / 0.035))
    ph = _phase(f_t, n)
    body = np.sin(ph) * np.exp(-t / decay)
    body += 0.34 * np.sin(2.0 * ph + 0.25) * np.exp(-t / (decay * 0.45))
    body += 0.14 * np.sin(3.0 * ph + 0.5) * np.exp(-t / (decay * 0.28))
    skin = fft_band(rng.standard_normal(n), 140.0, 1400.0 + 1400.0 * hard, order=1)
    skin = norm_peak(skin) * np.exp(-t / 0.042) * (0.28 + 0.40 * hard)
    stick = fft_band(rng.standard_normal(n), 1500.0, 5200.0, order=1)
    stick = norm_peak(stick) * np.exp(-t / 0.006) * (0.18 + 0.35 * hard)
    y = body + skin + stick
    y = np.tanh(y * 1.25)
    y = norm_peak(y)
    return fade_edges(y, 1.2, 18.0) * amp


def shime(amp: float = 1.0, tone: float = 255.0, decay: float = 0.055, seed: int = 0,
          bright: float = 1.0, dur: float = 0.20) -> np.ndarray:
    """Small high-tension shime-daiko / snare-like hit."""
    n = n_of(dur)
    t = tvec(n)
    rng = np.random.default_rng(seed)
    f_t = tone * (0.86 + 0.35 * np.exp(-t / 0.018))
    body = np.sin(_phase(f_t, n)) * np.exp(-t / (decay * 0.7)) * 0.55
    nz = fft_band(rng.standard_normal(n), 1100.0, 4800.0 + 1800.0 * bright, order=1)
    nz = norm_peak(nz) * np.exp(-t / decay)
    click = fft_band(rng.standard_normal(n), 2600.0, 7000.0, order=1)
    click = norm_peak(click) * np.exp(-t / 0.005) * 0.5
    y = np.tanh((body + nz * 0.9 + click) * 1.2)
    y = norm_peak(y)
    return fade_edges(y, 0.8, 10.0) * amp


def snare(amp: float = 1.0, seed: int = 0, decay: float = 0.10, tone: float = 195.0,
          bright: float = 1.0, dur: float = 0.26) -> np.ndarray:
    n = n_of(dur)
    t = tvec(n)
    rng = np.random.default_rng(seed)
    f_t = tone * (0.82 + 0.45 * np.exp(-t / 0.022))
    body = np.sin(_phase(f_t, n)) * np.exp(-t / (decay * 0.62)) * 0.62
    body += 0.25 * np.sin(1.5 * _phase(f_t, n)) * np.exp(-t / (decay * 0.35))
    nz = fft_band(rng.standard_normal(n), 650.0, 5200.0 + 1800.0 * bright, order=1)
    nz = norm_peak(nz) * np.exp(-t / decay)
    snap = fft_band(rng.standard_normal(n), 2400.0, 8000.0, order=1)
    snap = norm_peak(snap) * np.exp(-t / 0.018) * 0.45
    y = body + nz * 0.95 + snap
    y = np.tanh(y * 1.2)
    y = norm_peak(y)
    return fade_edges(y, 0.8, 12.0) * amp


def hat(amp: float = 1.0, seed: int = 0, decay: float = 0.028, open_hat: bool = False,
        dur: Optional[float] = None) -> np.ndarray:
    if dur is None:
        dur = 0.35 if open_hat else 0.11
    n = n_of(dur)
    t = tvec(n)
    rng = np.random.default_rng(seed)
    nz = rng.standard_normal(n)
    nz = fft_band(nz, 6200.0, 9800.0, order=2)
    # Metallic partial cluster.
    metal = np.zeros(n, dtype=np.float64)
    for f in (7300.0, 8120.0, 9040.0, 9880.0, 10500.0):
        metal += np.sin(TWO_PI * f * t + f * 0.001)
    metal = highpass(metal, 6800.0, 1)
    y = norm_peak(nz) * 0.85 + norm_peak(metal) * 0.35
    env = (1.0 - np.exp(-t / 0.0012)) * np.exp(-t / decay)
    y = norm_peak(y * env)
    return fade_edges(y, 0.5, 8.0) * amp


def shaker(amp: float = 1.0, seed: int = 0, decay: float = 0.045, dur: float = 0.13) -> np.ndarray:
    n = n_of(dur)
    t = tvec(n)
    rng = np.random.default_rng(seed)
    nz = fft_band(rng.standard_normal(n), 2800.0, 7800.0, order=1)
    env = (1.0 - np.exp(-t / 0.008)) * np.exp(-t / decay)
    y = norm_peak(norm_peak(nz) * env)
    return fade_edges(y, 0.8, 8.0) * amp


def woodblock(amp: float = 1.0, freq: float = 780.0, seed: int = 0, dur: float = 0.14,
              decay: float = 0.026) -> np.ndarray:
    n = n_of(dur)
    t = tvec(n)
    y = (np.sin(TWO_PI * freq * t) * np.exp(-t / decay)
         + 0.50 * np.sin(TWO_PI * freq * 1.52 * t + 0.2) * np.exp(-t / (decay * 0.65))
         + 0.22 * np.sin(TWO_PI * freq * 2.47 * t) * np.exp(-t / (decay * 0.4)))
    rng = np.random.default_rng(seed)
    ck = fft_band(rng.standard_normal(n), 900.0, 5000.0, order=1) * np.exp(-t / 0.003)
    y += norm_peak(ck) * 0.35
    y = norm_peak((1.0 - np.exp(-t / 0.0012)) * y)
    return fade_edges(y, 0.6, 8.0) * amp


def rim(amp: float = 1.0, seed: int = 0, dur: float = 0.08) -> np.ndarray:
    n = n_of(dur)
    t = tvec(n)
    rng = np.random.default_rng(seed)
    y = np.sin(TWO_PI * 1720.0 * t) * np.exp(-t / 0.007) * 0.7
    y += np.sin(TWO_PI * 430.0 * t) * np.exp(-t / 0.012) * 0.45
    nz = fft_band(rng.standard_normal(n), 1800.0, 6500.0, order=1) * np.exp(-t / 0.006)
    y += norm_peak(nz) * 0.55
    y = norm_peak((1.0 - np.exp(-t / 0.001)) * y)
    return fade_edges(y, 0.5, 6.0) * amp


def clap(amp: float = 1.0, seed: int = 0, dur: float = 0.24) -> np.ndarray:
    n = n_of(dur)
    t = tvec(n)
    rng = np.random.default_rng(seed)
    nz = fft_band(rng.standard_normal(n), 900.0, 3800.0, order=1)
    nz = norm_peak(nz)
    env = np.zeros(n, dtype=np.float64)
    for delay, g in ((0.0, 0.7), (0.011, 0.85), (0.024, 1.0)):
        s = int(delay * SR)
        seg = np.exp(-t[: n - s] / 0.012) * g
        env[s:] = np.maximum(env[s:], seg)
    tail = np.exp(-t / 0.07) * 0.35
    y = nz * (env + tail)
    y = norm_peak(y)
    return fade_edges(y, 0.8, 10.0) * amp


def crash(amp: float = 1.0, seed: int = 0, decay: float = 0.55, dur: float = 1.4) -> np.ndarray:
    n = n_of(dur)
    t = tvec(n)
    rng = np.random.default_rng(seed)
    nz = fft_band(rng.standard_normal(n), 3200.0, 10000.0, order=1)
    y = norm_peak(nz) * np.exp(-t / decay)
    # metallic sizzle partials
    for i, f in enumerate((4100.0, 5270.0, 6430.0, 7810.0, 9020.0)):
        y += 0.10 * np.sin(TWO_PI * f * t + i) * np.exp(-t / (decay * (0.6 + 0.08 * i)))
    y = norm_peak(y * (1.0 - np.exp(-t / 0.002)))
    return fade_edges(y, 1.0, 30.0) * amp


def noise_sweep(dur: float, f_lo: float, f_hi: float, seed: int = 0, direction: str = "up",
                sigma: float = 0.17, bands: int = 6, hi_limit: float = 0.46 * SR) -> np.ndarray:
    """Time-varying filtered-noise whoosh built from crossfaded FFT bands."""
    n = n_of(dur)
    t = tvec(n)
    rng = np.random.default_rng(seed)
    base = rng.standard_normal(n)
    y = np.zeros(n, dtype=np.float64)
    centers = np.geomspace(max(60.0, min(f_lo, f_hi)), min(hi_limit, max(f_lo, f_hi)), bands)
    for i, fc in enumerate(centers):
        frac = i / (bands - 1)
        frac_t = frac if direction == "up" else (1.0 - frac)
        center = dur * (0.10 + 0.80 * frac_t)
        env = np.exp(-0.5 * ((t - center) / (dur * sigma)) ** 2)
        band = fft_band(base, fc / 1.45, min(hi_limit, fc * 1.45), order=1)
        # normalize each band's RMS so high bands are not buried
        rms = float(np.sqrt(np.mean(band ** 2))) + 1e-9
        y += (band / rms) * env
    y = norm_peak(y)
    # Global contour to guarantee clean edges.
    contour = np.sin(np.linspace(0.0, math.pi, n)) ** 0.7
    return norm_peak(y * contour)


# ---------------------------------------------------------------------------
# Sequencing helper for full tracks
# ---------------------------------------------------------------------------
class Song:
    """A fixed-length mono buffer with beat-addressed mixing."""

    def __init__(self, name: str, bpm: float, bars: int, beats_per_bar: int = 4):
        self.name = name
        self.bpm = float(bpm)
        self.bars = int(bars)
        self.beats_per_bar = int(beats_per_bar)
        self.beat = 60.0 / self.bpm
        self.bar = self.beat * self.beats_per_bar
        self.n = int(round(self.bars * self.bar * SR))
        self.dur = self.n / SR
        self.buf = np.zeros(self.n, dtype=np.float64)
        self.overflow = 0

    def t(self, bar: int, beat: float = 0.0) -> float:
        """Time in seconds for a 0-based bar index and beat offset."""
        return (bar * self.beats_per_bar + beat) * self.beat

    def add(self, sig: np.ndarray, bar: int, beat: float = 0.0, gain: float = 1.0) -> None:
        start = int(round(self.t(bar, beat) * SR))
        if start >= self.n:
            self.overflow += 1
            return
        if start < 0:
            start = 0
        end = min(self.n, start + len(sig))
        if end < start + len(sig):
            # Overhanging tail at the loop boundary: truncate with a short raised-cosine
            # fade (12 ms) so the seam never receives a hard step from a cut-off tail.
            self.overflow += 1
            avail = end - start
            if avail > 0:
                seg = np.array(sig[:avail], dtype=np.float64, copy=True)
                fn = min(avail, max(1, int(round(0.012 * SR))))
                seg[-fn:] *= 0.5 + 0.5 * np.cos(np.linspace(0.0, math.pi, fn))
                self.buf[start:end] += seg * gain
            return
        if end > start:
            self.buf[start:end] += sig[: end - start] * gain

    def add_time(self, sig: np.ndarray, t_sec: float, gain: float = 1.0) -> None:
        start = int(round(t_sec * SR))
        if start >= self.n:
            return
        if start < 0:
            start = 0
        end = min(self.n, start + len(sig))
        if end > start:
            self.buf[start:end] += sig[: end - start] * gain


# ===========================================================================
# Music sequencing helpers
# ===========================================================================
def play_melody(song: Song, bar: int, root: int, scale: Sequence[int],
                notes: Sequence[Tuple[float, int, float, float]],
                fn, gain: float, legato: float = 0.9,
                echo: Optional[Tuple[float, float]] = None) -> None:
    """Schedule scale-degree melody notes.

    notes: (start_beat, degree, duration_beats, velocity)
    fn(freq, dur_sec, prev_freq, index) -> numpy array
    """
    prev = None
    for i, (b, deg, db, vel) in enumerate(notes):
        f = deg_hz(root, scale, deg)
        dur = max(0.05, db * song.beat * legato)
        remain = song.dur - song.t(bar, b) - 0.04
        if remain < 0.05:
            continue
        dur = min(dur, remain)
        sig = fn(f, dur, prev, i)
        song.add(sig, bar, b, gain * vel)
        if echo is not None:
            delay_beats, eg = echo
            if song.t(bar, b) + delay_beats * song.beat + dur + 0.03 < song.dur:
                song.add(sig, bar, b + delay_beats, gain * vel * eg)
        prev = f


def play_freq_melody(song: Song, bar: int, notes: Sequence[Tuple[float, float, float, float]],
                     fn, gain: float, legato: float = 0.9,
                     echo: Optional[Tuple[float, float]] = None) -> None:
    """Same as play_melody but notes carry frequencies directly: (beat, hz, dur_beats, vel)."""
    prev = None
    for i, (b, f, db, vel) in enumerate(notes):
        dur = max(0.05, db * song.beat * legato)
        remain = song.dur - song.t(bar, b) - 0.04
        if remain < 0.05:
            continue
        dur = min(dur, remain)
        sig = fn(float(f), dur, prev, i)
        song.add(sig, bar, b, gain * vel)
        if echo is not None:
            delay_beats, eg = echo
            if song.t(bar, b) + delay_beats * song.beat + dur + 0.03 < song.dur:
                song.add(sig, bar, b + delay_beats, gain * vel * eg)
        prev = float(f)


def render_koto_bar(song: Song, bar_index: int, midi_pattern: Sequence[Optional[int]],
                    step: float, gain: float, t60: float = 1.4, bright: float = 0.68,
                    damp: float = 0.48, snap: float = 0.15, seed_base: int = 0,
                    note_dur: float = 0.9, vels: Optional[Sequence[float]] = None) -> None:
    """8th/16th-note koto arpeggio for a single bar; None entries are rests."""
    for i, m in enumerate(midi_pattern):
        if m is None:
            continue
        vel = vels[i % len(vels)] if vels else (0.92 if i % 4 == 0 else (0.74 if i % 2 == 0 else 0.62))
        remain = song.dur - song.t(bar_index, i * step) - 0.04
        if remain < 0.07:
            continue
        sig = ks_pluck(midi_to_hz(m), min(note_dur, remain), amp=1.0, t60=t60, bright=bright, damp=damp,
                       seed=seed_base + bar_index * 97 + i * 13, snap=snap)
        song.add(sig, bar_index, i * step, gain * vel)


def render_bell_bar(song: Song, bar_index: int, midi_pattern: Sequence[Optional[int]],
                    step: float, gain: float, note_dur: float = 0.55, decay: float = 0.30,
                    bright: float = 0.75, metal: float = 0.30) -> None:
    for i, m in enumerate(midi_pattern):
        if m is None:
            continue
        vel = 0.95 if i % 4 == 0 else (0.75 if i % 2 == 0 else 0.6)
        remain = song.dur - song.t(bar_index, i * step) - 0.04
        if remain < 0.07:
            continue
        sig = bell(midi_to_hz(m), min(note_dur, remain), amp=1.0, decay=decay, bright=bright, metal=metal)
        song.add(sig, bar_index, i * step, gain * vel)


def pad_bars(s: Song, start_bar: int, bars: int, midis: Sequence[int], gain: float,
             cutoff: float = 1300.0, attack: float = 0.5, release: float = 0.7,
             detune: float = 6.0, kind: str = "saw", nh: int = 5, seed: int = 0) -> None:
    dur = bars * s.bar - 0.035
    sig = pad_chord([midi_to_hz(m) for m in midis], dur, amp=gain, cutoff=cutoff,
                    attack=attack, release=release, detune=detune, nh=nh, kind=kind, seed=seed)
    s.add(sig, start_bar, 0.0, 1.0)


# ===========================================================================
# Music tracks
# ===========================================================================
def compose_bgm_title() -> np.ndarray:
    """Main theme: D hirajoshi, 84 BPM, 12 bars (34.29 s). Solemn and moonlit."""
    s = Song("bgm_title", 84.0, 12)
    root = 62  # D4
    pad_voicings = [
        (0, 2, [38, 45, 50, 53, 57]),      # Dm
        (2, 2, [34, 41, 46, 50, 53]),      # Bb
        (4, 2, [38, 45, 50, 53, 57]),      # Dm
        (6, 2, [33, 40, 45, 52, 57]),      # A open fifth
        (8, 2, [41, 48, 53, 57, 60]),      # F
        (10, 2, [38, 45, 50, 52, 53, 57]), # Dm(add9) hirajoshi colour
    ]
    for i, (bar, nbars, midis) in enumerate(pad_voicings):
        pad_bars(s, bar, nbars, midis, gain=0.30, cutoff=1220.0, attack=0.6, release=0.85,
                 detune=5.5, nh=5, seed=1000 + i)

    # Soft round bass under the pads, with gentle octave answers.
    roots = [38, 34, 38, 33, 41, 38]
    for i, (bar, nbars, _midis) in enumerate(pad_voicings):
        r = roots[i]
        sig = bass_note(midi_to_hz(r), nbars * s.bar - 0.12, amp=0.29, cutoff=290.0,
                        wave_type="tri", sub=0.62, attack=0.06, release=0.30, decay=0.6, sustain=0.8)
        s.add(sig, bar, 0.0, 1.0)
        # Root fifth, then an octave answer later in the two-bar span.
        fifth = bass_note(midi_to_hz(r + 7), 1.2 * s.beat, amp=0.15, cutoff=320.0,
                          wave_type="tri", sub=0.5, attack=0.015, release=0.10)
        s.add(fifth, bar + 1, 0.0, 1.0)
        oct_dur = min(1.6 * s.beat, s.dur - s.t(bar + 1, 2.5) - 0.05)
        if oct_dur > 0.08:
            octv = bass_note(midi_to_hz(r + 12), oct_dur, amp=0.13, cutoff=360.0,
                             wave_type="tri", sub=0.4, attack=0.02, release=0.14)
            s.add(octv, bar + 1, 2.5, 1.0)

    # Sparse koto arpeggios, 8th notes. Frequencies are MIDI chord/pentatonic tones.
    koto_two_bar = [
        ([50, 57, 62, 65, 69, 65, 62, 57], [50, 57, 64, 65, 62, 57, 58, 57]),          # Dm
        ([46, 53, 58, 62, 65, 62, 58, 53], [46, 53, 62, 65, 62, 58, 53, 50]),          # Bb
        ([50, 57, 62, 65, 69, 65, 62, 57], [50, 57, 62, 64, 65, 62, 57, 53]),          # Dm
        ([45, 52, 57, 64, 69, 64, 57, 52], [45, 52, 57, 64, 62, 57, 52, 45]),          # A open
        ([41, 48, 53, 60, 65, 60, 53, 48], [41, 53, 57, 60, 65, 60, 57, 53]),          # F
        ([50, 57, 62, 65, 69, 65, 62, 57], [50, 57, 62, 65, 69, 65, 62]),              # Dm final (ends beat 3)
    ]
    for i, (bar1, bar2) in enumerate(koto_two_bar):
        base = i * 2
        render_koto_bar(s, base, bar1, 0.5, gain=0.27, t60=1.55, bright=0.68, damp=0.50,
                        snap=0.10, seed_base=1100, note_dur=1.05)
        render_koto_bar(s, base + 1, bar2, 0.5, gain=0.25, t60=1.55, bright=0.68, damp=0.50,
                        snap=0.10, seed_base=1100, note_dur=0.95 if i == 5 else 1.05)

    # Main theme on a breathy flute (D hirajoshi).
    def fl_builder(f, dur, prev, idx):
        return flute_note(f, dur, amp=1.0, breath=0.15, vib=0.0068, vib_rate=4.85,
                          attack=0.062, release=0.095, bright=0.70, seed=1200 + idx, scoop=0.008)

    m1 = [(0.0, 5, 1.5, 0.95), (1.5, 6, 0.5, 0.78), (2.0, 4, 1.0, 0.9), (3.0, 3, 1.0, 0.86),
          (4.0, 2, 1.5, 0.86), (5.5, 3, 0.5, 0.76), (6.0, 4, 0.75, 0.84), (6.75, 3, 0.25, 0.72),
          (7.0, 2, 0.92, 0.82)]
    m2 = [(0.0, 3, 1.5, 0.88), (1.5, 4, 0.5, 0.76), (2.0, 5, 1.0, 0.9), (3.0, 6, 1.0, 0.86),
          (4.0, 7, 1.5, 0.95), (5.5, 6, 0.5, 0.8), (6.0, 5, 1.0, 0.88), (7.0, 3, 0.92, 0.82)]
    m3 = [(0.0, 3, 1.5, 0.88), (1.5, 4, 0.5, 0.78), (2.0, 5, 1.0, 0.9), (3.0, 7, 1.0, 0.9),
          (4.0, 6, 1.5, 0.92), (5.5, 5, 0.5, 0.8), (6.0, 4, 0.75, 0.84), (6.75, 3, 0.25, 0.74),
          (7.0, 2, 0.92, 0.82)]
    mb1 = [(0.0, 7, 1.5, 0.94), (1.5, 6, 0.5, 0.8), (2.0, 5, 1.0, 0.9), (3.0, 4, 1.0, 0.86),
           (4.0, 3, 0.5, 0.82), (4.5, 4, 0.5, 0.8), (5.0, 5, 1.0, 0.9), (6.0, 6, 0.5, 0.84),
           (6.5, 7, 0.5, 0.86), (7.0, 8, 1.0, 0.96)]
    mb2 = [(0.0, 9, 1.5, 0.98), (1.5, 8, 0.5, 0.84), (2.0, 7, 1.0, 0.92), (3.0, 6, 1.0, 0.86),
           (4.0, 5, 1.5, 0.9), (5.5, 4, 0.5, 0.78), (6.0, 3, 1.0, 0.86), (7.0, 0, 0.9, 0.0)]
    mb2 = [n for n in mb2 if n[3] > 0.0]  # rest at the end of the loop before bar 1
    for bar, mel in ((0, m1), (2, m2), (4, m1), (6, m3), (8, mb1), (10, mb2)):
        play_melody(s, bar, root, HIRAJOSHI, mel, fl_builder, gain=0.41, legato=0.92)

    # Koto "answers" doubling a few phrase downbeats an octave below the flute.
    for (bar, beat, midi, g) in ((3, 0.0, 62, 0.23), (7, 0.0, 62, 0.22), (11, 0.0, 62, 0.23)):
        sig = ks_pluck(midi_to_hz(midi), 1.4, amp=g, t60=1.9, bright=0.58, damp=0.5, seed=1300 + bar, snap=0.15)
        s.add(sig, bar, beat, 1.0)

    # Sparse ceremonial bells in the lifted B section.
    for (bar, beat, midi, g) in ((8, 0.0, 81, 0.15), (9, 2.5, 77, 0.10), (10, 0.0, 81, 0.14), (11, 2.0, 76, 0.09)):
        bd = min(1.6, s.dur - s.t(bar, beat) - 0.05)
        s.add(bell(midi_to_hz(midi), bd, amp=g, decay=0.75, bright=0.55, metal=0.22), bar, beat, 1.0)

    # Quiet ceremonial drum and occasional soft rims.
    tk_a = [taiko(amp=1.0, freq=56.0, decay=0.32, seed=1400 + i, hard=0.30, dur=0.85) for i in range(3)]
    tk_b = [taiko(amp=1.0, freq=68.0, decay=0.20, seed=1410 + i, hard=0.25, dur=0.6) for i in range(2)]
    for bar in range(12):
        if bar % 2 == 0:
            s.add(tk_a[(bar // 2) % len(tk_a)], bar, 0.0, 0.42)
        if 8 <= bar <= 11:
            s.add(tk_b[(bar - 8) % len(tk_b)], bar, 2.5, 0.20)
        if bar in (3, 7, 11):
            s.add(tk_b[bar % 2], bar, 3.0, 0.18)
            s.add(tk_b[(bar + 1) % 2], bar, 3.5, 0.15)
    rm = [rim(amp=1.0, seed=1420 + i, dur=0.07) for i in range(3)]
    for bar in (1, 3, 5, 7, 9, 11):
        s.add(rm[bar % 3], bar, 3.0, 0.085)
        s.add(rm[(bar + 1) % 3], bar, 3.5, 0.065)

    return finalize_music(s.buf, s.name, drive=1.08, edge_ms=6.0)


def compose_bgm_dojo() -> np.ndarray:
    """Hub / upgrade / training: G major pentatonic, 96 BPM, 12 bars (30 s). Gentle."""
    s = Song("bgm_dojo", 96.0, 12)
    root = 67  # G4 for melody
    progs = [
        [43, 50, 55, 59, 62],   # G (G2 D3 G3 B3 D4)
        [40, 47, 52, 55, 59],   # Em (E2 B2 E3 G3 B3)
        [36, 43, 48, 52, 55],   # C (C2 G2 C3 E3 G3)
        [38, 45, 50, 54, 57],   # D (D2 A2 D3 F#3 A3)
    ]
    for bar in range(12):
        chord = progs[bar % 4]
        pad_bars(s, bar, 1, chord, gain=0.26, cutoff=1280.0, attack=0.30, release=0.34,
                 detune=5.0, nh=5, seed=1500 + bar)
        # Soft triangle bass: root on beat 1, fifth passing on beat 3.5.
        # Chords are written in the 36..43 range; keep bass at the written octave.
        rb = chord[0]
        bs = bass_note(midi_to_hz(rb), 2.6 * s.beat, amp=0.25, cutoff=330.0, wave_type="tri",
                       sub=0.55, attack=0.012, release=0.10, decay=0.25, sustain=0.7)
        s.add(bs, bar, 0.0, 1.0)
        bs2 = bass_note(midi_to_hz(rb + 7), 1.2 * s.beat, amp=0.17, cutoff=360.0, wave_type="tri",
                        sub=0.45, attack=0.012, release=0.08)
        s.add(bs2, bar, 2.5, 1.0)

    # Gentle 8th-note koto arpeggios.
    arps = [
        [55, 59, 62, 67, 71, 67, 62, 59],    # G
        [52, 55, 59, 64, 67, 64, 59, 55],    # Em
        [48, 52, 55, 60, 64, 60, 55, 52],    # C
        [50, 57, 62, 66, 69, 66, 62, 57],    # D
    ]
    for bar in range(12):
        pat = arps[bar % 4]
        if bar == 11:
            pat = [pat[0], pat[1], pat[2], pat[3], pat[4], pat[5], None, None]
        render_koto_bar(s, bar, pat, 0.5, gain=0.255, t60=1.25, bright=0.68, damp=0.52,
                        snap=0.08, seed_base=1600, note_dur=0.85,
                        vels=[0.86, 0.62, 0.72, 0.6, 0.82, 0.62, 0.72, 0.6])

    # Shamisen-like lead plucks (brighter, shorter decay, slight snap).
    def shamisen_builder(f, dur, prev, idx):
        return ks_pluck(f, dur, amp=1.0, t60=0.62, bright=0.86, damp=0.43,
                        seed=1700 + idx, snap=0.42, attack_ms=1.0)

    a1 = [(0.0, 2, 1.0, 0.95), (1.0, 3, 0.5, 0.82), (1.5, 4, 0.5, 0.85), (2.0, 3, 1.0, 0.88), (3.0, 2, 1.0, 0.82),
          (4.0, 1, 0.5, 0.8), (4.5, 2, 0.5, 0.82), (5.0, 4, 1.5, 0.92), (6.5, 3, 0.5, 0.82), (7.0, 2, 1.0, 0.84),
          (8.0, 0, 1.0, 0.86), (9.0, 1, 0.5, 0.78), (9.5, 2, 0.5, 0.82), (10.0, 4, 1.5, 0.92), (11.5, 3, 0.5, 0.8),
          (12.0, 3, 0.5, 0.82), (12.5, 2, 0.5, 0.8), (13.0, 1, 0.5, 0.78), (13.5, 0, 1.5, 0.88)]
    a2 = [(0.0, 3, 1.0, 0.94), (1.0, 4, 0.5, 0.84), (1.5, 5, 0.5, 0.86), (2.0, 4, 1.0, 0.88), (3.0, 3, 1.0, 0.82),
          (4.0, 2, 1.5, 0.9), (5.5, 1, 0.5, 0.8), (6.0, 2, 0.5, 0.82), (6.5, 3, 0.5, 0.82), (7.0, 4, 1.0, 0.86),
          (8.0, 4, 1.0, 0.9), (9.0, 3, 0.5, 0.8), (9.5, 2, 0.5, 0.82), (10.0, 1, 1.0, 0.84), (11.0, 2, 0.5, 0.82), (11.5, 1, 0.5, 0.8),
          (12.0, 3, 0.5, 0.82), (12.5, 2, 0.5, 0.8), (13.0, 1, 0.5, 0.82), (13.5, 0, 1.5, 0.9)]
    b = [(0.0, 0, 1.0, 0.86), (1.0, 1, 0.5, 0.78), (1.5, 2, 0.5, 0.82), (2.0, 3, 1.5, 0.9), (3.5, 4, 0.5, 0.82),
         (4.0, 3, 1.0, 0.88), (5.0, 2, 0.5, 0.8), (5.5, 1, 0.5, 0.8), (6.0, 0, 1.0, 0.84), (7.0, 4, 1.0, 0.0),
         (8.0, 1, 1.0, 0.84), (9.0, 2, 0.5, 0.8), (9.5, 3, 0.5, 0.84), (10.0, 4, 1.0, 0.9), (11.0, 3, 0.5, 0.82), (11.5, 4, 0.5, 0.84),
         (12.0, 3, 1.5, 0.9), (13.5, 2, 0.5, 0.8), (14.0, 1, 1.0, 0.84), (15.0, 0, 0.85, 0.86)]
    b = [n for n in b if n[3] > 0.0]
    for bar, mel in ((0, a1), (4, a2), (8, b)):
        play_melody(s, bar, root, MAJOR_PENTA, mel, shamisen_builder, gain=0.95, legato=0.94)

    # Soft flute doubles the B section an octave down at low level.
    def soft_flute(f, dur, prev, idx):
        return flute_note(f * 0.5, dur, amp=1.0, breath=0.13, vib=0.005, vib_rate=4.6,
                          attack=0.05, release=0.09, bright=0.55, seed=1800 + idx)

    play_melody(s, 8, root, MAJOR_PENTA, [(bb, d, db, v * 0.8) for (bb, d, db, v) in b],
                soft_flute, gain=0.25, legato=0.95)

    # Light percussion: shaker 8ths, woodblock off-beats, soft frame drum, soft shime.
    sh = [shaker(amp=1.0, seed=1900 + i, decay=0.042) for i in range(3)]
    wb_hi = woodblock(amp=1.0, freq=820.0, seed=1910, dur=0.12, decay=0.024)
    wb_lo = woodblock(amp=1.0, freq=620.0, seed=1911, dur=0.12, decay=0.026)
    soft_tk = [taiko(amp=1.0, freq=74.0, decay=0.15, seed=1920 + i, hard=0.25, dur=0.42) for i in range(2)]
    soft_sn = [shime(amp=1.0, tone=235.0, decay=0.040, seed=1930 + i, bright=0.55, dur=0.16) for i in range(2)]
    for bar in range(12):
        for e in range(8):
            s.add(sh[(bar + e) % 3], bar, e * 0.5, 0.09 if e % 2 else 0.115)
        if bar % 2 == 0:
            s.add(wb_lo, bar, 1.5, 0.15)
            s.add(wb_hi, bar, 3.0, 0.14)
        else:
            s.add(wb_hi, bar, 0.5, 0.13)
            s.add(wb_lo, bar, 2.5, 0.15)
        if bar % 2 == 0:
            s.add(soft_tk[(bar // 2) % 2], bar, 0.0, 0.42)
        if bar % 2 == 1:
            s.add(soft_tk[(bar // 2) % 2], bar, 2.0, 0.27)
        if 8 <= bar <= 11:
            s.add(soft_sn[bar % 2], bar, 1.0, 0.22)
            s.add(soft_sn[(bar + 1) % 2], bar, 3.0, 0.25)
        if bar == 11:
            s.add(soft_sn[0], bar, 3.5, 0.17)

    # A quiet woodblock/clave answer at phrase ends.
    for bar in (3, 7):
        s.add(wb_hi, bar, 3.0, 0.15)
        s.add(wb_hi, bar, 3.5, 0.11)

    return finalize_music(s.buf, s.name, drive=2.05, edge_ms=6.0)


def compose_bgm_result() -> np.ndarray:
    """Result theme: calm, proud, quotes the title motif; 80 BPM, 8 bars (24 s)."""
    s = Song("bgm_result", 80.0, 8)
    root = 62  # D4
    chords = [
        (0, 2, [38, 45, 50, 53, 57, 64]),   # Dm(add9)
        (2, 2, [34, 41, 46, 50, 53, 57]),   # Bb
        (4, 2, [41, 48, 53, 57, 60, 64]),   # F
        (6, 2, [36, 43, 48, 52, 55, 62]),   # C(add9)
    ]
    for i, (bar, nb, midis) in enumerate(chords):
        pad_bars(s, bar, nb, midis, gain=0.275, cutoff=1350.0, attack=0.55, release=0.75,
                 detune=5.5, nh=5, seed=2000 + i)

    roots = [38, 34, 41, 36]
    for i, (bar, nb, _m) in enumerate(chords):
        r = roots[i]
        s.add(bass_note(midi_to_hz(r), nb * s.bar - 0.10, amp=0.29, cutoff=300.0, wave_type="tri",
                        sub=0.62, attack=0.04, release=0.26, decay=0.5, sustain=0.78), bar, 0.0, 1.0)
        s.add(bass_note(midi_to_hz(r + 7), 1.2 * s.beat, amp=0.15, cutoff=330.0, wave_type="tri",
                        sub=0.5, attack=0.015, release=0.10), bar + 1, 0.0, 1.0)
        s.add(bass_note(midi_to_hz(r + 12), 1.4 * s.beat, amp=0.13, cutoff=360.0, wave_type="tri",
                        sub=0.4, attack=0.02, release=0.12), bar + 1, 2.5, 1.0)

    # Koto counter-arpeggios, 8th notes, a touch brighter and more hopeful than the title.
    koto = [
        ([50, 57, 62, 64, 65, 69, 65, 62], [50, 57, 62, 65, 69, 65, 62, 57]),
        ([46, 53, 58, 62, 65, 69, 65, 62], [46, 53, 58, 62, 65, 62, 58, 53]),
        ([41, 48, 53, 57, 60, 65, 60, 57], [41, 48, 53, 60, 65, 60, 57, 53]),
        ([36, 43, 48, 52, 55, 60, 55, 52], [36, 43, 48, 52, 55, 60, 55]),
    ]
    for i, (p1, p2) in enumerate(koto):
        render_koto_bar(s, i * 2, p1, 0.5, gain=0.25, t60=1.35, bright=0.72, damp=0.50, snap=0.10,
                        seed_base=2100, note_dur=0.95)
        render_koto_bar(s, i * 2 + 1, p2, 0.5, gain=0.235, t60=1.35, bright=0.72, damp=0.50, snap=0.10,
                        seed_base=2100, note_dur=0.9)

    def fl(f, dur, prev, idx):
        return flute_note(f, dur, amp=1.0, breath=0.14, vib=0.006, vib_rate=4.9,
                          attack=0.055, release=0.085, bright=0.78, seed=2200 + idx)

    # Bars 1-2: direct quote of the title motif, ending in a calm breath.
    q1 = [(0.0, 5, 1.5, 0.95), (1.5, 6, 0.5, 0.8), (2.0, 4, 1.0, 0.9), (3.0, 3, 1.0, 0.86),
          (4.0, 2, 1.5, 0.88), (5.5, 3, 0.5, 0.78), (6.0, 4, 0.75, 0.84), (6.75, 3, 0.25, 0.74),
          (7.0, 3, 1.0, 0.82)]
    q2 = [(0.0, 9, 1.0, 0.95), (1.0, 8, 0.5, 0.84), (1.5, 7, 0.5, 0.84), (2.0, 5, 1.5, 0.9), (3.5, 4, 0.5, 0.78),
          (4.0, 4, 0.5, 0.82), (4.5, 5, 0.5, 0.84), (5.0, 7, 1.0, 0.9), (6.0, 8, 0.5, 0.86),
          (6.5, 7, 0.5, 0.84), (7.0, 5, 0.9, 0.86)]
    q3 = [(0.0, 3, 1.0, 0.88), (1.0, 5, 0.5, 0.84), (1.5, 7, 0.5, 0.86), (2.0, 8, 1.0, 0.92), (3.0, 7, 1.0, 0.86),
          (4.0, 7, 1.5, 0.95), (5.5, 8, 0.5, 0.82), (6.0, 7, 0.5, 0.84), (6.5, 5, 0.5, 0.82), (7.0, 4, 0.5, 0.8),
          (7.5, 3, 0.5, 0.8)]
    q4 = [(0.0, 6, 1.0, 0.88), (1.0, 5, 0.5, 0.82), (1.5, 6, 0.5, 0.84), (2.0, 7, 1.0, 0.92), (3.0, 6, 1.0, 0.86),
          (4.0, 5, 1.5, 0.92), (5.5, 4, 0.5, 0.8), (6.0, 3, 1.5, 0.86), (7.5, 0, 0.45, 0.0)]
    q4 = [n for n in q4 if n[3] > 0.0]
    for bar, mel in ((0, q1), (2, q2), (4, q3), (6, q4)):
        play_melody(s, bar, root, HIRAJOSHI, mel, fl, gain=0.41, legato=0.92)

    # Warm flute harmony (a third/fifth below) on the final chord phrase.
    def fl_low(f, dur, prev, idx):
        return flute_note(f * 0.75, dur, amp=1.0, breath=0.10, vib=0.0045, vib_rate=4.5,
                          attack=0.07, release=0.10, bright=0.55, seed=2300 + idx)

    play_melody(s, 4, root, HIRAJOSHI, [(0.0, 0, 4.0, 0.6), (4.0, 4, 1.8, 0.6), (6.0, 3, 1.5, 0.55)],
                fl_low, gain=0.20, legato=0.97)

    # Bell sparkles and gentle drum/bass pulses.
    for (bar, beat, midi, g) in ((0, 0.0, 74, 0.16), (2, 0.0, 82, 0.15), (4, 0.0, 84, 0.15),
                                 (5, 2.0, 81, 0.10), (6, 0.0, 79, 0.15), (6, 2.5, 84, 0.11)):
        s.add(bell(midi_to_hz(midi), 1.5, amp=g, decay=0.70, bright=0.60, metal=0.24), bar, beat, 1.0)

    tk = [taiko(amp=1.0, freq=58.0, decay=0.30, seed=2400 + i, hard=0.28, dur=0.8) for i in range(2)]
    sn = [shime(amp=1.0, tone=240.0, decay=0.040, seed=2410 + i, bright=0.55, dur=0.16) for i in range(2)]
    for bar in (0, 2, 4, 6):
        s.add(tk[(bar // 2) % 2], bar, 0.0, 0.44)
    s.add(tk[1], 3, 2.5, 0.23)
    s.add(tk[0], 5, 2.5, 0.23)
    s.add(tk[1], 7, 2.0, 0.25)
    for bar in (4, 5, 6, 7):
        s.add(sn[bar % 2], bar, 1.0, 0.15)
        s.add(sn[(bar + 1) % 2], bar, 3.0, 0.17)
    # Soft shaker 8ths only in the second half for lift.
    sh = [shaker(amp=1.0, seed=2420 + i, decay=0.04) for i in range(2)]
    for bar in range(4, 8):
        for e in range(8):
            s.add(sh[(bar + e) % 2], bar, e * 0.5, 0.08 if e % 2 else 0.10)

    return finalize_music(s.buf, s.name, drive=1.06, edge_ms=6.0)


def compose_bgm_ch1() -> np.ndarray:
    """竹林の月 (bamboo): flowing, airy D-yo pentatonic, 128 BPM, 16 bars (30 s)."""
    s = Song("bgm_ch1", 128.0, 16)
    root = 62  # D4; YO_SCALE gives D E G A B
    prog = ["D", "Bm", "G", "A"] * 4
    pads = {
        "D": [38, 45, 50, 54, 57],
        "Bm": [35, 42, 47, 50, 54],
        "G": [43, 50, 55, 59, 62],
        "A": [45, 52, 57, 62, 64],
    }
    roots = {"D": 38, "Bm": 35, "G": 43, "A": 33}

    for bar in range(16):
        ch = prog[bar]
        pad_bars(s, bar, 1, pads[ch], gain=0.275, cutoff=1700.0, attack=0.22, release=0.26,
                 detune=7.0, kind="air", seed=3000 + bar)

    # 8th-note bass groove; a touch lighter and rounder than the battle chapters.
    bass_offs = [0, 0, 0, 12, 0, 0, 7, 12]
    bass_vels = [1.0, 0.78, 0.86, 0.80, 0.95, 0.78, 0.86, 0.82]
    for bar in range(16):
        r = roots[prog[bar]]
        for i, (off, vel) in enumerate(zip(bass_offs, bass_vels)):
            dur = 0.90 * 0.5 * s.beat
            remain = s.dur - s.t(bar, i * 0.5) - 0.03
            if remain < 0.06:
                continue
            sig = bass_note(midi_to_hz(r + off), min(dur, remain), amp=0.385, cutoff=440.0,
                            wave_type="saw", sub=0.60, drive=1.0, attack=0.004, release=0.03,
                            decay=0.08, sustain=0.62)
            s.add(sig, bar, i * 0.5, vel)
        # 16th pickup into the next chord.
        if bar % 2 == 1:
            sig = bass_note(midi_to_hz(r + 12), 0.11, amp=0.24, cutoff=480.0, wave_type="saw",
                            sub=0.5, attack=0.003, release=0.02)
            s.add(sig, bar, 3.75, 0.85)

    # Koto arpeggios, 8th notes (flowing 6-note cells with accents).
    koto_pat = {
        "D": [62, 69, 74, 76, 74, 69, 74, 69],
        "Bm": [59, 66, 71, 74, 71, 66, 71, 66],
        "G": [55, 62, 67, 71, 74, 71, 67, 62],
        "A": [57, 64, 69, 74, 76, 74, 69, 64],
    }
    for bar in range(16):
        pat = list(koto_pat[prog[bar]])
        if bar % 4 == 3 and bar != 15:
            pat = [pat[0], pat[1], pat[2], pat[3], pat[4], pat[3], pat[2], pat[1]]
        render_koto_bar(s, bar, pat, 0.5, gain=0.31, t60=0.72, bright=0.84, damp=0.46, snap=0.22,
                        seed_base=3100, note_dur=0.60)
        # In the second half, a light 16th-note doubling sparkles above the 8ths.
        if bar >= 8:
            hi_pat = {k: [m + 12 for m in v] for k, v in koto_pat.items()}[prog[bar]]
            for step_i in (1, 3, 5, 7, 9, 11, 13, 15):
                m = hi_pat[(step_i // 2) % len(hi_pat)]
                remain = s.dur - s.t(bar, step_i * 0.25) - 0.03
                if remain < 0.07:
                    continue
                sig = ks_pluck(midi_to_hz(m), min(0.24, remain), amp=1.0, t60=0.28, bright=0.90,
                               damp=0.42, seed=3200 + bar * 41 + step_i, snap=0.28)
                s.add(sig, bar, step_i * 0.25, 0.115)

    # Shakuhachi-like lead flute (A / A' / B / B').
    def fl(f, dur, prev, idx):
        # Light portamento and a small grace scoop make the line feel blown.
        return flute_note(f, dur, amp=1.0, breath=0.17, vib=0.0064, vib_rate=5.2,
                          attack=0.030, release=0.055, bright=0.88, seed=3300 + idx, scoop=0.012)

    A = [
        (0.0, 3, 1.5, 0.95), (1.5, 4, 0.5, 0.8), (2.0, 5, 1.0, 0.9), (3.0, 6, 1.0, 0.86),
        (4.0, 5, 1.5, 0.9), (5.5, 4, 0.5, 0.8), (6.0, 3, 0.5, 0.82), (6.5, 4, 0.5, 0.82), (7.0, 5, 1.0, 0.88),
        (8.0, 6, 1.0, 0.9), (9.0, 5, 0.5, 0.82), (9.5, 4, 0.5, 0.82), (10.0, 5, 1.0, 0.88), (11.0, 4, 1.0, 0.84),
        (12.0, 3, 1.0, 0.86), (13.0, 4, 0.5, 0.8), (13.5, 3, 0.5, 0.8), (14.0, 1, 1.5, 0.86),
    ]
    A2 = [
        (0.0, 3, 0.5, 0.86), (0.5, 4, 0.5, 0.82), (1.0, 5, 1.0, 0.9), (2.0, 6, 0.5, 0.86), (2.5, 5, 0.5, 0.84), (3.0, 4, 1.0, 0.86),
        (4.0, 5, 1.5, 0.94), (5.5, 6, 0.5, 0.82), (6.0, 5, 0.5, 0.84), (6.5, 4, 0.5, 0.82), (7.0, 3, 0.5, 0.8), (7.5, 4, 0.5, 0.82),
        (8.0, 4, 1.0, 0.88), (9.0, 5, 0.5, 0.82), (9.5, 6, 0.5, 0.86), (10.0, 7, 1.0, 0.94), (11.0, 6, 1.0, 0.86),
        (12.0, 6, 0.5, 0.86), (12.5, 5, 0.5, 0.82), (13.0, 4, 0.5, 0.82), (13.5, 3, 0.5, 0.82), (14.0, 1, 1.5, 0.86),
    ]
    B = [
        (0.0, 5, 1.0, 0.94), (1.0, 6, 0.5, 0.84), (1.5, 7, 0.5, 0.86), (2.0, 8, 1.5, 0.98), (3.5, 7, 0.5, 0.84),
        (4.0, 8, 1.0, 0.96), (5.0, 7, 0.5, 0.84), (5.5, 6, 0.5, 0.84), (6.0, 5, 1.0, 0.9), (7.0, 6, 0.5, 0.84), (7.5, 5, 0.5, 0.82),
        (8.0, 7, 1.5, 0.96), (9.5, 6, 0.5, 0.82), (10.0, 5, 1.0, 0.9), (11.0, 4, 0.5, 0.82), (11.5, 5, 0.5, 0.84),
        (12.0, 6, 1.0, 0.9), (13.0, 5, 0.5, 0.84), (13.5, 4, 0.5, 0.82), (14.0, 3, 1.5, 0.9),
    ]
    B2 = [
        (0.0, 5, 0.5, 0.9), (0.5, 6, 0.5, 0.86), (1.0, 7, 0.5, 0.88), (1.5, 8, 0.5, 0.9), (2.0, 9, 1.0, 0.99), (3.0, 8, 0.5, 0.86), (3.5, 7, 0.5, 0.86),
        (4.0, 8, 1.0, 0.95), (5.0, 7, 0.5, 0.84), (5.5, 6, 0.5, 0.84), (6.0, 5, 0.5, 0.86), (6.5, 6, 0.5, 0.84), (7.0, 5, 0.5, 0.86), (7.5, 4, 0.5, 0.82),
        (8.0, 7, 1.0, 0.94), (9.0, 6, 0.5, 0.84), (9.5, 5, 0.5, 0.84), (10.0, 4, 0.5, 0.84), (10.5, 5, 0.5, 0.84), (11.0, 6, 1.0, 0.9),
        (12.0, 6, 0.5, 0.86), (12.5, 5, 0.5, 0.84), (13.0, 4, 0.5, 0.84), (13.5, 3, 0.5, 0.84), (14.0, 1, 1.0, 0.86),
    ]
    for bar, mel in ((0, A), (4, A2), (8, B), (12, B2)):
        play_melody(s, bar, root, YO_SCALE, mel, fl, gain=0.47, legato=0.91, echo=(0.5, 0.13))

    # Bell / glass sparkles at section starts.
    for (bar, beat, midi, g) in ((0, 0.0, 81, 0.11), (4, 0.0, 86, 0.095), (8, 0.0, 88, 0.11),
                                 (9, 2.5, 83, 0.08), (12, 0.0, 88, 0.11), (13, 2.5, 86, 0.085)):
        bd = min(0.9, s.dur - s.t(bar, beat) - 0.04)
        s.add(bell(midi_to_hz(midi), bd, amp=g, decay=0.38, bright=0.82, metal=0.34), bar, beat, 1.0)

    # Drums: driving taiko / shime-daiko groove with 16th shaker.
    tk_big = [taiko(amp=1.0, freq=61.0, decay=0.24, seed=3400 + i, hard=0.75, dur=0.55) for i in range(4)]
    tk_mid = [taiko(amp=1.0, freq=82.0, decay=0.15, seed=3410 + i, hard=0.6, dur=0.38) for i in range(3)]
    shm = [shime(amp=1.0, tone=262.0, decay=0.052, seed=3420 + i, bright=0.95, dur=0.18) for i in range(4)]
    shk = [shaker(amp=1.0, seed=3430 + i, decay=0.038, dur=0.10) for i in range(3)]
    for bar in range(16):
        fill = bar % 4 == 3
        # big taiko: don ... doko don ... doko
        s.add(tk_big[(bar * 2) % 4], bar, 0.0, 0.55)
        s.add(tk_mid[bar % 3], bar, 0.75, 0.335)
        s.add(tk_big[(bar * 2 + 1) % 4], bar, 1.5, 0.395)
        s.add(tk_big[(bar * 2 + 2) % 4], bar, 2.0, 0.49)
        s.add(tk_mid[(bar + 1) % 3], bar, 2.75, 0.325)
        s.add(tk_big[(bar * 2 + 3) % 4], bar, 3.5, 0.375)
        if bar >= 8:
            s.add(tk_mid[(bar + 2) % 3], bar, 3.0, 0.24)
        # shime backbeat with ghost notes
        s.add(shm[(bar + 1) % 4], bar, 1.0, 0.33)
        s.add(shm[(bar + 2) % 4], bar, 3.0, 0.345)
        s.add(shm[bar % 4], bar, 1.75, 0.135)
        s.add(shm[(bar + 3) % 4], bar, 2.5, 0.15)
        s.add(shm[(bar + 1) % 4], bar, 3.75, 0.14)
        # shaker 16ths
        for st in range(16):
            g = 0.072 if st % 4 == 0 else (0.060 if st % 2 == 0 else 0.042)
            s.add(shk[(bar + st) % 3], bar, st * 0.25, g)
        # Fill in the last beat of every 4th bar.
        if fill:
            for j, st in enumerate((3.0, 3.25, 3.5, 3.75)):
                s.add(shm[(bar + j) % 4], bar, st, 0.17 + 0.05 * j)
            s.add(tk_mid[bar % 3], bar, 3.25, 0.26)
            s.add(tk_big[bar % 4], bar, 3.75, 0.29)

    return finalize_music(s.buf, s.name, drive=1.10, edge_ms=6.0)


def compose_bgm_ch2() -> np.ndarray:
    """紅蓮の城門 (castle): D Phrygian war march, 140 BPM, 20 bars (34.29 s)."""
    s = Song("bgm_ch2", 140.0, 20)
    root = 62  # D4; PHRYGIAN gives D Eb F G A Bb C
    prog = ["D", "D", "D", "Eb", "D", "Cm", "D", "Eb", "D", "Cm",
            "Bb", "Cm", "D", "Eb", "D", "Eb", "D", "Cm", "Bb", "Eb"]
    bass_root = {"D": 38, "Eb": 39, "Cm": 36, "Bb": 34}
    pad_notes = {
        "D": [38, 50, 53, 57],
        "Eb": [39, 51, 55, 58],
        "Cm": [36, 48, 51, 55],
        "Bb": [34, 46, 50, 53, 58],
    }
    brass_notes = {
        "D": [50, 57, 62, 65],
        "Eb": [51, 58, 63, 67],
        "Cm": [48, 55, 60, 63, 67],
        "Bb": [46, 53, 58, 62, 65],
    }

    for bar in range(20):
        ch = prog[bar]
        pad_bars(s, bar, 1, pad_notes[ch], gain=0.23, cutoff=1150.0, attack=0.10, release=0.16,
                 detune=6.0, nh=5, seed=3500 + bar)

    # Bass ostinato: heavy 8ths, doubling to 16th chugging in the A'' climax.
    offs8 = [0, 0, 12, 0, 0, 0, 12, 7]
    vels8 = [1.0, 0.78, 0.84, 0.78, 0.94, 0.78, 0.86, 0.84]
    for bar in range(20):
        r = bass_root[prog[bar]]
        if 14 <= bar <= 17:
            for st in range(16):
                beat = st * 0.25
                off = 12 if st in (10, 14) else (7 if st == 15 else 0)
                vel = (1.0 if st % 4 == 0 else 0.76) * (0.92 if st % 2 else 1.0)
                remain = s.dur - s.t(bar, beat) - 0.02
                if remain < 0.05:
                    continue
                sig = bass_note(midi_to_hz(r + off), min(0.21, remain), amp=0.47, cutoff=520.0,
                                wave_type="saw", sub=0.55, drive=1.25, attack=0.003, release=0.02,
                                decay=0.06, sustain=0.60)
                s.add(sig, bar, beat, vel)
        else:
            for i, (off, vel) in enumerate(zip(offs8, vels8)):
                remain = s.dur - s.t(bar, i * 0.5) - 0.03
                if remain < 0.06:
                    continue
                sig = bass_note(midi_to_hz(r + off), min(0.92 * 0.5 * s.beat, remain), amp=0.48,
                                cutoff=500.0, wave_type="saw", sub=0.58, drive=1.2, attack=0.004,
                                release=0.028, decay=0.07, sustain=0.62)
                s.add(sig, bar, i * 0.5, vel)

    # Brass stabs (square/saw section).
    def stab(bar: int, beat: float, ch: str, db: float, g: float) -> None:
        dur = max(0.08, db * s.beat * 0.9)
        remain = s.dur - s.t(bar, beat) - 0.04
        if remain < 0.08:
            return
        notes = [midi_to_hz(m) for m in brass_notes[ch]]
        sig = brass_chord(notes, min(dur, remain), amp=1.0, cutoff=2350.0, attack=0.010,
                          release=0.045, drive=1.45, seed=3600 + bar * 17 + int(beat * 4))
        s.add(sig, bar, beat, g * 1.2)

    for bar in range(20):
        ch = prog[bar]
        if bar in (0, 1):
            hits = [(0.0, 0.42, 0.27), (0.75, 0.20, 0.19), (1.5, 0.34, 0.25), (2.0, 0.42, 0.27),
                    (2.75, 0.20, 0.19), (3.0, 0.30, 0.24), (3.5, 0.24, 0.22)]
        elif 2 <= bar <= 5:
            hits = [(0.0, 0.42, 0.26), (1.5, 0.22, 0.20), (2.5, 0.26, 0.22)]
        elif 6 <= bar <= 9:
            hits = [(0.0, 0.42, 0.26), (0.75, 0.20, 0.18), (1.5, 0.22, 0.21), (2.5, 0.24, 0.22), (3.25, 0.20, 0.19)]
        elif 10 <= bar <= 13:
            hits = [(0.0, 0.55, 0.27), (2.5, 0.28, 0.22)]
        elif 14 <= bar <= 17:
            hits = [(0.0, 0.40, 0.27), (0.75, 0.20, 0.19), (1.5, 0.24, 0.22), (2.0, 0.38, 0.25),
                    (2.75, 0.20, 0.19), (3.5, 0.24, 0.23)]
        else:
            hits = [(0.0, 0.42, 0.26), (1.5, 0.22, 0.21), (2.5, 0.26, 0.23)]
        for beat, db, g in hits:
            stab(bar, beat, ch, db, g)

    # Aggressive saw/square lead.
    def lead(f, dur, prev, idx):
        pf = prev if (prev is not None and dur > 0.22) else f * 0.992
        return wail_lead(f, dur, amp=1.0, prev_freq=pf, vib=0.0048, vib_rate=5.9, cutoff=2800.0,
                         breath=0.0, drive=2.0, attack=0.009, release=0.040, seed=3700 + idx,
                         scoop=0.012, glide_time=0.024, vib_delay=0.16)

    riffA = [
        (0.0, 7, 0.75, 0.98), (0.75, 7, 0.25, 0.74), (1.0, 8, 0.5, 0.88), (1.5, 7, 0.5, 0.86),
        (2.0, 6, 0.5, 0.86), (2.5, 7, 0.5, 0.90), (3.0, 4, 0.5, 0.84),
        (4.0, 5, 0.5, 0.86), (4.5, 6, 0.5, 0.84), (5.0, 7, 0.5, 0.88), (5.5, 8, 0.5, 0.9),
        (6.0, 7, 0.5, 0.86), (6.5, 6, 0.5, 0.84), (7.0, 5, 0.5, 0.86), (7.5, 3, 0.5, 0.82),
        (8.0, 7, 0.5, 0.9), (8.5, 9, 0.5, 0.9), (9.0, 8, 0.5, 0.88), (9.5, 7, 0.5, 0.86),
        (10.0, 6, 0.5, 0.86), (10.5, 5, 0.5, 0.84), (11.0, 4, 0.5, 0.84), (11.5, 5, 0.5, 0.86),
        (12.0, 6, 1.0, 0.92), (13.0, 8, 0.5, 0.88), (13.5, 7, 0.5, 0.86), (14.0, 6, 0.5, 0.86),
        (14.5, 5, 0.5, 0.84), (15.0, 3, 1.0, 0.9),
    ]
    riffA2 = [
        (0.0, 7, 0.25, 0.92), (0.25, 7, 0.25, 0.78), (0.5, 8, 0.25, 0.84), (0.75, 7, 0.25, 0.8),
        (1.0, 6, 0.5, 0.86), (1.5, 7, 0.5, 0.88), (2.0, 9, 0.5, 0.92), (2.5, 8, 0.5, 0.88),
        (3.0, 7, 0.5, 0.88), (3.5, 4, 0.5, 0.84),
        (4.0, 5, 0.5, 0.86), (4.5, 6, 0.5, 0.86), (5.0, 7, 0.5, 0.88), (5.5, 8, 0.5, 0.90),
        (6.0, 9, 0.5, 0.94), (6.5, 8, 0.5, 0.88), (7.0, 7, 0.5, 0.88), (7.5, 5, 0.5, 0.84),
        (8.0, 4, 0.5, 0.86), (8.5, 7, 0.5, 0.90), (9.0, 9, 0.5, 0.94), (9.5, 11, 0.5, 0.98),
        (10.0, 10, 0.5, 0.94), (10.5, 9, 0.5, 0.90), (11.0, 8, 0.5, 0.88), (11.5, 7, 0.5, 0.86),
        (12.0, 6, 0.5, 0.86), (12.5, 8, 0.5, 0.90), (13.0, 7, 0.5, 0.88), (13.5, 6, 0.5, 0.86),
        (14.0, 3, 0.5, 0.86), (14.5, 6, 0.5, 0.88), (15.0, 8, 0.5, 0.92), (15.5, 7, 0.5, 0.88),
    ]
    riffB = [
        (0.0, 9, 1.5, 0.98), (1.5, 7, 0.5, 0.86), (2.0, 5, 1.0, 0.9), (3.0, 7, 0.5, 0.86), (3.5, 9, 0.5, 0.9),
        (4.0, 8, 1.0, 0.92), (5.0, 7, 0.5, 0.86), (5.5, 6, 0.5, 0.84), (6.0, 3, 1.0, 0.86), (7.0, 6, 1.0, 0.88),
        (8.0, 7, 1.5, 0.96), (9.5, 9, 0.5, 0.88), (10.0, 11, 1.0, 0.98), (11.0, 10, 0.5, 0.9), (11.5, 9, 0.5, 0.88),
        (12.0, 8, 1.5, 0.96), (13.5, 7, 0.5, 0.86), (14.0, 6, 0.5, 0.86), (14.5, 5, 0.5, 0.84), (15.0, 3, 1.0, 0.88),
    ]
    riffA3 = [
        (0.0, 7, 0.5, 0.94), (0.5, 7, 0.25, 0.78), (0.75, 7, 0.25, 0.78), (1.0, 8, 0.5, 0.88), (1.5, 7, 0.5, 0.86),
        (2.0, 6, 0.5, 0.86), (2.5, 7, 0.5, 0.90), (3.0, 4, 0.5, 0.84), (3.5, 6, 0.5, 0.88),
        (4.0, 5, 0.5, 0.86), (4.5, 6, 0.5, 0.86), (5.0, 7, 0.5, 0.88), (5.5, 8, 0.5, 0.90),
        (6.0, 9, 0.5, 0.94), (6.5, 8, 0.5, 0.88), (7.0, 7, 0.5, 0.88), (7.5, 6, 0.5, 0.84),
        (8.0, 7, 0.5, 0.92), (8.5, 9, 0.5, 0.92), (9.0, 11, 0.5, 0.98), (9.5, 10, 0.5, 0.92),
        (10.0, 9, 0.5, 0.90), (10.5, 8, 0.5, 0.86), (11.0, 7, 0.5, 0.88), (11.5, 8, 0.5, 0.90),
        (12.0, 6, 0.5, 0.88), (12.5, 8, 0.5, 0.90), (13.0, 7, 0.5, 0.88), (13.5, 6, 0.5, 0.86),
        (14.0, 5, 0.5, 0.86), (14.5, 6, 0.5, 0.88), (15.0, 7, 0.5, 0.90), (15.5, 8, 0.5, 0.92),
    ]
    riffT = [
        (0.0, 9, 0.5, 0.95), (0.5, 7, 0.5, 0.86), (1.0, 5, 1.0, 0.9), (3.0, 3, 0.5, 0.84), (3.5, 5, 0.5, 0.88),
        (4.0, 8, 0.5, 0.94), (4.5, 10, 0.5, 0.94), (5.0, 9, 0.5, 0.92), (5.5, 8, 0.5, 0.88), (6.0, 7, 0.5, 0.88),
        (6.5, 6, 0.5, 0.86), (7.0, 5, 0.5, 0.86), (7.5, 0, 0.5, 0.0),
    ]
    riffT = [n for n in riffT if n[3] > 0.0]
    echo = (0.75, 0.13)
    play_melody(s, 2, root, PHRYGIAN, riffA, lead, gain=0.395, legato=0.92, echo=echo)
    play_melody(s, 6, root, PHRYGIAN, riffA2, lead, gain=0.395, legato=0.92, echo=echo)
    play_melody(s, 10, root, PHRYGIAN, riffB, lead, gain=0.405, legato=0.93, echo=echo)
    play_melody(s, 14, root, PHRYGIAN, riffA3, lead, gain=0.405, legato=0.92, echo=echo)
    play_melody(s, 18, root, PHRYGIAN, riffT, lead, gain=0.39, legato=0.92, echo=echo)

    # Heavy war-march drums.
    tk_big = [taiko(amp=1.0, freq=56.0, decay=0.27, seed=3800 + i, hard=0.86, dur=0.62) for i in range(5)]
    tk_mid = [taiko(amp=1.0, freq=78.0, decay=0.16, seed=3810 + i, hard=0.72, dur=0.40) for i in range(4)]
    snr = [snare(amp=1.0, seed=3820 + i, decay=0.090, tone=190.0, bright=1.0, dur=0.24) for i in range(4)]
    kck = [kick(amp=1.0, f0=122.0, f1=45.0, decay=0.15, seed=3830 + i, click=0.35, dur=0.28) for i in range(3)]
    hts = [hat(amp=1.0, seed=3840 + i, decay=0.022, dur=0.08) for i in range(3)]
    hto = [hat(amp=1.0, seed=3850 + i, decay=0.075, open_hat=True, dur=0.26) for i in range(2)]
    csh = [crash(amp=1.0, seed=3860 + i, decay=0.36, dur=0.95) for i in range(2)]

    for bar in range(20):
        # Big taiko war pattern.
        big_hits = [(0.0, 0.68), (1.5, 0.44), (2.0, 0.62), (2.5, 0.48), (3.5, 0.44)]
        for j, (bt, g) in enumerate(big_hits):
            s.add(tk_big[(bar + j) % 5], bar, bt, g)
        for j, (bt, g) in enumerate(((0.75, 0.38), (1.75, 0.32), (2.75, 0.34), (3.25, 0.30))):
            s.add(tk_mid[(bar + j) % 4], bar, bt, g)
        # Backbeat
        s.add(snr[(bar + 1) % 4], bar, 1.0, 0.38)
        s.add(snr[(bar + 2) % 4], bar, 3.0, 0.42)
        s.add(snr[bar % 4], bar, 1.75, 0.14)
        s.add(snr[(bar + 3) % 4], bar, 2.75, 0.15)
        s.add(snr[(bar + 1) % 4], bar, 3.75, 0.16)
        # Low kick layer and driving 16th hats.
        s.add(kck[(bar + 1) % 3], bar, 0.0, 0.34)
        s.add(kck[(bar + 2) % 3], bar, 2.0, 0.30)
        for st in range(16):
            g = 0.085 if st % 4 == 0 else (0.068 if st % 2 == 0 else 0.050)
            s.add(hts[(bar + st) % 3], bar, st * 0.25, g)
        if bar % 2 == 1:
            s.add(hto[bar % 2], bar, 3.5, 0.09)
        # Crashes at section starts.
        if bar in (2, 6, 10, 14, 18):
            cd = min(0.95, s.dur - s.t(bar, 0.0) - 0.05)
            s.add(csh[(bar // 4) % 2], bar, 0.0, 0.15)
        # Snare / taiko fills at phrase ends.
        if bar in (1, 5, 9, 13, 17, 19):
            for j, st in enumerate((3.0, 3.25, 3.5, 3.75)):
                s.add(snr[(bar + j) % 4], bar, st, 0.22 + 0.055 * j)
            s.add(tk_mid[bar % 4], bar, 3.25, 0.34)
            if bar != 19:
                s.add(tk_big[bar % 5], bar, 3.75, 0.40)
            else:
                s.add(tk_big[1], bar, 3.5, 0.38)

    return finalize_music(s.buf, s.name, drive=1.12, edge_ms=6.0)


def compose_bgm_ch3() -> np.ndarray:
    """氷刃の谷 (ice): glassy E-Dorian, 136 BPM, 16 bars (28.24 s)."""
    s = Song("bgm_ch3", 136.0, 16)
    root = 64  # E4; DORIAN gives E F# G A B C# D
    prog = ["Em", "A", "Bm", "D"] * 4
    bass_root = {"Em": 40, "A": 45, "Bm": 47, "D": 38}
    pad_notes = {
        "Em": [40, 47, 52, 55, 59, 64],
        "A": [45, 52, 57, 61, 64, 69],
        "Bm": [47, 54, 59, 62, 66, 71],
        "D": [38, 45, 50, 54, 57, 62],
    }
    for bar in range(16):
        ch = prog[bar]
        pad_bars(s, bar, 1, pad_notes[ch], gain=0.23, cutoff=2500.0, attack=0.22, release=0.30,
                 detune=8.0, kind="air", seed=4000 + bar)

    # Soft round bass, 8th pulses with an octave lift.
    offs = [0, 0, 12, 0, 0, 0, 12, 7]
    vels = [0.96, 0.72, 0.80, 0.74, 0.92, 0.72, 0.82, 0.80]
    for bar in range(16):
        r = bass_root[prog[bar]]
        for i, (off, vel) in enumerate(zip(offs, vels)):
            remain = s.dur - s.t(bar, i * 0.5) - 0.03
            if remain < 0.06:
                continue
            sig = bass_note(midi_to_hz(r + off), min(0.88 * 0.5 * s.beat, remain), amp=0.37,
                            cutoff=400.0, wave_type="saw", sub=0.66, drive=1.0, attack=0.005,
                            release=0.03, decay=0.08, sustain=0.64)
            s.add(sig, bar, i * 0.5, vel)
        if bar % 4 == 3:
            sig = bass_note(midi_to_hz(r + 12), 0.11, amp=0.23, cutoff=460.0, wave_type="saw",
                            sub=0.5, attack=0.003, release=0.02)
            s.add(sig, bar, 3.75, 0.85)

    # Celesta / glass-bell arpeggios: 8ths for the intro, 16ths afterwards.
    arps = {
        "Em": [64, 71, 76, 79, 83, 79, 76, 71, 76, 79, 83, 86, 83, 79, 76, 71],
        "A": [69, 76, 81, 85, 88, 85, 81, 76, 81, 85, 88, 85, 81, 76, 81, 85],
        "Bm": [71, 78, 83, 86, 90, 86, 83, 78, 83, 86, 90, 86, 83, 78, 83, 86],
        "D": [62, 69, 74, 78, 81, 86, 81, 78, 74, 78, 81, 86, 81, 78, 74, 69],
    }
    for bar in range(16):
        pat = arps[prog[bar]]
        steps = range(0, 16, 2) if bar < 4 else range(16)
        for st in steps:
            remain = s.dur - s.t(bar, st * 0.25) - 0.03
            if remain < 0.08:
                continue
            m = pat[st]
            vel = 0.94 if st % 4 == 0 else (0.78 if st % 2 == 0 else 0.62)
            nd = min(0.44, remain)
            sig = bell(midi_to_hz(m), nd, amp=1.0, decay=0.235, bright=0.82, metal=0.38, attack=0.002)
            s.add(sig, bar, st * 0.25, (0.20 if bar < 4 else 0.185) * vel)

    # Ice lead: pure glassy tone with a soft crystalline onset.
    def ice_lead(f, dur, prev, idx):
        fl = flute_note(f, dur, amp=0.85, breath=0.075, vib=0.0052, vib_rate=5.4, attack=0.020,
                        release=0.062, bright=0.58, seed=4100 + idx, scoop=0.004)
        bd = min(dur, max(0.24, dur * 0.85))
        bl = bell(f, bd, amp=0.55, decay=min(0.34, max(0.18, dur * 0.55)), bright=0.74, metal=0.24, attack=0.003)
        m = max(len(fl), len(bl))
        out = np.zeros(m, dtype=np.float64)
        out[: len(fl)] += fl
        out[: len(bl)] += bl
        return out

    A = [
        (0.0, 4, 1.0, 0.94), (1.0, 6, 0.5, 0.84), (1.5, 7, 0.5, 0.86), (2.0, 8, 1.5, 0.97), (3.5, 7, 0.5, 0.84),
        (4.0, 5, 1.5, 0.94), (5.5, 4, 0.5, 0.84), (6.0, 3, 1.0, 0.9), (7.0, 2, 0.5, 0.82), (7.5, 3, 0.5, 0.84),
        (8.0, 8, 1.0, 0.94), (9.0, 7, 0.5, 0.84), (9.5, 6, 0.5, 0.84), (10.0, 4, 1.0, 0.9), (11.0, 6, 0.5, 0.84), (11.5, 7, 0.5, 0.86),
        (12.0, 6, 1.5, 0.94), (13.5, 5, 0.5, 0.84), (14.0, 4, 1.0, 0.9), (15.0, 3, 0.5, 0.82), (15.5, 1, 0.5, 0.82),
    ]
    A2 = [
        (0.0, 4, 0.5, 0.88), (0.5, 6, 0.5, 0.84), (1.0, 7, 0.5, 0.86), (1.5, 8, 0.5, 0.88), (2.0, 9, 1.0, 0.96), (3.0, 8, 0.5, 0.86), (3.5, 7, 0.5, 0.86),
        (4.0, 7, 0.5, 0.86), (4.5, 5, 0.5, 0.84), (5.0, 4, 0.5, 0.84), (5.5, 5, 0.5, 0.86), (6.0, 7, 1.0, 0.92), (7.0, 6, 0.5, 0.86), (7.5, 5, 0.5, 0.84),
        (8.0, 6, 0.5, 0.86), (8.5, 8, 0.5, 0.88), (9.0, 7, 0.5, 0.86), (9.5, 6, 0.5, 0.84), (10.0, 4, 1.0, 0.9), (11.0, 6, 0.5, 0.84), (11.5, 7, 0.5, 0.86),
        (12.0, 8, 1.0, 0.94), (13.0, 7, 0.5, 0.84), (13.5, 6, 0.5, 0.84), (14.0, 5, 0.5, 0.86), (14.5, 4, 0.5, 0.84), (15.0, 3, 1.0, 0.88),
    ]
    B = [
        (0.0, 7, 1.0, 0.94), (1.0, 8, 0.5, 0.86), (1.5, 9, 0.5, 0.88), (2.0, 11, 1.5, 0.99), (3.5, 10, 0.5, 0.88),
        (4.0, 10, 1.0, 0.95), (5.0, 9, 0.5, 0.86), (5.5, 8, 0.5, 0.86), (6.0, 7, 1.0, 0.92), (7.0, 5, 0.5, 0.84), (7.5, 7, 0.5, 0.86),
        (8.0, 8, 1.5, 0.96), (9.5, 7, 0.5, 0.84), (10.0, 6, 0.5, 0.86), (10.5, 4, 0.5, 0.84), (11.0, 6, 0.5, 0.86), (11.5, 7, 0.5, 0.86),
        (12.0, 6, 0.5, 0.86), (12.5, 7, 0.5, 0.86), (13.0, 8, 0.5, 0.88), (13.5, 10, 0.5, 0.92), (14.0, 8, 1.0, 0.94), (15.0, 7, 0.5, 0.86), (15.5, 6, 0.5, 0.84),
    ]
    B2 = [
        (0.0, 4, 0.5, 0.9), (0.5, 7, 0.5, 0.86), (1.0, 8, 0.5, 0.88), (1.5, 9, 0.5, 0.9), (2.0, 11, 1.0, 0.99), (3.0, 10, 0.5, 0.9), (3.5, 9, 0.5, 0.88),
        (4.0, 10, 0.5, 0.92), (4.5, 9, 0.5, 0.86), (5.0, 8, 0.5, 0.86), (5.5, 7, 0.5, 0.86), (6.0, 5, 0.5, 0.86), (6.5, 7, 0.5, 0.88), (7.0, 8, 0.5, 0.9), (7.5, 9, 0.5, 0.92),
        (8.0, 8, 0.5, 0.92), (8.5, 7, 0.5, 0.86), (9.0, 6, 0.5, 0.86), (9.5, 5, 0.5, 0.86), (10.0, 4, 0.5, 0.86), (10.5, 6, 0.5, 0.86), (11.0, 8, 0.5, 0.88), (11.5, 7, 0.5, 0.86),
        (12.0, 6, 0.5, 0.88), (12.5, 8, 0.5, 0.9), (13.0, 7, 0.5, 0.86), (13.5, 6, 0.5, 0.86), (14.0, 4, 1.0, 0.92),
    ]
    for bar, mel in ((0, A), (4, A2), (8, B), (12, B2)):
        play_melody(s, bar, root, DORIAN, mel, ice_lead, gain=0.42, legato=0.90, echo=(0.5, 0.15))

    # Crystalline accents and airy frost swells at section starts.
    for (bar, beat, midi, g) in ((0, 0.0, 100, 0.095), (4, 0.0, 100, 0.085), (8, 0.0, 102, 0.095),
                                 (12, 0.0, 102, 0.09), (14, 2.0, 104, 0.07)):
        bd = min(0.8, s.dur - s.t(bar, beat) - 0.04)
        s.add(bell(midi_to_hz(midi), bd, amp=g, decay=0.32, bright=0.85, metal=0.4), bar, beat, 1.0)
    for bar in (4, 8, 12):
        wd = min(0.95, s.dur - s.t(bar, 0.0) - 0.04)
        sw = noise_sweep(wd, 3600.0, 8800.0, seed=4200 + bar, sigma=0.26, bands=6)
        s.add(fade_edges(sw, 30.0, 60.0), bar, 0.0, 0.07)

    # Crisp, light percussion: kick, snare+clap backbeat, rim ghosts, 16th shaker.
    kck = [kick(amp=1.0, f0=118.0, f1=48.0, decay=0.135, seed=4300 + i, click=0.42, dur=0.25) for i in range(4)]
    snr = [snare(amp=1.0, seed=4310 + i, decay=0.078, tone=215.0, bright=1.25, dur=0.20) for i in range(4)]
    clp = [clap(amp=1.0, seed=4320 + i, dur=0.20) for i in range(3)]
    rms = [rim(amp=1.0, seed=4330 + i, dur=0.07) for i in range(3)]
    shk = [shaker(amp=1.0, seed=4340 + i, decay=0.036, dur=0.095) for i in range(4)]
    hto = [hat(amp=1.0, seed=4350 + i, decay=0.085, open_hat=True, dur=0.28) for i in range(2)]
    csh = [crash(amp=1.0, seed=4360 + i, decay=0.42, dur=1.0) for i in range(2)]
    for bar in range(16):
        s.add(kck[bar % 4], bar, 0.0, 0.52)
        s.add(kck[(bar + 1) % 4], bar, 1.5, 0.35)
        s.add(kck[(bar + 2) % 4], bar, 2.0, 0.47)
        s.add(kck[(bar + 3) % 4], bar, 3.5, 0.31)
        s.add(snr[bar % 4], bar, 1.0, 0.33)
        s.add(clp[bar % 3], bar, 1.0, 0.14)
        s.add(snr[(bar + 2) % 4], bar, 3.0, 0.36)
        s.add(clp[(bar + 1) % 3], bar, 3.0, 0.16)
        for bt, g, i in ((0.75, 0.13, 0), (1.75, 0.11, 1), (2.75, 0.13, 2), (3.75, 0.11, 0)):
            s.add(rms[(bar + i) % 3], bar, bt, g)
        for st in range(16):
            g = 0.088 if st % 4 == 0 else (0.068 if st % 2 == 0 else 0.048)
            s.add(shk[(bar + st) % 4], bar, st * 0.25, g)
        if bar >= 4 and bar % 2 == 0:
            s.add(hto[bar % 2], bar, 1.75, 0.085)
        if bar in (4, 8, 12):
            s.add(csh[(bar // 4) % 2], bar, 0.0, 0.11)
        if bar % 4 == 3:
            for j, st in enumerate((3.0, 3.25, 3.5, 3.75)):
                s.add(snr[(bar + j) % 4], bar, st, 0.17 + 0.055 * j)
                s.add(rms[(bar + j) % 3], bar, st, 0.09 + 0.02 * j)
            s.add(kck[(bar + 1) % 4], bar, 3.25, 0.28)

    return finalize_music(s.buf, s.name, drive=1.09, edge_ms=6.0)


def compose_bgm_ch4() -> np.ndarray:
    """雷鳴の楼閣 (storm): urgent A-minor pentatonic rock, 152 BPM, 20 bars (31.58 s)."""
    s = Song("bgm_ch4", 152.0, 20)
    root = 69  # A4; MINOR_PENTA gives A C D E G
    prog = ["Am", "F", "C", "G"] * 4 + ["F", "G", "Am", "G"]
    bass_root = {"Am": 33, "F": 29, "C": 36, "G": 31}
    pad_notes = {
        "Am": [33, 45, 52, 57, 60],
        "F": [29, 41, 48, 53, 57, 60],
        "C": [36, 43, 48, 52, 55, 60],
        "G": [31, 43, 50, 55, 59, 62],
    }
    for bar in range(20):
        ch = prog[bar]
        pad_bars(s, bar, 1, pad_notes[ch], gain=0.25, cutoff=1500.0, attack=0.09, release=0.16,
                 detune=7.0, nh=5, seed=5000 + bar)

    # Chugging 16th-note bass.
    chug_off = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 12, 0, 0, 12, 0]
    chug_vel = [1.0, 0.70, 0.80, 0.70, 0.95, 0.70, 0.80, 0.70,
                0.98, 0.70, 0.80, 0.86, 0.95, 0.70, 0.86, 0.80]
    for bar in range(20):
        r = bass_root[prog[bar]]
        for st in range(16):
            remain = s.dur - s.t(bar, st * 0.25) - 0.018
            if remain < 0.05:
                continue
            sig = bass_note(midi_to_hz(r + chug_off[st]), min(0.88 * 0.25 * s.beat, remain),
                            amp=0.44, cutoff=560.0, wave_type="saw", sub=0.55, drive=1.45,
                            attack=0.003, release=0.018, decay=0.05, sustain=0.58)
            s.add(sig, bar, st * 0.25, chug_vel[st])

    # Sharp 16th-note saw arpeggios (8ths in the first four bars).
    arps = {
        "Am": [69, 72, 76, 81, 84, 81, 76, 72],
        "F": [65, 69, 72, 77, 81, 84, 81, 77],
        "C": [67, 72, 76, 79, 84, 88, 84, 79],
        "G": [67, 71, 74, 79, 83, 86, 83, 79],
    }
    for bar in range(20):
        pat = arps[prog[bar]]
        bar_s = s.t(bar, 0.0)
        steps = range(0, 16, 2) if bar < 4 else range(16)
        for st in steps:
            remain = s.dur - s.t(bar, st * 0.25) - 0.02
            if remain < 0.06:
                continue
            m = pat[(st // 2) % 8] if st % 2 == 0 else pat[(st // 2 + 4) % 8] + 12
            vel = 0.95 if st % 4 == 0 else (0.78 if st % 2 == 0 else 0.64)
            nd = min(0.10, remain)
            sig = glass_pluck(midi_to_hz(m), nd, amp=1.0, decay=0.052, bright=0.80, drive=1.15)
            s.add(sig, bar, st * 0.25, (0.24 if bar < 4 else 0.22) * vel)

    # Aggressive lead with fast runs.
    def lead(f, dur, prev, idx):
        pf = prev if (prev is not None and dur > 0.20) else f * 0.994
        return wail_lead(f, dur, amp=1.0, prev_freq=pf, vib=0.0042, vib_rate=6.1, cutoff=3000.0,
                         breath=0.0, drive=2.15, attack=0.008, release=0.034, seed=5100 + idx,
                         scoop=0.010, glide_time=0.020, vib_delay=0.15)

    A = [
        (0.0, 0, 0.5, 0.96), (0.5, 0, 0.25, 0.74), (0.75, 1, 0.25, 0.80), (1.0, 2, 0.25, 0.82), (1.25, 3, 0.25, 0.84),
        (1.5, 2, 0.5, 0.86), (2.0, 1, 0.5, 0.84), (2.5, 0, 0.5, 0.86), (3.0, 1, 0.5, 0.86), (3.5, 2, 0.5, 0.88),
        (4.0, 3, 0.5, 0.94), (4.5, 3, 0.25, 0.74), (4.75, 2, 0.25, 0.78), (5.0, 1, 0.5, 0.84), (5.5, 0, 0.5, 0.86),
        (6.0, 1, 0.5, 0.86), (6.5, 2, 0.5, 0.88), (7.0, 3, 0.5, 0.92), (7.5, 2, 0.5, 0.88),
        (8.0, 4, 0.5, 0.95), (8.5, 3, 0.25, 0.76), (8.75, 2, 0.25, 0.80), (9.0, 1, 0.5, 0.84), (9.5, 2, 0.5, 0.88),
        (10.0, 3, 0.5, 0.90), (10.5, 4, 0.5, 0.93), (11.0, 3, 0.5, 0.88), (11.5, 2, 0.5, 0.86),
        (12.0, 2, 0.5, 0.90), (12.5, 2, 0.25, 0.74), (12.75, 3, 0.25, 0.80), (13.0, 4, 0.5, 0.90), (13.5, 3, 0.5, 0.88),
        (14.0, 2, 0.5, 0.86), (14.5, 1, 0.5, 0.84), (15.0, 0, 0.5, 0.86), (15.5, 1, 0.5, 0.86),
    ]
    A2 = [
        (0.0, 0, 0.25, 0.88), (0.25, 1, 0.25, 0.80), (0.5, 2, 0.25, 0.82), (0.75, 3, 0.25, 0.86), (1.0, 4, 0.5, 0.94),
        (1.5, 3, 0.25, 0.80), (1.75, 2, 0.25, 0.82), (2.0, 1, 0.5, 0.86), (2.5, 2, 0.5, 0.88), (3.0, 3, 0.5, 0.90), (3.5, 1, 0.5, 0.86),
        (4.0, 0, 0.5, 0.88), (4.5, 1, 0.5, 0.84), (5.0, 3, 0.5, 0.90), (5.5, 3, 0.25, 0.78), (5.75, 2, 0.25, 0.80),
        (6.0, 1, 0.5, 0.86), (6.5, 2, 0.5, 0.88), (7.0, 3, 0.5, 0.90), (7.5, 2, 0.25, 0.80), (7.75, 1, 0.25, 0.80),
        (8.0, 4, 0.5, 0.94), (8.5, 4, 0.25, 0.78), (8.75, 3, 0.25, 0.82), (9.0, 2, 0.25, 0.80), (9.25, 3, 0.25, 0.84),
        (9.5, 4, 0.5, 0.90), (10.0, 5, 0.5, 0.95), (10.5, 4, 0.5, 0.90), (11.0, 3, 0.5, 0.88), (11.5, 2, 0.5, 0.86),
        (12.0, 2, 0.5, 0.88), (12.5, 3, 0.25, 0.80), (12.75, 2, 0.25, 0.80), (13.0, 1, 0.25, 0.80), (13.25, 2, 0.25, 0.82),
        (13.5, 3, 0.5, 0.88), (14.0, 4, 0.5, 0.92), (14.5, 5, 0.5, 0.95), (15.0, 4, 0.5, 0.90), (15.5, 3, 0.5, 0.88),
    ]
    B = [
        (0.0, 5, 1.0, 0.97), (1.0, 4, 0.5, 0.86), (1.5, 3, 0.5, 0.86), (2.0, 2, 0.5, 0.84), (2.5, 1, 0.5, 0.84), (3.0, 2, 0.5, 0.86), (3.5, 3, 0.5, 0.88),
        (4.0, 3, 0.5, 0.88), (4.5, 4, 0.5, 0.90), (5.0, 5, 1.0, 0.98), (6.0, 4, 0.5, 0.88), (6.5, 3, 0.5, 0.86), (7.0, 2, 0.5, 0.84), (7.5, 3, 0.5, 0.88),
        (8.0, 5, 1.5, 0.99), (9.5, 4, 0.5, 0.88), (10.0, 3, 0.5, 0.86), (10.5, 2, 0.5, 0.86), (11.0, 1, 0.5, 0.84), (11.5, 0, 0.5, 0.84),
        (12.0, 1, 0.25, 0.86), (12.25, 2, 0.25, 0.82), (12.5, 3, 0.25, 0.84), (12.75, 2, 0.25, 0.82), (13.0, 1, 0.5, 0.86), (13.5, 2, 0.5, 0.88),
        (14.0, 3, 0.5, 0.90), (14.5, 4, 0.5, 0.92), (15.0, 3, 0.5, 0.88), (15.5, 1, 0.5, 0.86),
    ]
    C = [
        (0.0, 0, 0.25, 0.90), (0.25, 1, 0.25, 0.80), (0.5, 2, 0.25, 0.82), (0.75, 3, 0.25, 0.86), (1.0, 5, 0.5, 0.95),
        (1.5, 3, 0.25, 0.82), (1.75, 2, 0.25, 0.82), (2.0, 1, 0.25, 0.84), (2.25, 2, 0.25, 0.84), (2.5, 3, 0.5, 0.90),
        (3.0, 2, 0.5, 0.88), (3.5, 1, 0.5, 0.86),
        (4.0, 3, 0.5, 0.92), (4.5, 2, 0.25, 0.80), (4.75, 3, 0.25, 0.82), (5.0, 1, 0.5, 0.86), (5.5, 0, 0.5, 0.86),
        (6.0, 1, 0.25, 0.82), (6.25, 2, 0.25, 0.84), (6.5, 3, 0.5, 0.90), (7.0, 2, 0.5, 0.88), (7.5, 1, 0.5, 0.86),
        (8.0, 4, 0.5, 0.94), (8.5, 3, 0.25, 0.82), (8.75, 2, 0.25, 0.82), (9.0, 1, 0.25, 0.82), (9.25, 2, 0.25, 0.84),
        (9.5, 3, 0.5, 0.90), (10.0, 4, 0.5, 0.93), (10.5, 5, 0.5, 0.96), (11.0, 4, 0.5, 0.90), (11.5, 3, 0.5, 0.88),
        (12.0, 2, 0.5, 0.90), (12.5, 2, 0.25, 0.80), (12.75, 3, 0.25, 0.82), (13.0, 4, 0.5, 0.92), (13.5, 5, 0.5, 0.95),
        (14.0, 4, 0.25, 0.84), (14.25, 3, 0.25, 0.84), (14.5, 2, 0.5, 0.88), (15.0, 1, 0.5, 0.86), (15.5, 0, 0.5, 0.86),
    ]
    T = [
        (0.0, 5, 0.75, 0.97), (0.75, 4, 0.25, 0.82), (1.0, 3, 0.5, 0.88), (1.5, 2, 0.5, 0.86), (2.0, 1, 0.5, 0.86),
        (2.5, 2, 0.5, 0.88), (3.0, 3, 0.5, 0.90), (3.5, 2, 0.5, 0.88),
        (4.0, 2, 0.5, 0.90), (4.5, 3, 0.25, 0.80), (4.75, 4, 0.25, 0.84), (5.0, 5, 0.5, 0.95), (5.5, 4, 0.5, 0.90),
        (6.0, 3, 0.5, 0.88), (6.5, 2, 0.5, 0.86), (7.0, 3, 0.5, 0.88), (7.5, 4, 0.5, 0.90),
        (8.0, 5, 0.5, 0.96), (8.5, 5, 0.25, 0.80), (8.75, 4, 0.25, 0.84), (9.0, 3, 0.5, 0.90), (9.5, 2, 0.25, 0.82), (9.75, 3, 0.25, 0.84),
        (10.0, 4, 0.5, 0.92), (10.5, 3, 0.5, 0.88), (11.0, 2, 0.5, 0.86), (11.5, 1, 0.5, 0.86),
        (12.0, 2, 0.5, 0.90), (12.5, 3, 0.5, 0.90), (13.0, 2, 0.5, 0.88), (13.5, 1, 0.5, 0.86),
        (14.0, 2, 0.5, 0.88), (14.5, 3, 0.5, 0.90), (15.0, 4, 0.5, 0.94), (15.5, 3, 0.5, 0.90),
    ]
    echo = (0.75, 0.11)
    for bar, mel in ((0, A), (4, A2), (8, B), (12, C), (16, T)):
        play_melody(s, bar, root, MINOR_PENTA, mel, lead, gain=0.37, legato=0.92, echo=echo)

    # Lightning accents: a bright crack and low thunder rumble at section starts.
    for bar, g in ((0, 0.10), (8, 0.115), (12, 0.105), (16, 0.11)):
        n_c = n_of(0.35)
        tc = tvec(n_c)
        rng = np.random.default_rng(5200 + bar)
        crack = fft_band(rng.standard_normal(n_c), 2800.0, 9000.0, 1) * np.exp(-tc / 0.035)
        crack *= (1.0 - np.exp(-tc / 0.001))
        add = norm_peak(crack)
        ad = min(len(add), n_of(0.35))
        s.add(add[:ad], bar, 0.0, g)

    # Syncopated drums.
    kck = [kick(amp=1.0, f0=122.0, f1=45.0, decay=0.14, seed=5300 + i, click=0.40, dur=0.26) for i in range(4)]
    snr = [snare(amp=1.0, seed=5310 + i, decay=0.085, tone=200.0, bright=1.2, dur=0.22) for i in range(4)]
    clp = [clap(amp=1.0, seed=5320 + i, dur=0.20) for i in range(3)]
    hts = [hat(amp=1.0, seed=5330 + i, decay=0.022, dur=0.08) for i in range(4)]
    hto = [hat(amp=1.0, seed=5340 + i, decay=0.080, open_hat=True, dur=0.27) for i in range(2)]
    tkm = [taiko(amp=1.0, freq=84.0, decay=0.14, seed=5350 + i, hard=0.72, dur=0.36) for i in range(3)]
    csh = [crash(amp=1.0, seed=5360 + i, decay=0.46, dur=1.05) for i in range(2)]
    for bar in range(20):
        # syncopated kicks
        for bt, g, i in ((0.0, 0.59, 0), (0.75, 0.43, 1), (1.5, 0.50, 2), (2.0, 0.55, 3), (3.25, 0.44, 1)):
            s.add(kck[(bar + i) % 4], bar, bt, g)
        # backbeat + ghost snares
        s.add(snr[bar % 4], bar, 1.0, 0.43)
        s.add(snr[(bar + 2) % 4], bar, 3.0, 0.46)
        s.add(clp[bar % 3], bar, 1.0, 0.105)
        s.add(clp[(bar + 1) % 3], bar, 3.0, 0.115)
        for bt, g, i in ((1.75, 0.14, 1), (2.5, 0.17, 2), (3.75, 0.18, 3)):
            s.add(snr[(bar + i) % 4], bar, bt, g)
        # hats 16ths
        for st in range(16):
            g = 0.078 if st % 4 == 0 else (0.060 if st % 2 == 0 else 0.044)
            s.add(hts[(bar + st) % 4], bar, st * 0.25, g)
        if bar >= 4:
            for bt in (0.5, 1.5, 2.5, 3.5):
                s.add(hto[bar % 2], bar, bt, 0.058)
        if bar in (0, 8, 12, 16):
            s.add(csh[(bar // 4) % 2], bar, 0.0, 0.15)
        # fills
        if bar in (3, 7, 11, 15, 19):
            for j, st in enumerate((3.0, 3.25, 3.5, 3.75)):
                s.add(snr[(bar + j) % 4], bar, st, 0.22 + 0.06 * j)
                s.add(tkm[(bar + j) % 3], bar, st, 0.11 + 0.035 * j)
            s.add(tkm[bar % 3], bar, 3.25, 0.37)
            if bar != 19:
                s.add(tkm[(bar + 1) % 3], bar, 3.75, 0.41)
            else:
                s.add(tkm[(bar + 1) % 3], bar, 3.5, 0.39)

    return finalize_music(s.buf, s.name, drive=1.12, edge_ms=6.0)


def compose_bgm_ch5() -> np.ndarray:
    """鬼哭の天守 (citadel): ominous D harmonic minor, 144 BPM, 20 bars (33.33 s)."""
    s = Song("bgm_ch5", 144.0, 20)
    root = 62  # D4; HARMONIC_MINOR gives D E F G A Bb C#
    prog = ["Dm", "Bb", "Gm", "A"] * 5
    bass_root = {"Dm": 38, "Bb": 34, "Gm": 31, "A": 33}
    organ_notes = {
        "Dm": [38, 45, 50, 53, 57],
        "Bb": [34, 41, 46, 50, 53, 58],
        "Gm": [31, 43, 46, 50, 55, 58],
        "A": [33, 40, 45, 49, 52, 57],
    }
    pad_notes = {
        "Dm": [38, 45, 50],
        "Bb": [34, 41, 46],
        "Gm": [31, 38, 43],
        "A": [33, 40, 45],
    }
    bell_clusters = {
        "Dm": [(293.66, 1.0), (415.30, 0.62), (587.33, 0.35)],   # D + Ab tritone
        "Bb": [(233.08, 1.0), (329.63, 0.62), (466.16, 0.35)],   # Bb + E tritone
        "Gm": [(196.00, 1.0), (277.18, 0.62), (392.00, 0.35)],   # G + Db tritone
        "A": [(220.00, 1.0), (311.13, 0.62), (440.00, 0.35)],    # A + Eb tritone
    }

    for bar in range(20):
        ch = prog[bar]
        dur = s.bar - 0.03
        org = organ_chord([midi_to_hz(m) for m in organ_notes[ch]], dur, amp=0.34, cutoff=2200.0,
                          attack=0.055, release=0.15, seed=6000 + bar)
        s.add(org, bar, 0.0, 1.0)
        padb = pad_chord([midi_to_hz(m) for m in pad_notes[ch]], dur, amp=0.16, cutoff=820.0,
                         attack=0.18, release=0.2, detune=5.0, nh=4, kind="saw", seed=6100 + bar)
        s.add(padb, bar, 0.0, 1.0)

        # Dissonant death-bell cluster at every bar start.
        bd = min(1.75 * s.bar, s.dur - s.t(bar, 0.0) - 0.05)
        cl = np.zeros(n_of(bd), dtype=np.float64)
        for f, a in bell_clusters[ch]:
            part = bell(f, bd, amp=a, decay=min(1.05, bd * 0.65), bright=0.50, metal=0.78, attack=0.006, beat=0.7)
            cl[: len(part)] += part
        s.add(norm_peak(cl), bar, 0.0, 0.28)
        # A lone high bell answers off the beat in every second bar.
        if bar % 2 == 1:
            hi_midi = {"Dm": 81, "Bb": 82, "Gm": 82, "A": 81}[ch]
            hd = min(1.3, s.dur - s.t(bar, 2.5) - 0.05)
            s.add(bell(midi_to_hz(hi_midi), hd, amp=0.15, decay=0.75, bright=0.55, metal=0.55, beat=1.1),
                  bar, 2.5, 1.0)

    # Heavy bass line; 16th chugging arrives for the final four-bar climax.
    offs8 = [0, 0, 12, 0, 0, 0, 12, 7]
    vels8 = [1.0, 0.80, 0.86, 0.80, 0.95, 0.80, 0.88, 0.84]
    for bar in range(20):
        r = bass_root[prog[bar]]
        if bar >= 16:
            for st in range(16):
                beat = st * 0.25
                off = 12 if st in (10, 14) else (7 if st == 15 else 0)
                vel = (1.0 if st % 4 == 0 else 0.76) * (0.93 if st % 2 else 1.0)
                remain = s.dur - s.t(bar, beat) - 0.02
                if remain < 0.05:
                    continue
                sig = bass_note(midi_to_hz(r + off), min(0.88 * 0.25 * s.beat, remain), amp=0.43,
                                cutoff=500.0, wave_type="saw", sub=0.56, drive=1.25, attack=0.003,
                                release=0.02, decay=0.06, sustain=0.60)
                s.add(sig, bar, beat, vel)
        else:
            for i, (off, vel) in enumerate(zip(offs8, vels8)):
                remain = s.dur - s.t(bar, i * 0.5) - 0.03
                if remain < 0.06:
                    continue
                sig = bass_note(midi_to_hz(r + off), min(0.92 * 0.5 * s.beat, remain), amp=0.43,
                                cutoff=470.0, wave_type="saw", sub=0.60, drive=1.15, attack=0.004,
                                release=0.03, decay=0.08, sustain=0.62)
                s.add(sig, bar, i * 0.5, vel)

    # Wailing lead enters after a four-bar instrumental introduction.
    def wail(f, dur, prev, idx):
        pf = prev if prev is not None else f * 0.975
        return wail_lead(f, dur, amp=1.0, prev_freq=pf, vib=0.0105, vib_rate=5.35, cutoff=2450.0,
                         breath=0.055, drive=1.55, attack=0.042, release=0.085, seed=6200 + idx,
                         scoop=0.016, glide_time=0.048, vib_delay=0.12)

    def warm(f, dur, prev, idx):
        pf = prev if prev is not None else f * 0.975
        return wail_lead(f, dur, amp=1.0, prev_freq=pf, vib=0.005, vib_rate=5.0, cutoff=1350.0,
                         breath=0.035, drive=1.0, attack=0.050, release=0.085, seed=6300 + idx,
                         scoop=0.014, glide_time=0.050, vib_delay=0.14)

    W0 = [
        (0.0, 0, 2.0, 0.9), (2.0, 2, 1.0, 0.85), (3.0, 1, 1.0, 0.85),
        (4.0, 2, 1.5, 0.86), (5.5, 3, 0.5, 0.84), (6.0, 5, 1.5, 0.9),
        (8.0, 3, 1.5, 0.86), (9.5, 2, 0.5, 0.84), (10.0, 0, 1.0, 0.86), (11.0, 2, 1.0, 0.86),
        (12.0, 1, 1.5, 0.88), (13.5, 3, 0.5, 0.84), (14.0, 4, 1.0, 0.9), (15.0, 6, 1.0, 0.9),
    ]
    W1 = [
        (0.0, 4, 1.5, 0.95), (1.5, 5, 0.5, 0.84), (2.0, 4, 1.0, 0.9), (3.0, 3, 0.5, 0.84), (3.5, 2, 0.5, 0.84),
        (4.0, 7, 1.5, 0.96), (5.5, 6, 0.5, 0.86), (6.0, 7, 1.0, 0.92), (7.0, 9, 0.5, 0.88), (7.5, 8, 0.5, 0.86),
        (8.0, 10, 1.0, 0.95), (9.0, 9, 0.5, 0.86), (9.5, 8, 0.5, 0.86), (10.0, 7, 1.0, 0.92), (11.0, 5, 1.0, 0.88),
        (12.0, 4, 1.5, 0.95), (13.5, 6, 0.5, 0.88), (14.0, 8, 1.0, 0.94), (15.0, 7, 0.5, 0.86), (15.5, 6, 0.5, 0.86),
    ]
    W2 = [
        (0.0, 7, 2.0, 0.96), (2.0, 8, 0.5, 0.86), (2.5, 9, 0.5, 0.88), (3.0, 8, 0.5, 0.88), (3.5, 7, 0.5, 0.86),
        (4.0, 9, 1.5, 0.97), (5.5, 8, 0.5, 0.86), (6.0, 7, 0.5, 0.86), (6.5, 5, 0.5, 0.86), (7.0, 7, 0.5, 0.88), (7.5, 8, 0.5, 0.88),
        (8.0, 10, 1.5, 0.98), (9.5, 12, 0.5, 0.9), (10.0, 11, 0.5, 0.92), (10.5, 10, 0.5, 0.9), (11.0, 9, 0.5, 0.88), (11.5, 7, 0.5, 0.86),
        (12.0, 8, 1.0, 0.94), (13.0, 9, 0.5, 0.88), (13.5, 8, 0.5, 0.88), (14.0, 6, 0.5, 0.86), (14.5, 4, 0.5, 0.86), (15.0, 6, 1.0, 0.9),
    ]
    W3 = [
        (0.0, 11, 1.5, 0.99), (1.5, 10, 0.5, 0.88), (2.0, 9, 0.5, 0.88), (2.5, 8, 0.5, 0.88), (3.0, 9, 0.5, 0.9), (3.5, 7, 0.5, 0.86),
        (4.0, 9, 1.0, 0.95), (5.0, 7, 0.5, 0.86), (5.5, 9, 0.5, 0.9), (6.0, 12, 1.0, 0.99), (7.0, 11, 0.5, 0.92), (7.5, 10, 0.5, 0.9),
        (8.0, 10, 1.5, 0.97), (9.5, 9, 0.5, 0.88), (10.0, 7, 0.5, 0.86), (10.5, 5, 0.5, 0.86), (11.0, 7, 0.5, 0.88), (11.5, 9, 0.5, 0.9),
        (12.0, 8, 1.5, 0.97), (13.5, 6, 0.5, 0.88), (14.0, 4, 1.0, 0.92), (15.0, 6, 0.5, 0.88), (15.5, 7, 0.5, 0.9),
    ]
    W4 = [
        (0.0, 7, 0.5, 0.92), (0.5, 9, 0.5, 0.92), (1.0, 11, 0.5, 0.96), (1.5, 12, 0.5, 0.99), (2.0, 11, 1.0, 0.98), (3.0, 10, 0.5, 0.92), (3.5, 9, 0.5, 0.9),
        (4.0, 9, 0.5, 0.92), (4.5, 10, 0.5, 0.93), (5.0, 11, 0.5, 0.96), (5.5, 12, 0.5, 0.99), (6.0, 13, 1.0, 1.0), (7.0, 12, 0.5, 0.94), (7.5, 11, 0.5, 0.92),
        (8.0, 10, 0.5, 0.94), (8.5, 12, 0.5, 0.96), (9.0, 11, 0.5, 0.94), (9.5, 10, 0.5, 0.92), (10.0, 9, 0.5, 0.9), (10.5, 7, 0.5, 0.9), (11.0, 9, 0.5, 0.92), (11.5, 10, 0.5, 0.94),
        (12.0, 11, 0.5, 0.96), (12.5, 10, 0.5, 0.92), (13.0, 9, 0.5, 0.92), (13.5, 8, 0.5, 0.9), (14.0, 6, 0.5, 0.9), (14.5, 4, 0.5, 0.9), (15.0, 6, 0.5, 0.92), (15.5, 8, 0.5, 0.94),
    ]
    play_melody(s, 0, root, HARMONIC_MINOR, W0, warm, gain=0.34, legato=0.94)
    for bar, mel, g in ((4, W1, 0.42), (8, W2, 0.43), (12, W3, 0.435), (16, W4, 0.44)):
        play_melody(s, bar, root, HARMONIC_MINOR, mel, wail, gain=g, legato=0.94, echo=(0.75, 0.12))

    # Heavy drums.
    tk_big = [taiko(amp=1.0, freq=55.0, decay=0.29, seed=6400 + i, hard=0.9, dur=0.66) for i in range(5)]
    tk_mid = [taiko(amp=1.0, freq=76.0, decay=0.17, seed=6410 + i, hard=0.75, dur=0.42) for i in range(4)]
    snr = [snare(amp=1.0, seed=6420 + i, decay=0.095, tone=185.0, bright=1.0, dur=0.25) for i in range(4)]
    shm = [shime(amp=1.0, tone=250.0, decay=0.050, seed=6430 + i, bright=0.85, dur=0.17) for i in range(4)]
    kck = [kick(amp=1.0, f0=124.0, f1=44.0, decay=0.155, seed=6440 + i, click=0.35, dur=0.29) for i in range(3)]
    hts = [hat(amp=1.0, seed=6450 + i, decay=0.022, dur=0.08) for i in range(3)]
    csh = [crash(amp=1.0, seed=6460 + i, decay=0.50, dur=1.15) for i in range(3)]
    for bar in range(20):
        big_hits = [(0.0, 0.60), (0.75, 0.38), (1.5, 0.44), (2.0, 0.55), (2.75, 0.38), (3.5, 0.40)]
        if bar >= 16:
            big_hits += [(3.0, 0.31), (3.75, 0.31)]
        for j, (bt, g) in enumerate(big_hits):
            s.add(tk_big[(bar + j) % 5], bar, bt, g)
        for j, (bt, g) in enumerate(((1.75, 0.285), (2.5, 0.31), (3.25, 0.26))):
            s.add(tk_mid[(bar + j) % 4], bar, bt, g)
        if bar >= 16:
            s.add(tk_mid[(bar + 1) % 4], bar, 3.75, 0.24)
        s.add(snr[(bar + 1) % 4], bar, 1.0, 0.35)
        s.add(snr[(bar + 2) % 4], bar, 3.0, 0.38)
        s.add(snr[bar % 4], bar, 1.75, 0.12)
        s.add(snr[(bar + 3) % 4], bar, 2.75, 0.13)
        s.add(snr[(bar + 1) % 4], bar, 3.75, 0.14)
        s.add(kck[(bar + 1) % 3], bar, 0.0, 0.31)
        s.add(kck[(bar + 2) % 3], bar, 2.0, 0.27)
        for st in range(16):
            g = 0.075 if st % 4 == 0 else (0.062 if st % 2 == 0 else 0.046)
            s.add(hts[(bar + st) % 3], bar, st * 0.25, g)
        if bar >= 12:
            for st in (1, 3, 5, 7, 9, 11, 13, 15):
                s.add(shm[(bar + st) % 4], bar, st * 0.25, 0.075 if st % 4 == 3 else 0.058)
        if bar in (0, 4, 8, 12, 16):
            s.add(csh[(bar // 4) % 3], bar, 0.0, 0.17)
        if bar in (3, 7, 11, 15, 19):
            for j, st in enumerate((3.0, 3.25, 3.5, 3.75)):
                s.add(snr[(bar + j) % 4], bar, st, 0.19 + 0.047 * j)
                s.add(shm[(bar + j) % 4], bar, st, 0.11 + 0.026 * j)
            s.add(tk_mid[bar % 4], bar, 3.25, 0.29)
            if bar != 19:
                s.add(tk_big[bar % 5], bar, 3.75, 0.34)
            else:
                s.add(tk_big[2], bar, 3.5, 0.32)

    return finalize_music(s.buf, s.name, drive=1.13, edge_ms=6.0)


def compose_bgm_boss() -> np.ndarray:
    """Boss theme: E minor pentatonic assault, 160 BPM, 20 bars (30 s), breaks at bars 8/16."""
    s = Song("bgm_boss", 160.0, 20)
    root = 64  # E4; MINOR_PENTA gives E G A B D
    prog = ["Em", "C", "G", "D", "Em", "C", "G", "D",
            "C", "D", "Em", "Em", "C", "D", "Em", "Em",
            "Em", "C", "G", "D"]
    bass_root = {"Em": 40, "C": 36, "G": 43, "D": 38}
    pad_notes = {
        "Em": [40, 47, 52, 55, 59],
        "C": [36, 43, 48, 52, 55],
        "G": [43, 50, 55, 59, 62],
        "D": [38, 45, 50, 54, 57],
    }
    stab_notes = {
        "Em": [52, 59, 64, 67],
        "C": [48, 55, 60, 64],
        "G": [55, 62, 67, 71],
        "D": [50, 57, 62, 66],
    }
    arps = {
        "Em": [76, 79, 83, 88, 91, 88, 83, 79],
        "C": [72, 76, 79, 84, 88, 84, 79, 76],
        "G": [74, 79, 83, 86, 91, 86, 83, 79],
        "D": [69, 74, 78, 81, 86, 81, 78, 74],
    }
    break_bars = (7, 15)

    def in_break(bar: int, beat: float) -> bool:
        return bar in break_bars and beat >= 2.0 - 1e-9

    # Low chord bed (stops at the break point in bars 8 and 16).
    for bar in range(20):
        ch = prog[bar]
        dur = (2.0 * s.beat if bar in break_bars else s.bar) - 0.03
        pad = pad_chord([midi_to_hz(m) for m in pad_notes[ch]], dur, amp=0.24, cutoff=1450.0,
                        attack=0.07, release=0.15, detune=7.0, nh=5, kind="saw", seed=7000 + bar)
        s.add(pad, bar, 0.0, 1.0)

    # Distorted chugging bass (16ths).
    chug_off = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 12, 0, 0, 12, 0]
    chug_vel = [1.0, 0.72, 0.82, 0.72, 0.96, 0.72, 0.82, 0.72,
                0.98, 0.72, 0.82, 0.88, 0.96, 0.72, 0.88, 0.82]
    for bar in range(20):
        r = bass_root[prog[bar]]
        for st in range(16):
            beat = st * 0.25
            if in_break(bar, beat):
                continue
            remain = s.dur - s.t(bar, beat) - 0.018
            if remain < 0.045:
                continue
            sig = bass_note(midi_to_hz(r + chug_off[st]), min(0.86 * 0.25 * s.beat, remain),
                            amp=0.475, cutoff=760.0, wave_type="dist", sub=0.42, drive=1.45,
                            attack=0.003, release=0.018, decay=0.05, sustain=0.60)
            s.add(sig, bar, beat, chug_vel[st])

    # High sharp arp layer enters with the B section (bars 9-20).
    for bar in range(8, 20):
        ch = prog[bar]
        pat = arps[ch]
        for st in range(16):
            beat = st * 0.25
            if in_break(bar, beat):
                continue
            remain = s.dur - s.t(bar, beat) - 0.02
            if remain < 0.05:
                continue
            m = pat[st % 8] + (12 if st >= 8 else 0)
            vel = 0.9 if st % 4 == 0 else (0.74 if st % 2 == 0 else 0.6)
            sig = glass_pluck(midi_to_hz(m), min(0.085, remain), amp=1.0, decay=0.045, bright=0.86, drive=1.2)
            s.add(sig, bar, beat, 0.17 * vel)

    # Brass stabs on chord changes and syncopations.
    for bar in range(20):
        ch = prog[bar]
        hits = [(0.0, 0.28, 0.19)]
        if bar >= 8 and bar not in break_bars:
            hits += [(1.5, 0.18, 0.13), (2.5, 0.20, 0.15)]
        elif bar not in break_bars and bar >= 4:
            hits += [(1.5, 0.18, 0.13)]
        for beat, db, g in hits:
            if in_break(bar, beat):
                continue
            dur = db * s.beat * 0.9
            remain = s.dur - s.t(bar, beat) - 0.04
            if remain < 0.06:
                continue
            sig = brass_chord([midi_to_hz(m) for m in stab_notes[ch]], min(dur, remain), amp=1.0,
                              cutoff=2450.0, attack=0.008, release=0.04, drive=1.6,
                              seed=7100 + bar * 13 + int(beat * 4))
            s.add(sig, bar, beat, g * 1.25)

    # Aggressive distorted lead.
    def lead(f, dur, prev, idx):
        pf = prev if (prev is not None and dur > 0.18) else f * 0.995
        return wail_lead(f, dur, amp=1.0, prev_freq=pf, vib=0.0040, vib_rate=6.3, cutoff=3200.0,
                         breath=0.0, drive=2.4, attack=0.007, release=0.030, seed=7200 + idx,
                         scoop=0.010, glide_time=0.018, vib_delay=0.16)

    riffA = [
        (0.0, 5, 0.5, 0.96), (0.5, 5, 0.25, 0.74), (0.75, 6, 0.25, 0.80), (1.0, 5, 0.5, 0.86), (1.5, 4, 0.5, 0.84),
        (2.0, 3, 0.5, 0.86), (2.5, 4, 0.5, 0.88), (3.0, 5, 0.5, 0.90), (3.5, 3, 0.5, 0.86),
        (4.0, 6, 0.5, 0.95), (4.5, 6, 0.25, 0.74), (4.75, 7, 0.25, 0.80), (5.0, 6, 0.5, 0.88), (5.5, 5, 0.5, 0.86),
        (6.0, 4, 0.5, 0.86), (6.5, 5, 0.5, 0.88), (7.0, 6, 0.5, 0.90), (7.5, 5, 0.5, 0.86),
        (8.0, 4, 0.5, 0.92), (8.5, 4, 0.25, 0.74), (8.75, 5, 0.25, 0.80), (9.0, 4, 0.5, 0.86), (9.5, 3, 0.5, 0.84),
        (10.0, 1, 0.5, 0.84), (10.5, 3, 0.5, 0.86), (11.0, 4, 0.5, 0.88), (11.5, 3, 0.5, 0.86),
        (12.0, 2, 0.5, 0.90), (12.5, 3, 0.25, 0.76), (12.75, 4, 0.25, 0.82), (13.0, 5, 0.5, 0.90), (13.5, 4, 0.5, 0.88),
        (14.0, 3, 0.5, 0.86), (14.5, 2, 0.5, 0.84), (15.0, 3, 0.25, 0.80), (15.25, 4, 0.25, 0.82), (15.5, 5, 0.5, 0.90),
    ]
    riffA2 = [
        (0.0, 5, 0.5, 0.94), (0.5, 6, 0.5, 0.88), (1.0, 8, 0.5, 0.95), (1.5, 7, 0.5, 0.88), (2.0, 6, 0.5, 0.88),
        (2.5, 5, 0.25, 0.80), (2.75, 6, 0.25, 0.82), (3.0, 7, 0.5, 0.90), (3.5, 6, 0.5, 0.88),
        (4.0, 6, 0.5, 0.92), (4.5, 5, 0.5, 0.86), (5.0, 6, 0.25, 0.82), (5.25, 7, 0.25, 0.84), (5.5, 6, 0.5, 0.88),
        (6.0, 5, 0.5, 0.86), (6.5, 4, 0.5, 0.86), (7.0, 5, 0.5, 0.88), (7.5, 6, 0.5, 0.90),
        (8.0, 4, 0.5, 0.92), (8.5, 6, 0.5, 0.90), (9.0, 8, 0.5, 0.95), (9.5, 7, 0.5, 0.88), (10.0, 6, 0.5, 0.88),
        (10.5, 4, 0.5, 0.86), (11.0, 3, 0.5, 0.84), (11.5, 4, 0.5, 0.86),
        (12.0, 2, 0.5, 0.90), (12.5, 4, 0.5, 0.88), (13.0, 5, 0.5, 0.92), (13.5, 4, 0.5, 0.88),
    ]
    riffB = [
        (0.0, 6, 0.5, 0.94), (0.5, 6, 0.25, 0.76), (0.75, 7, 0.25, 0.82), (1.0, 6, 0.5, 0.88), (1.5, 5, 0.5, 0.86),
        (2.0, 6, 0.5, 0.88), (2.5, 7, 0.5, 0.90), (3.0, 8, 0.5, 0.94), (3.5, 7, 0.5, 0.88),
        (4.0, 7, 0.5, 0.94), (4.5, 7, 0.25, 0.76), (4.75, 8, 0.25, 0.82), (5.0, 7, 0.5, 0.88), (5.5, 6, 0.5, 0.86),
        (6.0, 5, 0.5, 0.86), (6.5, 4, 0.5, 0.86), (7.0, 5, 0.5, 0.88), (7.5, 6, 0.5, 0.90),
        (8.0, 5, 0.5, 0.92), (8.5, 6, 0.5, 0.88), (9.0, 8, 0.5, 0.95), (9.5, 7, 0.5, 0.88), (10.0, 6, 0.5, 0.88),
        (10.5, 5, 0.5, 0.86), (11.0, 4, 0.5, 0.86), (11.5, 5, 0.5, 0.88),
        (12.0, 3, 0.5, 0.88), (12.5, 5, 0.5, 0.90), (13.0, 6, 0.5, 0.92), (13.5, 7, 0.5, 0.92),
        (14.0, 8, 0.5, 0.95), (14.5, 7, 0.5, 0.90), (15.0, 6, 0.5, 0.88), (15.5, 5, 0.5, 0.88),
    ]
    riffB2 = [
        (0.0, 6, 0.5, 0.94), (0.5, 8, 0.5, 0.94), (1.0, 7, 0.5, 0.90), (1.5, 6, 0.5, 0.88), (2.0, 5, 0.5, 0.86),
        (2.5, 6, 0.25, 0.82), (2.75, 7, 0.25, 0.84), (3.0, 8, 0.5, 0.94), (3.5, 7, 0.5, 0.90),
        (4.0, 7, 0.5, 0.94), (4.5, 6, 0.5, 0.88), (5.0, 5, 0.5, 0.88), (5.5, 4, 0.5, 0.86), (6.0, 5, 0.5, 0.88),
        (6.5, 6, 0.5, 0.90), (7.0, 7, 0.5, 0.92), (7.5, 8, 0.5, 0.95),
        (8.0, 8, 0.5, 0.96), (8.5, 7, 0.5, 0.90), (9.0, 6, 0.5, 0.88), (9.5, 5, 0.5, 0.86), (10.0, 6, 0.25, 0.82),
        (10.25, 7, 0.25, 0.84), (10.5, 8, 0.5, 0.94), (11.0, 7, 0.5, 0.90), (11.5, 6, 0.5, 0.88),
        (12.0, 5, 0.5, 0.92), (12.5, 6, 0.5, 0.90), (13.0, 8, 0.5, 0.95), (13.5, 7, 0.5, 0.90),
    ]
    riffC4 = [
        (12.0, 2, 0.5, 0.92), (12.5, 3, 0.25, 0.78), (12.75, 4, 0.25, 0.84), (13.0, 5, 0.5, 0.92), (13.5, 6, 0.5, 0.94),
        (14.0, 5, 0.5, 0.90), (14.5, 4, 0.5, 0.88), (15.0, 3, 0.5, 0.88), (15.5, 5, 0.5, 0.92),
    ]
    echo = (0.75, 0.10)
    for bar, mel, g in ((0, riffA, 0.425), (4, riffA2, 0.425), (8, riffB, 0.43),
                        (12, riffB2, 0.43), (16, riffA2, 0.44)):
        play_melody(s, bar, root, MINOR_PENTA, mel, lead, gain=g, legato=0.92, echo=echo)
    play_melody(s, 19, root, MINOR_PENTA, riffC4, lead, gain=0.44, legato=0.92, echo=echo)

    # Drums: fast driving double-kick feel with taiko weight and 16th hats.
    kck = [kick(amp=1.0, f0=128.0, f1=46.0, decay=0.125, seed=7300 + i, click=0.45, dur=0.24) for i in range(4)]
    snr = [snare(amp=1.0, seed=7310 + i, decay=0.082, tone=198.0, bright=1.25, dur=0.21) for i in range(4)]
    clp = [clap(amp=1.0, seed=7320 + i, dur=0.20) for i in range(3)]
    hts = [hat(amp=1.0, seed=7330 + i, decay=0.020, dur=0.075) for i in range(4)]
    hto = [hat(amp=1.0, seed=7340 + i, decay=0.076, open_hat=True, dur=0.25) for i in range(2)]
    tkb = [taiko(amp=1.0, freq=60.0, decay=0.20, seed=7350 + i, hard=0.88, dur=0.48) for i in range(4)]
    tkm = [taiko(amp=1.0, freq=86.0, decay=0.13, seed=7360 + i, hard=0.75, dur=0.34) for i in range(3)]
    csh = [crash(amp=1.0, seed=7370 + i, decay=0.52, dur=1.2) for i in range(3)]
    shm = [shime(amp=1.0, tone=270.0, decay=0.045, seed=7380 + i, bright=0.9, dur=0.15) for i in range(4)]

    for bar in range(20):
        is_break = bar in break_bars
        # Intro crash.
        if bar in (0, 8, 16):
            s.add(csh[(bar // 8) % 3], bar, 0.0, 0.17)
        elif bar == 4:
            s.add(csh[2], bar, 0.0, 0.10)

        # Kicks: every 8th plus 16th gallop pickups (first half only on break bars).
        for st in range(16):
            beat = st * 0.25
            if is_break and beat >= 2.0 - 1e-9:
                continue
            if st % 2 == 0:
                g = 0.50 if st % 4 == 0 else 0.40
                s.add(kck[(bar + st // 2) % 4], bar, beat, g)
            elif st % 4 == 3:
                s.add(kck[(bar + st) % 4], bar, beat, 0.24)

        # Taiko weight on the downbeats.
        s.add(tkb[bar % 4], bar, 0.0, 0.46)
        if not is_break:
            s.add(tkb[(bar + 1) % 4], bar, 2.0, 0.42)
        else:
            s.add(tkb[(bar + 1) % 4], bar, 1.5, 0.32)

        # Snare backbeat + ghosts + clap layer (first half on break bars).
        s.add(snr[bar % 4], bar, 1.0, 0.42)
        s.add(clp[bar % 3], bar, 1.0, 0.09)
        if not is_break:
            s.add(snr[(bar + 2) % 4], bar, 3.0, 0.44)
            s.add(clp[(bar + 1) % 3], bar, 3.0, 0.10)
            s.add(snr[(bar + 1) % 4], bar, 1.75, 0.15)
            s.add(snr[(bar + 3) % 4], bar, 2.5, 0.16)
            s.add(snr[bar % 4], bar, 3.75, 0.17)
        else:
            s.add(tkm[bar % 3], bar, 1.75, 0.32)
            s.add(tkm[(bar + 1) % 3], bar, 2.75, 0.34)
            # Stop-time hit at beat 2.0, then a snare/taiko roll and noise riser.
            s.add(csh[2], bar, 2.0, 0.15)
            s.add(tkb[(bar + 2) % 4], bar, 2.0, 0.58)
            s.add(snr[(bar + 3) % 4], bar, 2.0, 0.44)
            s.add(kck[(bar + 2) % 4], bar, 2.0, 0.46)
            for j, st in enumerate((3.0, 3.25, 3.5, 3.75)):
                s.add(shm[(bar + j) % 4], bar, st, 0.26 + 0.055 * j + 0.03)
                s.add(snr[(bar + j) % 4], bar, st, 0.15 + 0.05 * j)
            s.add(tkm[(bar + 1) % 3], bar, 3.0, 0.36)
            s.add(tkm[(bar + 2) % 3], bar, 3.5, 0.40)
            s.add(tkb[bar % 4], bar, 3.5, 0.26)
            riser = noise_sweep(0.56, 420.0, 5200.0, seed=7400 + bar, sigma=0.20, bands=7)
            s.add(riser, bar, 2.75, 0.15)

        # 16th hats and open-hat offbeats.
        for st in range(16):
            beat = st * 0.25
            if is_break and beat >= 2.0 - 1e-9:
                continue
            g = 0.072 if st % 4 == 0 else (0.056 if st % 2 == 0 else 0.040)
            s.add(hts[(bar + st) % 4], bar, beat, g)
        if not is_break and bar >= 8:
            for bt in (0.5, 1.5, 2.5, 3.5):
                s.add(hto[bar % 2], bar, bt, 0.056)

        # Ordinary fills on phrase ends (bars 4, 12, 20).
        if bar in (3, 11, 19):
            roll = (3.0, 3.25, 3.5, 3.75) if bar != 19 else (3.0, 3.25, 3.5)
            for j, st in enumerate(roll):
                s.add(snr[(bar + j) % 4], bar, st, 0.21 + 0.06 * j)
                s.add(shm[(bar + j) % 4], bar, st, 0.11 + 0.04 * j)
            s.add(tkm[bar % 3], bar, 3.25, 0.34)
            s.add(tkb[bar % 4], bar, 3.5 if bar == 19 else 3.75, 0.39)

    return finalize_music(s.buf, s.name, drive=1.15, edge_ms=6.0)


def compose_bgm_endless() -> np.ndarray:
    """百鬼夜行 (endless): relentless D-Phrygian ostinato, 154 BPM, 20 bars (31.17 s)."""
    s = Song("bgm_endless", 154.0, 20)
    root = 62  # D4; PHRYGIAN gives D Eb F G A Bb C
    roots = ["D"] * 12 + ["D", "D", "Eb", "D"] + ["F", "Eb", "D", "D"]
    bass_root = {"D": 38, "Eb": 39, "F": 41}
    pad_notes = {
        "D": [38, 45, 50, 53, 57],
        "Eb": [39, 46, 51, 55, 58],
        "F": [41, 48, 53, 57, 60],
    }
    arp_notes = {
        "D": [62, 69, 74, 77, 81, 77, 74, 69],
        "Eb": [63, 70, 75, 79, 82, 79, 75, 70],
        "F": [65, 72, 77, 81, 84, 81, 77, 72],
    }
    toll_bell = {"D": 62, "Eb": 63, "F": 65}

    for bar in range(20):
        ch = roots[bar]
        pad_bars(s, bar, 1, pad_notes[ch], gain=0.26, cutoff=1250.0, attack=0.20, release=0.26,
                 detune=7.0, nh=5, seed=8000 + bar)
        # Low tolling bell marks each bar (dissonant tritone in the D bars).
        bd = min(1.4, s.dur - s.t(bar, 0.0) - 0.05)
        base_f = midi_to_hz(toll_bell[ch])
        bl = bell(base_f, bd, amp=0.20, decay=0.85, bright=0.5, metal=0.5, beat=1.3, attack=0.004)
        tr = bell(base_f * (2.0 ** (6.0 / 12.0)), bd, amp=0.11, decay=0.7, bright=0.45, metal=0.6, beat=2.1, attack=0.006)
        s.add(bl, bar, 0.0, 1.0)
        s.add(tr, bar, 0.0, 1.0)

    # Hypnotic bass ostinato (16ths).
    offs = [0, 0, 12, 0, 0, 0, 12, 0, 0, 0, 12, 0, 0, 7, 12, 7]
    vels = [1.0, 0.72, 0.82, 0.72, 0.94, 0.72, 0.82, 0.72,
            0.98, 0.72, 0.84, 0.72, 0.94, 0.78, 0.86, 0.80]
    for bar in range(20):
        r = bass_root[roots[bar]]
        for st in range(16):
            remain = s.dur - s.t(bar, st * 0.25) - 0.018
            if remain < 0.045:
                continue
            sig = bass_note(midi_to_hz(r + offs[st]), min(0.86 * 0.25 * s.beat, remain), amp=0.42,
                            cutoff=480.0, wave_type="saw", sub=0.58, drive=1.3, attack=0.003,
                            release=0.018, decay=0.05, sustain=0.60)
            s.add(sig, bar, st * 0.25, vels[st])

    # Chord-tone ostinato arpeggio; 8ths in bars 5-8, 16ths from bar 9 onward.
    for bar in range(4, 20):
        pat = arp_notes[roots[bar]]
        steps = range(0, 16, 2) if bar < 8 else range(16)
        for st in steps:
            remain = s.dur - s.t(bar, st * 0.25) - 0.02
            if remain < 0.05:
                continue
            m = pat[(st // 2) % 8] if st % 2 == 0 else pat[(st // 2 + 4) % 8]
            vel = 0.94 if st % 4 == 0 else (0.78 if st % 2 == 0 else 0.64)
            nd = min(0.105, remain)
            sig = glass_pluck(midi_to_hz(m), nd, amp=1.0, decay=0.060, bright=0.72, drive=1.1)
            g = 0.175 if bar < 8 else (0.185 if bar < 12 else (0.192 if bar < 16 else 0.20))
            s.add(sig, bar, st * 0.25, g * vel)

    # Dark lead enters after the first four-bar vamp.
    def dark(f, dur, prev, idx):
        pf = prev if (prev is not None and dur > 0.20) else f * 0.99
        return wail_lead(f, dur, amp=1.0, prev_freq=pf, vib=0.0072, vib_rate=5.15, cutoff=1750.0,
                         breath=0.10, drive=1.25, attack=0.030, release=0.070, seed=8200 + idx,
                         scoop=0.014, glide_time=0.032, vib_delay=0.13)

    B = [
        (0.0, 7, 1.5, 0.95), (1.5, 8, 0.5, 0.84), (2.0, 7, 1.0, 0.90), (3.0, 6, 1.0, 0.86),
        (4.0, 7, 1.0, 0.92), (5.0, 9, 0.5, 0.86), (5.5, 8, 0.5, 0.86), (6.0, 7, 0.5, 0.86), (6.5, 6, 0.5, 0.84), (7.0, 5, 1.0, 0.86),
        (8.0, 4, 1.5, 0.92), (9.5, 5, 0.5, 0.84), (10.0, 6, 0.5, 0.86), (10.5, 7, 0.5, 0.86), (11.0, 8, 1.0, 0.90),
        (12.0, 7, 1.5, 0.94), (13.5, 6, 0.5, 0.84), (14.0, 4, 1.0, 0.90), (15.0, 3, 0.5, 0.84), (15.5, 2, 0.5, 0.82),
    ]
    B2 = [
        (0.0, 7, 0.5, 0.90), (0.5, 7, 0.5, 0.84), (1.0, 8, 0.5, 0.86), (1.5, 7, 0.5, 0.86), (2.0, 6, 0.5, 0.86), (2.5, 7, 0.5, 0.88), (3.0, 9, 0.5, 0.90), (3.5, 8, 0.5, 0.88),
        (4.0, 7, 0.5, 0.88), (4.5, 6, 0.5, 0.84), (5.0, 5, 0.5, 0.84), (5.5, 6, 0.5, 0.86), (6.0, 7, 1.0, 0.92), (7.0, 8, 0.5, 0.88), (7.5, 7, 0.5, 0.86),
        (8.0, 9, 0.5, 0.92), (8.5, 8, 0.5, 0.86), (9.0, 7, 0.5, 0.86), (9.5, 6, 0.5, 0.84), (10.0, 5, 0.5, 0.86), (10.5, 4, 0.5, 0.84), (11.0, 3, 0.5, 0.84), (11.5, 4, 0.5, 0.86),
        (12.0, 5, 0.5, 0.86), (12.5, 6, 0.5, 0.86), (13.0, 7, 1.0, 0.92), (14.0, 8, 0.5, 0.88), (14.5, 7, 0.5, 0.86), (15.0, 6, 0.5, 0.86), (15.5, 7, 0.5, 0.88),
    ]
    C = [
        (0.0, 7, 0.5, 0.92), (0.5, 7, 0.25, 0.80), (0.75, 9, 0.25, 0.84), (1.0, 8, 0.5, 0.88), (1.5, 7, 0.5, 0.86),
        (2.0, 6, 0.5, 0.86), (2.5, 7, 0.5, 0.88), (3.0, 4, 0.5, 0.84), (3.5, 6, 0.5, 0.86),
        (4.0, 7, 0.5, 0.90), (4.5, 9, 0.5, 0.90), (5.0, 10, 0.5, 0.93), (5.5, 9, 0.5, 0.88), (6.0, 8, 0.5, 0.88), (6.5, 7, 0.5, 0.86), (7.0, 6, 0.5, 0.86), (7.5, 7, 0.5, 0.88),
        (8.0, 8, 0.5, 0.92), (8.5, 10, 0.5, 0.92), (9.0, 9, 0.5, 0.90), (9.5, 8, 0.5, 0.88), (10.0, 7, 0.5, 0.86), (10.5, 6, 0.5, 0.86), (11.0, 5, 0.5, 0.84), (11.5, 6, 0.5, 0.86),
        (12.0, 7, 0.5, 0.90), (12.5, 8, 0.25, 0.82), (12.75, 7, 0.25, 0.82), (13.0, 6, 0.5, 0.86), (13.5, 5, 0.5, 0.84), (14.0, 4, 0.5, 0.84), (14.5, 6, 0.5, 0.86), (15.0, 7, 0.5, 0.88), (15.5, 8, 0.5, 0.90),
    ]
    D = [
        (0.0, 9, 0.5, 0.95), (0.5, 10, 0.5, 0.93), (1.0, 11, 0.5, 0.97), (1.5, 10, 0.5, 0.90), (2.0, 9, 0.5, 0.90), (2.5, 8, 0.5, 0.88), (3.0, 7, 0.5, 0.88), (3.5, 6, 0.5, 0.86),
        (4.0, 8, 0.5, 0.92), (4.5, 9, 0.5, 0.92), (5.0, 10, 0.5, 0.94), (5.5, 11, 0.5, 0.98), (6.0, 10, 0.5, 0.92), (6.5, 9, 0.5, 0.90), (7.0, 8, 0.5, 0.88), (7.5, 7, 0.5, 0.88),
        (8.0, 7, 0.25, 0.90), (8.25, 7, 0.25, 0.80), (8.5, 8, 0.25, 0.84), (8.75, 7, 0.25, 0.82), (9.0, 9, 0.5, 0.92), (9.5, 8, 0.5, 0.88), (10.0, 7, 0.5, 0.88), (10.5, 6, 0.5, 0.86), (11.0, 5, 0.5, 0.86), (11.5, 4, 0.5, 0.86),
        (12.0, 7, 0.5, 0.90), (12.5, 9, 0.5, 0.90), (13.0, 8, 0.5, 0.88), (13.5, 7, 0.5, 0.88), (14.0, 6, 0.5, 0.86), (14.5, 7, 0.5, 0.88), (15.0, 8, 0.5, 0.90), (15.5, 7, 0.5, 0.88),
    ]
    for bar, mel, g in ((4, B, 0.45), (8, B2, 0.455), (12, C, 0.465), (16, D, 0.475)):
        play_melody(s, bar, root, PHRYGIAN, mel, dark, gain=g, legato=0.92, echo=(0.75, 0.13))

    # Extra high bell accents in the later sections.
    for (bar, beat, midi, g) in ((8, 0.0, 86, 0.085), (12, 0.0, 86, 0.085), (16, 0.0, 89, 0.09),
                                 (10, 2.5, 81, 0.065), (14, 2.5, 82, 0.065)):
        bd = min(1.0, s.dur - s.t(bar, beat) - 0.04)
        s.add(bell(midi_to_hz(midi), bd, amp=g, decay=0.42, bright=0.8, metal=0.38, beat=1.6), bar, beat, 1.0)

    # Taiko + breakbeat drum engine.
    tkb = [taiko(amp=1.0, freq=58.0, decay=0.25, seed=8300 + i, hard=0.84, dur=0.56) for i in range(5)]
    tkm = [taiko(amp=1.0, freq=82.0, decay=0.145, seed=8310 + i, hard=0.7, dur=0.37) for i in range(4)]
    kck = [kick(amp=1.0, f0=124.0, f1=45.0, decay=0.135, seed=8320 + i, click=0.42, dur=0.25) for i in range(4)]
    snr = [snare(amp=1.0, seed=8330 + i, decay=0.082, tone=200.0, bright=1.2, dur=0.21) for i in range(4)]
    clp = [clap(amp=1.0, seed=8340 + i, dur=0.20) for i in range(3)]
    hts = [hat(amp=1.0, seed=8350 + i, decay=0.021, dur=0.078) for i in range(4)]
    hto = [hat(amp=1.0, seed=8360 + i, decay=0.075, open_hat=True, dur=0.25) for i in range(2)]
    shm = [shime(amp=1.0, tone=262.0, decay=0.044, seed=8370 + i, bright=0.9, dur=0.15) for i in range(4)]
    shk = [shaker(amp=1.0, seed=8380 + i, decay=0.036, dur=0.095) for i in range(4)]
    csh = [crash(amp=1.0, seed=8390 + i, decay=0.46, dur=1.05) for i in range(3)]

    for bar in range(20):
        # Hypnotic taiko pattern (present from bar 1).
        for j, (bt, g) in enumerate(((0.0, 0.54), (0.75, 0.35), (1.5, 0.44), (2.0, 0.51), (2.75, 0.35), (3.5, 0.42))):
            s.add(tkb[(bar + j) % 5], bar, bt, g)
        for j, (bt, g) in enumerate(((1.25, 0.24), (2.25, 0.25), (3.0, 0.26), (3.75, 0.23))):
            s.add(tkm[(bar + j) % 4], bar, bt, g)

        # Sparse opening: shaker 16ths only, then add the breakbeat from bar 5 onward.
        if bar < 4:
            for st in range(16):
                g = 0.07 if st % 4 == 0 else (0.054 if st % 2 == 0 else 0.038)
                s.add(shk[(bar + st) % 4], bar, st * 0.25, g)
        else:
            # Breakbeat kick/snare layer underneath the taiko groove.
            for bt, g, i in ((0.0, 0.30, 0), (0.75, 0.24, 1), (1.5, 0.22, 2), (2.0, 0.28, 3), (3.25, 0.24, 1)):
                s.add(kck[(bar + i) % 4], bar, bt, g)
            s.add(snr[bar % 4], bar, 1.0, 0.335)
            s.add(clp[bar % 3], bar, 1.0, 0.065)
            s.add(snr[(bar + 2) % 4], bar, 3.0, 0.35)
            s.add(clp[(bar + 1) % 3], bar, 3.0, 0.075)
            s.add(snr[(bar + 1) % 4], bar, 1.75, 0.12)
            s.add(snr[(bar + 3) % 4], bar, 2.5, 0.13)
            s.add(snr[bar % 4], bar, 3.75, 0.14)
            for st in range(16):
                g = 0.065 if st % 4 == 0 else (0.051 if st % 2 == 0 else 0.036)
                s.add(hts[(bar + st) % 4], bar, st * 0.25, g)
            if bar >= 8:
                for bt in (0.5, 1.5, 2.5, 3.5):
                    s.add(hto[bar % 2], bar, bt, 0.05)

        # Shime-daiko double-time layer escalates across sections.
        if bar >= 8:
            for st in (1, 3, 5, 7, 9, 11, 13, 15):
                s.add(shm[(bar + st) % 4], bar, st * 0.25, 0.062 if bar < 16 else 0.085)
        if bar >= 12:
            for st in (2, 6, 10, 14):
                s.add(shm[(bar + 5) % 4], bar, st * 0.25, 0.06 if bar < 16 else 0.072)
        if bar >= 16:
            for st in (0, 4, 8, 12):
                s.add(shm[(bar + st) % 4], bar, st * 0.25, 0.078)

        if bar in (4, 8, 12, 16):
            s.add(csh[(bar // 4) % 3], bar, 0.0, 0.11 if bar == 4 else 0.13)

        # Fills at the end of every four-bar phrase.
        if bar in (3, 7, 11, 15, 19):
            roll = (3.0, 3.25, 3.5, 3.75) if bar != 19 else (3.0, 3.25, 3.5)
            for j, st in enumerate(roll):
                s.add(shm[(bar + j) % 4], bar, st, 0.18 + 0.05 * j)
                s.add(tkm[(bar + j) % 4], bar, st, 0.16 + 0.036 * j)
            if bar != 19:
                s.add(tkb[bar % 5], bar, 3.75, 0.34)
            else:
                s.add(tkb[(bar + 1) % 5], bar, 3.5, 0.32)

    return finalize_music(s.buf, s.name, drive=1.13, edge_ms=6.0)


MUSIC_SPECS: List[Tuple[str, object]] = [
    ("bgm_title", compose_bgm_title),
    ("bgm_dojo", compose_bgm_dojo),
    ("bgm_result", compose_bgm_result),
    ("bgm_ch1", compose_bgm_ch1),
    ("bgm_ch2", compose_bgm_ch2),
    ("bgm_ch3", compose_bgm_ch3),
    ("bgm_ch4", compose_bgm_ch4),
    ("bgm_ch5", compose_bgm_ch5),
    ("bgm_boss", compose_bgm_boss),
    ("bgm_endless", compose_bgm_endless),
]


# ===========================================================================
# Sound effects (24 one-shots)
# ===========================================================================
def ring_add(dst: np.ndarray, freq: float, amp: float, decay: float, start: float = 0.0,
             beat: float = 0.0, attack: float = 0.0015) -> None:
    """Add a decaying sine (optionally doubled with a slightly detuned twin)."""
    n = len(dst)
    s = int(round(start * SR))
    if s >= n or freq <= 0.0 or freq >= 0.47 * SR:
        return
    m = n - s
    t = np.arange(m, dtype=np.float64) / SR
    env = (1.0 - np.exp(-t / max(attack, 1e-5))) * np.exp(-t / max(decay, 1e-4))
    tone = np.sin(TWO_PI * freq * t)
    if beat > 0.0 and freq + beat < 0.47 * SR:
        tone = 0.58 * tone + 0.42 * np.sin(TWO_PI * (freq + beat) * t + 0.4)
    dst[s:] += amp * env * tone


def chirp_wave(dur: float, f0: float, f1: float, power: float = 1.0,
               harmonics: Sequence[Tuple[int, float]] = ((1, 1.0),)) -> Tuple[np.ndarray, np.ndarray]:
    """Sine-based exponential chirp; returns (signal, time array)."""
    n = n_of(dur)
    t = tvec(n)
    u = np.clip(t / max(dur, 1e-6), 0.0, 1.0)
    f = float(f0) * (float(f1) / float(f0)) ** (u ** power)
    ph = _phase(f, n)
    y = np.zeros(n, dtype=np.float64)
    for k, a in harmonics:
        y += a * np.sin(k * ph)
    return y, t


def gauss_bump(t: np.ndarray, center: float, width: float) -> np.ndarray:
    return np.exp(-0.5 * ((t - center) / max(width, 1e-5)) ** 2)


def sfx_slash() -> np.ndarray:
    dur = 0.18
    n = n_of(dur)
    t = tvec(n)
    y = np.zeros(n, dtype=np.float64)
    w = noise_sweep(dur, 650.0, 6400.0, seed=101, sigma=0.14, bands=7)
    env = (t / dur) ** 0.35 * np.exp(-t / 0.062)
    y += norm_peak(w * env) * 1.0
    c, tc = chirp_wave(0.10, 2300.0, 5700.0, power=0.8)
    c *= (1.0 - np.exp(-tc / 0.002)) * np.exp(-tc / 0.032)
    add_at(y, norm_peak(c), 0.0, 0.16)
    air = fft_band(np.random.default_rng(102).standard_normal(n), 250.0, 900.0, 1) * np.exp(-t / 0.028)
    y += norm_peak(air) * 0.22
    return finalize_sfx(y, dur, "sfx_slash", fade_in_ms=0.8, fade_out_ms=12.0, drive=1.1)


def sfx_slash_heavy() -> np.ndarray:
    dur = 0.32
    n = n_of(dur)
    t = tvec(n)
    y = np.zeros(n, dtype=np.float64)
    w = noise_sweep(dur, 210.0, 3200.0, seed=103, sigma=0.16, bands=7)
    env = (t / dur) ** 0.40 * np.exp(-t / 0.105)
    y += norm_peak(w * env) * 1.0
    low = noise_sweep(dur, 85.0, 480.0, seed=104, sigma=0.22, bands=4)
    y += norm_peak(low * env) * 0.55
    c, tc = chirp_wave(0.22, 175.0, 62.0, power=0.8)
    c *= (1.0 - np.exp(-tc / 0.004)) * np.exp(-tc / 0.075)
    add_at(y, norm_peak(c), 0.005, 0.62)
    hi, thi = chirp_wave(0.11, 1500.0, 3400.0, power=0.7)
    hi *= (1.0 - np.exp(-thi / 0.004)) * np.exp(-thi / 0.038)
    add_at(y, norm_peak(hi), 0.005, 0.11)
    return finalize_sfx(y, dur, "sfx_slash_heavy", fade_in_ms=1.0, fade_out_ms=18.0, drive=1.15)


def sfx_hit() -> np.ndarray:
    dur = 0.14
    n = n_of(dur)
    t = tvec(n)
    y = np.zeros(n, dtype=np.float64)
    rng = np.random.default_rng(111)
    crack = fft_band(rng.standard_normal(n), 1700.0, 7200.0, 1) * np.exp(-t / 0.012)
    y += norm_peak(crack) * 0.95
    mid = noise_sweep(0.08, 2600.0, 520.0, seed=112, direction="down", sigma=0.20, bands=5)
    add_at(y, norm_peak(mid), 0.0, 0.55)
    body, tb = chirp_wave(0.11, 520.0, 150.0, power=0.7)
    body *= (1.0 - np.exp(-tb / 0.0015)) * np.exp(-tb / 0.030)
    add_at(y, norm_peak(body), 0.0, 0.85)
    ring_add(y, 2360.0, 0.14, 0.028, start=0.0, beat=140.0)
    return finalize_sfx(y, dur, "sfx_hit", fade_in_ms=0.5, fade_out_ms=10.0, drive=1.3)


def sfx_hit_heavy() -> np.ndarray:
    dur = 0.25
    n = n_of(dur)
    t = tvec(n)
    y = np.zeros(n, dtype=np.float64)
    rng = np.random.default_rng(114)
    sub, ts = chirp_wave(0.23, 175.0, 42.0, power=0.75)
    sub *= (1.0 - np.exp(-ts / 0.002)) * np.exp(-ts / 0.070)
    add_at(y, norm_peak(sub), 0.0, 1.0)
    body, tb = chirp_wave(0.14, 360.0, 92.0, power=0.7)
    body *= (1.0 - np.exp(-tb / 0.0015)) * np.exp(-tb / 0.038)
    add_at(y, norm_peak(body), 0.0, 0.62)
    crack = fft_band(rng.standard_normal(n), 900.0, 6500.0, 1) * np.exp(-t / 0.026)
    y += norm_peak(crack) * 0.72
    crunch = fft_band(rng.standard_normal(n), 170.0, 950.0, 1) * np.exp(-t / 0.060)
    y += norm_peak(crunch) * 0.52
    ring_add(y, 1680.0, 0.13, 0.045, start=0.0, beat=97.0)
    ring_add(y, 2510.0, 0.08, 0.035, start=0.0, beat=131.0)
    return finalize_sfx(y, dur, "sfx_hit_heavy", fade_in_ms=0.6, fade_out_ms=16.0, drive=1.4)


def sfx_parry() -> np.ndarray:
    dur = 0.45
    n = n_of(dur)
    t = tvec(n)
    y = np.zeros(n, dtype=np.float64)
    rng = np.random.default_rng(115)
    click = fft_band(rng.standard_normal(n), 2600.0, 9200.0, 1) * np.exp(-t / 0.0055)
    y += norm_peak(click) * 0.62
    # Low blade-body clang plus bright inharmonic partials with slow beating.
    ring_add(y, 622.0, 0.32, 0.11, beat=1.7, attack=0.0008)
    ring_add(y, 933.0, 0.27, 0.14, beat=2.3, attack=0.0008)
    partials = [
        (1244.5, 0.58, 0.30, 1.3), (1866.0, 0.50, 0.26, 2.1), (2492.0, 0.55, 0.235, 2.7),
        (3136.0, 0.44, 0.195, 3.3), (3912.0, 0.37, 0.155, 3.9), (4684.0, 0.30, 0.125, 4.4),
        (5672.0, 0.24, 0.100, 5.0), (6888.0, 0.18, 0.080, 5.6), (8152.0, 0.13, 0.064, 6.3),
        (9420.0, 0.09, 0.048, 7.1),
    ]
    for f, a, d, b in partials:
        ring_add(y, f, a, d, beat=b, attack=0.0007)
    # tiny bright up-sweep for the "shing" of contact
    c, tc = chirp_wave(0.065, 2700.0, 6400.0, power=0.7)
    c *= (1.0 - np.exp(-tc / 0.0015)) * np.exp(-tc / 0.020)
    add_at(y, norm_peak(c), 0.0, 0.30)
    return finalize_sfx(y, dur, "sfx_parry", fade_in_ms=0.4, fade_out_ms=40.0, drive=1.12)


def sfx_dodge() -> np.ndarray:
    dur = 0.20
    n = n_of(dur)
    t = tvec(n)
    y = np.zeros(n, dtype=np.float64)
    w = noise_sweep(dur, 850.0, 7600.0, seed=121, sigma=0.16, bands=7)
    env = (t / dur) ** 0.50 * np.exp(-t / 0.070)
    y += norm_peak(w * env)
    air = fft_band(np.random.default_rng(122).standard_normal(n), 5000.0, 9200.0, 1)
    air *= (1.0 - np.exp(-t / 0.02)) * np.exp(-t / 0.055)
    y += norm_peak(air) * 0.26
    c, tc = chirp_wave(0.14, 1100.0, 2800.0, power=0.8)
    c *= (1.0 - np.exp(-tc / 0.01)) * np.exp(-tc / 0.045)
    add_at(y, norm_peak(c), 0.01, 0.10)
    return finalize_sfx(y, dur, "sfx_dodge", fade_in_ms=1.2, fade_out_ms=16.0, drive=1.0)


def sfx_hurt() -> np.ndarray:
    dur = 0.25
    n = n_of(dur)
    t = tvec(n)
    y = np.zeros(n, dtype=np.float64)
    sub, ts = chirp_wave(0.21, 165.0, 60.0, power=0.8)
    sub *= (1.0 - np.exp(-ts / 0.002)) * np.exp(-ts / 0.060)
    add_at(y, norm_peak(sub), 0.0, 0.92)
    # Grunt-like voiced burst: low-passed glide with two syllable humps.
    gdur = 0.21
    gn = n_of(gdur)
    gt = tvec(gn)
    gf = 205.0 * (118.0 / 205.0) ** (gt / gdur)
    gph = _phase(gf, gn)
    grunt = np.zeros(gn, dtype=np.float64)
    for k in range(1, 10):
        grunt += np.sin(k * gph + 0.15 * k) / k
    grunt = fft_band(grunt, 180.0, 950.0, 2)
    genv = (0.65 * np.exp(-gt / 0.032) + 0.55 * gauss_bump(gt, 0.085, 0.030))
    genv *= (1.0 - np.exp(-gt / 0.003))
    grunt = norm_peak(grunt * genv)
    # Breathy noise with the same double-hump contour.
    nz = fft_band(np.random.default_rng(123).standard_normal(gn), 650.0, 2600.0, 1)
    grunt += norm_peak(nz * genv) * 0.38
    add_at(y, grunt, 0.0, 0.58)
    rng = np.random.default_rng(124)
    crunch = fft_band(rng.standard_normal(n), 500.0, 3200.0, 1) * np.exp(-t / 0.022)
    y += norm_peak(crunch) * 0.36
    return finalize_sfx(y, dur, "sfx_hurt", fade_in_ms=0.8, fade_out_ms=16.0, drive=1.2)


def sfx_enemy_die() -> np.ndarray:
    dur = 0.45
    n = n_of(dur)
    t = tvec(n)
    y = np.zeros(n, dtype=np.float64)
    fall = noise_sweep(0.40, 3400.0, 360.0, seed=131, direction="down", sigma=0.22, bands=7)
    fenv = (1.0 - np.exp(-t / 0.012)) * np.exp(-t / 0.17)
    add_at(y, norm_peak(fall * fenv[: len(fall)]), 0.0, 0.62)
    sigh, ts = chirp_wave(0.38, 540.0, 168.0, power=0.8, harmonics=((1, 1.0), (2, 0.25), (3, 0.08)))
    sigh *= (1.0 - np.exp(-ts / 0.02)) * np.exp(-ts / 0.13)
    add_at(y, norm_peak(sigh), 0.0, 0.48)
    for i, (tt, f, a) in enumerate(zip((0.06, 0.13, 0.20, 0.27, 0.34),
                                      (3520.0, 4186.0, 5274.0, 6272.0, 7902.0),
                                      (0.20, 0.18, 0.16, 0.14, 0.12))):
        ring_add(y, f, a, 0.055 + 0.012 * i, start=tt, beat=13.0 + 3.0 * i, attack=0.0015)
    return finalize_sfx(y, dur, "sfx_enemy_die", fade_in_ms=1.0, fade_out_ms=30.0, drive=1.1)


def sfx_boss_die() -> np.ndarray:
    dur = 1.4
    n = n_of(dur)
    t = tvec(n)
    y = np.zeros(n, dtype=np.float64)
    sub, ts = chirp_wave(1.1, 102.0, 27.0, power=0.7)
    sub *= (1.0 - np.exp(-ts / 0.003)) * np.exp(-ts / 0.40)
    add_at(y, norm_peak(sub), 0.0, 1.0)
    boom2, tb2 = chirp_wave(0.8, 96.0, 34.0, power=0.7)
    boom2 *= (1.0 - np.exp(-tb2 / 0.004)) * np.exp(-tb2 / 0.28)
    add_at(y, norm_peak(boom2), 0.18, 0.58)
    rng = np.random.default_rng(141)
    rumble = fft_band(rng.standard_normal(n), 38.0, 230.0, 2) * ((1.0 - np.exp(-t / 0.004)) * np.exp(-t / 0.46))
    y += norm_peak(rumble) * 0.62
    mid = fft_band(rng.standard_normal(n), 90.0, 1100.0, 1) * ((1.0 - np.exp(-t / 0.003)) * np.exp(-t / 0.30))
    y += norm_peak(mid) * 0.42
    crack = fft_band(rng.standard_normal(n), 900.0, 5600.0, 1) * np.exp(-t / 0.05)
    y += norm_peak(crack) * 0.52
    add_at(y, norm_peak(crack * np.exp(-t / 0.035)), 0.18, 0.30)
    # Descending shimmer sequence.
    shim_freqs = [6592.0, 5919.0, 5274.0, 4699.0, 4186.0, 3729.0, 3322.0, 2960.0, 2637.0, 2349.0, 2093.0, 1865.0]
    shim_times = np.linspace(0.16, 1.06, len(shim_freqs))
    for i, (tt, f) in enumerate(zip(shim_times, shim_freqs)):
        amp = 0.20 * (0.94 ** i) + 0.04
        ring_add(y, f, amp, 0.115 + 0.012 * (i % 3), start=float(tt), beat=7.0 + (i % 4), attack=0.002)
        ring_add(y, f * 0.5, amp * 0.35, 0.16, start=float(tt), attack=0.004)
    dsweep = noise_sweep(0.95, 6200.0, 800.0, seed=142, direction="down", sigma=0.26, bands=7)
    add_at(y, norm_peak(dsweep), 0.12, 0.20)
    return finalize_sfx(y, dur, "sfx_boss_die", fade_in_ms=1.0, fade_out_ms=70.0, drive=1.15)


def sfx_heal() -> np.ndarray:
    dur = 0.5
    n = n_of(dur)
    t = tvec(n)
    y = np.zeros(n, dtype=np.float64)
    notes = [(0.00, 587.33, 0.36), (0.072, 659.25, 0.34), (0.144, 739.99, 0.34),
             (0.216, 880.00, 0.36), (0.288, 987.77, 0.36), (0.330, 1174.66, 0.32)]
    for tt, f, a in notes:
        ring_add(y, f, a, 0.17, start=tt, beat=2.2, attack=0.006)
        ring_add(y, f * 2.0, a * 0.22, 0.10, start=tt, beat=4.1, attack=0.004)
        ring_add(y, f * 0.5, a * 0.25, 0.20, start=tt, attack=0.010)
    # Warm rising glow underneath.
    glow = np.sin(TWO_PI * 293.66 * t) + 0.6 * np.sin(TWO_PI * 440.0 * t + 0.3) + 0.35 * np.sin(TWO_PI * 587.33 * t + 0.5)
    genv = (1.0 - np.exp(-t / 0.07)) * np.exp(-np.maximum(t - 0.28, 0.0) / 0.10)
    y += norm_peak(glow * genv) * 0.17
    return finalize_sfx(y, dur, "sfx_heal", fade_in_ms=2.0, fade_out_ms=45.0, drive=1.0)


def sfx_ultimate() -> np.ndarray:
    dur = 0.9
    n = n_of(dur)
    t = tvec(n)
    y = np.zeros(n, dtype=np.float64)
    # 1) Rising slash 0.00 - 0.34 s
    w = noise_sweep(0.36, 300.0, 7200.0, seed=151, sigma=0.15, bands=8)
    wen = 0.16 + 0.84 * (t[: len(w)] / 0.36) ** 0.85
    add_at(y, norm_peak(w * wen), 0.0, 0.80)
    c, tc = chirp_wave(0.32, 780.0, 3800.0, power=1.4, harmonics=((1, 1.0), (2, 0.4), (3, 0.2), (4, 0.1)))
    cen = (0.12 + 0.88 * (tc / 0.32) ** 1.15) * (1.0 - np.exp(-tc / 0.02))
    cen[-int(0.025 * SR):] *= np.linspace(1.0, 0.0, int(0.025 * SR))
    add_at(y, norm_peak(c * cen), 0.0, 0.44)
    # 2) Boom at 0.25 s
    sub, ts = chirp_wave(0.62, 92.0, 30.0, power=0.7)
    sub *= (1.0 - np.exp(-ts / 0.002)) * np.exp(-ts / 0.22)
    add_at(y, norm_peak(sub), 0.25, 0.95)
    rng = np.random.default_rng(152)
    bn = n_of(0.55)
    bt = tvec(bn)
    rum = fft_band(rng.standard_normal(bn), 42.0, 700.0, 1) * np.exp(-bt / 0.22)
    add_at(y, norm_peak(rum), 0.25, 0.52)
    crack = fft_band(rng.standard_normal(bn), 1300.0, 6500.0, 1) * np.exp(-bt / 0.028)
    add_at(y, norm_peak(crack), 0.25, 0.46)
    # 3) Power chord bloom + ascending shimmer 0.28 - 0.9 s
    for f, a in ((293.66, 0.32), (440.0, 0.25), (587.33, 0.24), (880.0, 0.18)):
        ring_add(y, f, a, 0.30, start=0.25, beat=3.0, attack=0.02)
    for i, (tt, f) in enumerate(zip((0.30, 0.37, 0.44, 0.52, 0.60, 0.68),
                                    (1174.66, 1318.51, 1760.0, 2349.32, 2637.02, 3520.0))):
        ring_add(y, f, 0.22 - 0.02 * i, 0.20 - 0.012 * i, start=tt, beat=8.0 + 2.0 * i, attack=0.002)
    sh = fft_band(np.random.default_rng(153).standard_normal(n), 4200.0, 9500.0, 1)
    sen = np.where(t > 0.27, (1.0 - np.exp(-(t - 0.27) / 0.03)) * np.exp(-(t - 0.27) / 0.26), 0.0)
    y += norm_peak(sh * sen) * 0.18
    return finalize_sfx(y, dur, "sfx_ultimate", fade_in_ms=1.2, fade_out_ms=50.0, drive=1.18)


def sfx_select() -> np.ndarray:
    dur = 0.06
    n = n_of(dur)
    t = tvec(n)
    y = np.zeros(n, dtype=np.float64)
    env = (1.0 - np.exp(-t / 0.0028)) * np.exp(-t / 0.015)
    y += (np.sin(TWO_PI * 880.0 * t) + 0.28 * np.sin(TWO_PI * 1760.0 * t + 0.2)
          + 0.12 * np.sin(TWO_PI * 2640.0 * t)) * env
    rng = np.random.default_rng(161)
    tick = fft_band(rng.standard_normal(n), 2500.0, 6500.0, 1) * np.exp(-t / 0.0025) * (1.0 - np.exp(-t / 0.0006))
    y += norm_peak(tick) * 0.32
    return finalize_sfx(y, dur, "sfx_select", fade_in_ms=0.8, fade_out_ms=8.0, drive=1.0)


def sfx_confirm() -> np.ndarray:
    dur = 0.12
    n = n_of(dur)
    y = np.zeros(n, dtype=np.float64)
    wb = woodblock(amp=0.85, freq=740.0, seed=162, dur=0.12, decay=0.024)
    add_at(y, wb, 0.0, 0.80)
    pl = ks_pluck(880.0, 0.095, amp=0.52, t60=0.16, bright=0.85, damp=0.42, seed=163, snap=0.3)
    add_at(y, pl, 0.026, 0.55)
    return finalize_sfx(y, dur, "sfx_confirm", fade_in_ms=0.5, fade_out_ms=10.0, drive=1.05)


def sfx_back() -> np.ndarray:
    dur = 0.10
    n = n_of(dur)
    y = np.zeros(n, dtype=np.float64)
    wb = woodblock(amp=0.9, freq=392.0, seed=164, dur=0.10, decay=0.028)
    add_at(y, wb, 0.0, 0.85)
    c, tc = chirp_wave(0.07, 190.0, 130.0, power=0.8)
    c *= (1.0 - np.exp(-tc / 0.003)) * np.exp(-tc / 0.022)
    add_at(y, norm_peak(c), 0.0, 0.30)
    return finalize_sfx(y, dur, "sfx_back", fade_in_ms=0.8, fade_out_ms=12.0, drive=1.0)


def sfx_wave() -> np.ndarray:
    dur = 0.5
    n = n_of(dur)
    t = tvec(n)
    y = np.zeros(n, dtype=np.float64)
    # War horn (conch-like): two stacked fifths with a rising scoop.
    hn = n_of(0.48)
    ht = tvec(hn)
    glide = 2.0 ** ((-0.55 * np.exp(-ht / 0.075)) / 12.0)
    vibd = 1.0 + 0.004 * np.clip((ht - 0.12) / 0.12, 0.0, 1.0) * np.sin(TWO_PI * 5.0 * ht)
    horn = np.zeros(hn, dtype=np.float64)
    for f0, amp in ((146.83, 1.0), (220.0, 0.55), (293.66, 0.30)):
        ph = _phase(f0 * glide * vibd, hn)
        for k in range(1, 11):
            if k * f0 * 1.01 < 0.45 * SR:
                horn += amp * np.sin(k * ph + 0.11 * k) / k
    horn = fft_band(horn, 95.0, 1150.0, 2)
    henv = adsr(hn, 0.055, 0.10, 0.76, 0.15)
    horn = np.tanh(norm_peak(horn) * henv * 1.5)
    add_at(y, norm_peak(horn), 0.0, 0.62)
    tk = taiko(amp=1.0, freq=60.0, decay=0.25, seed=171, hard=0.85, dur=0.48)
    add_at(y, tk, 0.0, 0.92)
    tk2 = taiko(amp=0.55, freq=68.0, decay=0.18, seed=172, hard=0.7, dur=0.35)
    add_at(y, tk2, 0.24, 0.55)
    return finalize_sfx(y, dur, "sfx_wave", fade_in_ms=1.0, fade_out_ms=22.0, drive=1.15)


def sfx_victory() -> np.ndarray:
    dur = 1.2
    y = np.zeros(n_of(dur), dtype=np.float64)
    mel = [(0.00, 440.00, 0.13), (0.115, 587.33, 0.13), (0.23, 659.25, 0.13),
           (0.345, 739.99, 0.17), (0.50, 880.00, 0.66)]
    for i, (tt, f, dd) in enumerate(mel):
        fl = flute_note(f, dd, amp=0.72, breath=0.09, vib=0.0045, attack=0.012, release=0.05,
                        bright=0.95, seed=181 + i)
        add_at(y, fl, tt, 0.74)
        br = brass_chord([f], dd, amp=0.26, cutoff=3200.0, attack=0.012, release=0.05, drive=1.1)
        add_at(y, br, tt, 0.26)
    # Final D major bloom under the held A.
    for f, a in ((587.33, 0.28), (739.99, 0.24), (880.0, 0.30), (1174.66, 0.18)):
        ring_add(y, f, a, 0.26, start=0.50, beat=2.0, attack=0.012)
    tk = taiko(amp=0.45, freq=72.0, decay=0.16, seed=186, hard=0.7, dur=0.4)
    add_at(y, tk, 0.49, 0.42)
    for i, (tt, f) in enumerate(zip((0.50, 0.58, 0.66, 0.74), (1760.0, 2349.32, 2959.96, 3520.0))):
        ring_add(y, f, 0.13 - 0.015 * i, 0.14, start=tt, beat=6.0 + i, attack=0.002)
    return finalize_sfx(y, dur, "sfx_victory", fade_in_ms=1.0, fade_out_ms=70.0, drive=1.1)


def sfx_defeat() -> np.ndarray:
    dur = 1.2
    n = n_of(dur)
    t = tvec(n)
    y = np.zeros(n, dtype=np.float64)
    # Somber low descending hirajoshi phrase (octave 4, doubled softly an octave up).
    mel = [(0.00, 349.23, 0.17), (0.19, 329.63, 0.17), (0.38, 293.66, 0.19),
           (0.60, 233.08, 0.21), (0.82, 220.00, 0.36)]
    for i, (tt, f, dd) in enumerate(mel):
        lo = flute_note(f, dd, amp=0.78, breath=0.20, vib=0.006, vib_rate=4.6, attack=0.032,
                        release=0.085, bright=0.55, seed=191 + i, scoop=0.012)
        add_at(y, lo, tt, 0.78)
        hi = flute_note(f * 2.0, dd, amp=0.20, breath=0.12, vib=0.006, vib_rate=4.8, attack=0.035,
                        release=0.08, bright=0.5, seed=201 + i)
        add_at(y, hi, tt, 0.22)
    # Dark drone and a muffled drum.
    drone = (np.sin(TWO_PI * 146.83 * t) + 0.7 * np.sin(TWO_PI * 220.0 * t + 0.4)
             + 0.35 * np.sin(TWO_PI * 293.66 * t + 0.7))
    denv = np.clip((t - 0.25) / 0.25, 0.0, 1.0) * np.exp(-np.maximum(t - 0.80, 0.0) / 0.22)
    y += norm_peak(drone * denv) * 0.14
    tk = taiko(amp=0.55, freq=54.0, decay=0.30, seed=211, hard=0.3, dur=0.6)
    add_at(y, tk, 0.0, 0.38)
    add_at(y, norm_peak(tk) * 1.0, 0.80, 0.26)
    return finalize_sfx(y, dur, "sfx_defeat", fade_in_ms=2.0, fade_out_ms=70.0, drive=1.0)


def sfx_break() -> np.ndarray:
    dur = 0.45
    n = n_of(dur)
    t = tvec(n)
    y = np.zeros(n, dtype=np.float64)
    rng = np.random.default_rng(221)
    # Low boom.
    sub, ts = chirp_wave(0.40, 128.0, 36.0, power=0.75)
    sub *= (1.0 - np.exp(-ts / 0.002)) * np.exp(-ts / 0.105)
    add_at(y, norm_peak(sub), 0.0, 0.92)
    low = fft_band(rng.standard_normal(n), 42.0, 320.0, 1) * np.exp(-t / 0.10)
    y += norm_peak(low) * 0.48
    # Glass crack wash + crunchy transient grains.
    wash = fft_band(rng.standard_normal(n), 2300.0, 9200.0, 1) * ((1.0 - np.exp(-t / 0.001)) * np.exp(-t / 0.032))
    y += norm_peak(wash) * 0.58
    for gi, (tt, grain_gain, fc) in enumerate(((0.0, 0.55, 0.008), (0.016, 0.42, 0.010), (0.038, 0.38, 0.012),
                                               (0.062, 0.34, 0.014), (0.092, 0.28, 0.016), (0.128, 0.22, 0.018),
                                               (0.170, 0.16, 0.020))):
        gn = n_of(0.09)
        gt = tvec(gn)
        seg = fft_band(np.random.default_rng(230 + gi).standard_normal(gn), 3000.0, 9500.0, 1)
        seg *= np.exp(-gt / fc)
        add_at(y, norm_peak(seg), tt, 0.48 * grain_gain * g_gain(tt))
    # Glass shards.
    shards = [(0.0, 5230.0, 0.34, 0.075), (0.018, 6280.0, 0.28, 0.08), (0.045, 4470.0, 0.28, 0.085),
              (0.075, 7140.0, 0.22, 0.07), (0.110, 5870.0, 0.18, 0.09), (0.165, 4980.0, 0.14, 0.10),
              (0.235, 6640.0, 0.12, 0.10), (0.300, 5590.0, 0.09, 0.09)]
    for tt, f, a, d in shards:
        ring_add(y, f, a, d, start=tt, beat=17.0, attack=0.0012)
    ring_add(y, 760.0, 0.22, 0.045, attack=0.0008, beat=9.0)
    ring_add(y, 1160.0, 0.18, 0.040, attack=0.0008, beat=11.0)
    return finalize_sfx(y, dur, "sfx_break", fade_in_ms=0.6, fade_out_ms=28.0, drive=1.2)


def g_gain(tt: float) -> float:
    """Amplitude contour for glass crackle grains."""
    return max(0.25, 1.0 - 5.2 * tt)


def sfx_charge() -> np.ndarray:
    dur = 0.5
    n = n_of(dur)
    t = tvec(n)
    u = np.clip(t / 0.44, 0.0, 1.0)
    f = 92.0 * (360.0 / 92.0) ** (u ** 1.25)
    ph = _phase(f, n)
    saw = np.zeros(n, dtype=np.float64)
    for k in range(1, 15):
        saw += np.sin(k * ph) / k
    saw *= 2.0 / math.pi
    sq = np.zeros(n, dtype=np.float64)
    for k in range(1, 14, 2):
        sq += np.sin(k * ph + 0.2) / k
    sq *= 4.0 / math.pi
    tone = 0.6 * saw + 0.3 * sq + 0.55 * np.sin(2.0 * ph) * (0.3 + 0.7 * u)
    cutoff = 700.0 + 2600.0 * u
    # Simple time-varying brightness: crossfade bright band in as the charge builds.
    dark = lowpass(tone, 650.0, 2)
    bright = lowpass(tone, 3600.0, 2)
    tone = dark * (1.0 - u * 0.7) + bright * (u * 0.7)
    trem = 1.0 + 0.22 * np.sin(TWO_PI * np.cumsum(10.0 + 22.0 * u) / SR)
    amp_env = 0.07 + 0.93 * (t / 0.42) ** 1.55
    rel = np.clip((t - 0.44) / 0.06, 0.0, 1.0)
    amp_env *= 0.5 + 0.5 * np.cos(math.pi * rel)
    y = norm_peak(tone * trem * amp_env)
    sw = noise_sweep(dur, 350.0, 4500.0, seed=241, sigma=0.14, bands=7)
    sw_env = np.where(t < 0.44, 0.10 + 0.90 * (t / 0.44) ** 1.45, 0.5 + 0.5 * np.cos(math.pi * rel))
    y += norm_peak(sw * sw_env) * 0.28
    return finalize_sfx(y, dur, "sfx_charge", fade_in_ms=4.0, fade_out_ms=20.0, drive=1.05)


def sfx_projectile() -> np.ndarray:
    dur = 0.15
    n = n_of(dur)
    t = tvec(n)
    y = np.zeros(n, dtype=np.float64)
    w = noise_sweep(dur, 1500.0, 6800.0, seed=251, sigma=0.16, bands=7)
    env = (t / dur) ** 0.4 * np.exp(-t / 0.050)
    y += norm_peak(w * env) * 0.88
    c, tc = chirp_wave(0.13, 1800.0, 3500.0, power=0.9, harmonics=((1, 1.0), (2, 0.25)))
    c *= (1.0 - np.exp(-tc / 0.006)) * np.exp(-tc / 0.038)
    add_at(y, norm_peak(c), 0.005, 0.36)
    ring_add(y, 4720.0, 0.16, 0.035, start=0.01, beat=23.0, attack=0.0015)
    return finalize_sfx(y, dur, "sfx_projectile", fade_in_ms=0.8, fade_out_ms=15.0, drive=1.08)


def sfx_stance() -> np.ndarray:
    dur = 0.35
    n = n_of(dur)
    t = tvec(n)
    y = np.zeros(n, dtype=np.float64)
    # Scrape: rising bright noise that peaks as the blade clears the sheath.
    w = noise_sweep(0.29, 2100.0, 8200.0, seed=261, sigma=0.20, bands=7)
    wn = len(w)
    tw = tvec(wn)
    wen = np.where(tw < 0.13, 0.24 + 0.76 * (tw / 0.13) ** 1.1, np.exp(-(tw - 0.13) / 0.09))
    add_at(y, norm_peak(w * wen), 0.0, 0.55)
    c, tc = chirp_wave(0.20, 1750.0, 5200.0, power=1.1, harmonics=((1, 1.0), (2, 0.35), (3, 0.12)))
    cen = np.where(tc < 0.14, 0.18 + 0.82 * (tc / 0.14) ** 1.25, np.exp(-(tc - 0.14) / 0.055))
    add_at(y, norm_peak(c * cen), 0.0, 0.42)
    for i, (f, a, d) in enumerate(((2637.0, 0.35, 0.17), (3520.0, 0.38, 0.15), (4186.0, 0.30, 0.13),
                                   (5274.0, 0.25, 0.11), (6593.0, 0.19, 0.09), (7902.0, 0.13, 0.07))):
        ring_add(y, f, a, d, start=0.115 + 0.006 * i, beat=19.0 + 3.0 * i, attack=0.002)
    rng = np.random.default_rng(262)
    scrape = fft_band(rng.standard_normal(n), 4200.0, 9200.0, 1) * np.where(t < 0.15, 0.15 + 0.85 * (t / 0.15) ** 1.6, np.exp(-(t - 0.15) / 0.04))
    y += norm_peak(scrape) * 0.20
    wb = woodblock(amp=0.5, freq=420.0, seed=263, dur=0.1, decay=0.02)
    add_at(y, wb, 0.14, 0.28)
    return finalize_sfx(y, dur, "sfx_stance", fade_in_ms=2.0, fade_out_ms=34.0, drive=1.1)


def sfx_buy() -> np.ndarray:
    dur = 0.4
    n = n_of(dur)
    y = np.zeros(n, dtype=np.float64)
    # Quick metallic coin clinks.
    for i, (tt, f) in enumerate(zip((0.0, 0.052, 0.108, 0.162), (2093.0, 2637.0, 3136.0, 3951.0))):
        a = 0.36 - 0.03 * i
        ring_add(y, f, a, 0.062 - 0.006 * i, start=tt, beat=27.0, attack=0.0012)
        ring_add(y, f * 1.52, a * 0.55, 0.045, start=tt, beat=41.0, attack=0.001)
        ring_add(y, f * 2.17, a * 0.32, 0.034, start=tt, attack=0.0008)
        gn = n_of(0.02)
        gt = tvec(gn)
        click = fft_band(np.random.default_rng(270 + i).standard_normal(gn), 3000.0, 8000.0, 1) * np.exp(-gt / 0.004)
        add_at(y, norm_peak(click), tt, 0.18)
    # Warm upgrade chime bloom.
    for i, (tt, f, a) in enumerate(zip((0.20, 0.235, 0.27, 0.30), (587.33, 739.99, 880.0, 1174.66), (0.24, 0.24, 0.26, 0.20))):
        ring_add(y, f, a, 0.16, start=tt, beat=2.5, attack=0.008)
    for tt, f in ((0.22, 1760.0), (0.29, 2349.32)):
        ring_add(y, f, 0.10, 0.12, start=tt, attack=0.003)
    return finalize_sfx(y, dur, "sfx_buy", fade_in_ms=0.8, fade_out_ms=36.0, drive=1.05)


def sfx_error() -> np.ndarray:
    dur = 0.18
    n = n_of(dur)
    y = np.zeros(n, dtype=np.float64)
    for start, dd, f0 in ((0.0, 0.075, 116.54), (0.092, 0.08, 103.83)):
        bn = n_of(dd)
        bt = tvec(bn)
        sag = 1.0 - 0.035 * (bt / dd)
        ph = _phase(f0 * sag, bn)
        tone = np.zeros(bn)
        for k in range(1, 11):
            tone += np.sin(k * ph + 0.13 * k) / k
        tone *= 2.0 / math.pi
        tone += 0.35 * np.sin(0.5 * ph)
        tone = lowpass(tone, 440.0, 2)
        # Short, soft pluck-like envelope: reads as a gentle "no" rather than a loud buzz.
        env = adsr(bn, 0.008, 0.028, 0.30, 0.030)
        add_at(y, norm_peak(tone * env), start, 0.82)
    return finalize_sfx(y, dur, "sfx_error", fade_in_ms=1.5, fade_out_ms=12.0, drive=0.9)


def sfx_achievement() -> np.ndarray:
    dur = 0.8
    n = n_of(dur)
    t = tvec(n)
    y = np.zeros(n, dtype=np.float64)
    arp = [(0.00, 587.33), (0.070, 739.99), (0.140, 880.00), (0.210, 1174.66),
           (0.280, 1479.98), (0.350, 1760.00), (0.420, 2349.32)]
    for i, (tt, f) in enumerate(arp):
        a = 0.30 + 0.035 * i
        ring_add(y, f, a, 0.20 + 0.02 * (i % 3), start=tt, beat=3.5 + 1.2 * i, attack=0.002)
        ring_add(y, f * 2.0, a * 0.24, 0.12, start=tt, beat=7.0, attack=0.0015)
        ring_add(y, f * 0.5, a * 0.30, 0.24, start=tt, attack=0.006)
    # Final bloom chord (D major) and sparkle dust.
    for i, f in enumerate((587.33, 739.99, 880.0, 1174.66, 1479.98, 1760.0)):
        ring_add(y, f, 0.14 - 0.012 * i, 0.22, start=0.40 + 0.012 * i, beat=2.0 + 0.7 * i, attack=0.010)
    dust = fft_band(np.random.default_rng(281).standard_normal(n), 5200.0, 9600.0, 1)
    denv = np.clip((t - 0.28) / 0.10, 0.0, 1.0) * np.exp(-np.maximum(t - 0.45, 0.0) / 0.14)
    y += norm_peak(dust * denv) * 0.085
    return finalize_sfx(y, dur, "sfx_achievement", fade_in_ms=1.2, fade_out_ms=55.0, drive=1.08)


# Registry of SFX: name -> (required duration, generator)
SFX_SPECS: List[Tuple[str, float, object]] = [
    ("sfx_slash", 0.18, sfx_slash),
    ("sfx_slash_heavy", 0.32, sfx_slash_heavy),
    ("sfx_hit", 0.14, sfx_hit),
    ("sfx_hit_heavy", 0.25, sfx_hit_heavy),
    ("sfx_parry", 0.45, sfx_parry),
    ("sfx_dodge", 0.20, sfx_dodge),
    ("sfx_hurt", 0.25, sfx_hurt),
    ("sfx_enemy_die", 0.45, sfx_enemy_die),
    ("sfx_boss_die", 1.40, sfx_boss_die),
    ("sfx_heal", 0.50, sfx_heal),
    ("sfx_ultimate", 0.90, sfx_ultimate),
    ("sfx_select", 0.06, sfx_select),
    ("sfx_confirm", 0.12, sfx_confirm),
    ("sfx_back", 0.10, sfx_back),
    ("sfx_wave", 0.50, sfx_wave),
    ("sfx_victory", 1.20, sfx_victory),
    ("sfx_defeat", 1.20, sfx_defeat),
    ("sfx_break", 0.45, sfx_break),
    ("sfx_charge", 0.50, sfx_charge),
    ("sfx_projectile", 0.15, sfx_projectile),
    ("sfx_stance", 0.35, sfx_stance),
    ("sfx_buy", 0.40, sfx_buy),
    ("sfx_error", 0.18, sfx_error),
    ("sfx_achievement", 0.80, sfx_achievement),
]


# ===========================================================================
# WAV writer, verification and main
# ===========================================================================
def quantize_pcm16(x: np.ndarray) -> np.ndarray:
    x = np.asarray(x, dtype=np.float64)
    if not np.all(np.isfinite(x)):
        raise ValueError("non-finite samples in audio buffer")
    peak = float(np.max(np.abs(x))) if len(x) else 0.0
    if peak > 0.999:
        raise ValueError(f"clipping risk: peak {peak:.4f} exceeds 0.999")
    return np.clip(np.round(x * 32767.0), -32768, 32767).astype("<i2")


def write_wav(path: Path, samples: np.ndarray) -> None:
    pcm = quantize_pcm16(samples)
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(pcm.tobytes())


def finalize_music(x: np.ndarray, name: str, peak_db: float = TARGET_PEAK_DB,
                   edge_ms: float = 6.0, drive: float = 1.05) -> np.ndarray:
    """DC removal, gentle soft-clip, micro edge fades, and -1 dBFS peak normalization."""
    x = np.asarray(x, dtype=np.float64)
    if not np.all(np.isfinite(x)):
        raise ValueError(f"{name}: non-finite samples")
    x = x - np.mean(x)
    p = float(np.max(np.abs(x)))
    if p < 1e-9:
        raise ValueError(f"{name}: silent buffer")
    x = x / p
    if drive > 0.0:
        x = np.tanh(x * drive) / math.tanh(drive)
    # Tiny raised-cosine fades at the loop seam; arrangement tails end before this.
    fn = max(1, int(round(edge_ms * 0.001 * SR)))
    ramp = 0.5 - 0.5 * np.cos(np.linspace(0.0, math.pi, fn))
    x[:fn] *= ramp
    x[-fn:] *= ramp[::-1]
    target = 10.0 ** (peak_db / 20.0)
    x = x * (target / float(np.max(np.abs(x))))
    return x


def finalize_sfx(y: np.ndarray, dur: float, name: str, peak_db: float = TARGET_PEAK_DB,
                 fade_in_ms: float = 1.0, fade_out_ms: float = 8.0, drive: float = 1.0) -> np.ndarray:
    n = int(round(dur * SR))
    x = np.asarray(y, dtype=np.float64)
    if len(x) < n:
        x = np.concatenate([x, np.zeros(n - len(x), dtype=np.float64)])
    x = x[:n].copy()
    if not np.all(np.isfinite(x)):
        raise ValueError(f"{name}: non-finite samples")
    # Keep the DC of the first transient but remove the overall mean.
    x -= np.mean(x)
    p = float(np.max(np.abs(x)))
    if p < 1e-9:
        raise ValueError(f"{name}: silent buffer")
    x = x / p
    if drive > 0.0:
        x = np.tanh(x * drive) / math.tanh(drive)
    x = fade_edges(x, fade_in_ms, fade_out_ms)
    target = 10.0 ** (peak_db / 20.0)
    p = float(np.max(np.abs(x)))
    if p < 1e-9:
        raise ValueError(f"{name}: silent after fades")
    return x * (target / p)


# Expected music metadata: name -> (bpm, bars)
MUSIC_META: Dict[str, Tuple[float, int]] = {
    "bgm_title": (84.0, 12),
    "bgm_dojo": (96.0, 12),
    "bgm_result": (80.0, 8),
    "bgm_ch1": (128.0, 16),
    "bgm_ch2": (140.0, 20),
    "bgm_ch3": (136.0, 16),
    "bgm_ch4": (152.0, 20),
    "bgm_ch5": (144.0, 20),
    "bgm_boss": (160.0, 20),
    "bgm_endless": (154.0, 20),
}
REQUIRED_MUSIC = list(MUSIC_META.keys())
REQUIRED_SFX = [name for name, _dur, _fn in SFX_SPECS]


def analyze_wav(path: Path) -> Dict[str, object]:
    """Read a WAV and return format, level, loop-edge and spectral metrics."""
    raw = path.read_bytes()
    riff_ok = len(raw) >= 44 and raw[0:4] == b"RIFF" and raw[8:12] == b"WAVE"
    size_ok = len(raw) >= 44 and int.from_bytes(raw[4:8], "little") == len(raw) - 8
    with wave.open(str(path), "rb") as w:
        ch = w.getnchannels()
        sw = w.getsampwidth()
        fr = w.getframerate()
        nframes = w.getnframes()
        comp = w.getcomptype()
        pcm = np.frombuffer(w.readframes(nframes), dtype="<i2")
    x = pcm.astype(np.float64) / 32768.0
    peak = float(np.max(np.abs(x))) if len(x) else 0.0
    rms = float(np.sqrt(np.mean(x * x))) if len(x) else 0.0
    dc = float(np.mean(x)) if len(x) else 0.0
    frames = len(x)
    if frames > 32:
        spec = np.abs(np.fft.rfft(x))
        freqs = np.fft.rfftfreq(frames, 1.0 / max(1, fr))
        mag_sum = float(np.sum(spec)) + 1e-12
        centroid = float(np.sum(spec * freqs) / mag_sum)
        # Coarse energy split for sanity (low <250 Hz, mid 250-4000, high >4000).
        e = spec * spec
        etot = float(np.sum(e)) + 1e-20
        low_frac = float(np.sum(e[freqs < 250.0]) / etot)
        high_frac = float(np.sum(e[freqs > 4000.0]) / etot)
    else:
        centroid = low_frac = high_frac = 0.0
    first = float(x[0]) if frames else 0.0
    last = float(x[-1]) if frames else 0.0
    edge_abs = max(abs(first), abs(last))
    seam_jump = abs(last - first)
    # Small window at each edge (0.2 ms = 4 samples) to confirm the fade.
    edge_win = max(float(np.max(np.abs(x[:4]))), float(np.max(np.abs(x[-4:])))) if frames >= 8 else edge_abs
    clipped = int(np.sum(np.abs(x) > 0.999))
    finite = bool(np.all(np.isfinite(x)))
    # Quietest 0.25 s window (used to prove music never drops to silence).
    win = max(1, int(round(0.25 * max(1, fr))))
    nwin = frames // win
    if nwin > 0:
        chunks = x[: nwin * win].reshape(nwin, win)
        min_win_rms = float(np.min(np.sqrt(np.mean(chunks * chunks, axis=1))))
    else:
        min_win_rms = rms
    return {
        "riff_ok": bool(riff_ok and size_ok),
        "channels": ch, "sampwidth": sw, "framerate": fr, "comptype": comp,
        "frames": frames, "duration": frames / float(fr) if fr else 0.0,
        "peak": peak, "rms": rms, "dc": dc, "centroid": centroid,
        "low_frac": low_frac, "high_frac": high_frac,
        "edge_abs": edge_abs, "seam_jump": seam_jump, "edge_win": edge_win,
        "min_win_rms": min_win_rms,
        "clipped": clipped, "finite": finite, "size": len(raw),
    }


def verify_outputs() -> Tuple[bool, List[str], Dict[str, Dict[str, object]]]:
    """Validate every required WAV against format, duration, level and loop rules."""
    errors: List[str] = []
    metrics: Dict[str, Dict[str, object]] = {}
    for name in REQUIRED_MUSIC + REQUIRED_SFX:
        path = OUT_DIR / f"{name}.wav"
        if not path.is_file():
            errors.append(f"{name}: missing file")
            continue
        m = analyze_wav(path)
        metrics[name] = m
        if not m["riff_ok"]:
            errors.append(f"{name}: invalid RIFF/WAVE header or size")
        if m["channels"] != 1 or m["sampwidth"] != 2 or m["framerate"] != SR or m["comptype"] != "NONE":
            errors.append(f"{name}: bad format ch={m['channels']} sw={m['sampwidth']} sr={m['framerate']} comp={m['comptype']}")
        if not m["finite"]:
            errors.append(f"{name}: non-finite samples")
        if m["clipped"] > 0 or m["peak"] > 0.999:
            errors.append(f"{name}: clipping detected (peak={m['peak']:.4f}, n={m['clipped']})")
        if abs(m["peak"] - TARGET_PEAK_LIN) > 0.012:
            errors.append(f"{name}: peak {m['peak']:.4f} is not near -1 dBFS target")
        if m["rms"] < 0.015:
            errors.append(f"{name}: suspiciously quiet/silent (rms={m['rms']:.4f})")
        if abs(m["dc"]) > 0.002:
            errors.append(f"{name}: DC offset too high ({m['dc']:.4f})")
        if name in MUSIC_META:
            if not (m["edge_abs"] <= 0.002 and m["seam_jump"] <= 0.002 and m["edge_win"] <= 0.01):
                errors.append(f"{name}: loop discontinuity edge={m['edge_abs']:.5f} jump={m['seam_jump']:.5f} win={m['edge_win']:.5f}")
        elif m["edge_abs"] > 0.002:
            errors.append(f"{name}: SFX edge not silent ({m['edge_abs']:.5f})")
        if name in MUSIC_META:
            bpm, bars = MUSIC_META[name]
            expected = bars * 4.0 * 60.0 / bpm
            dur = float(m["duration"])
            if not (20.0 <= dur <= 40.0):
                errors.append(f"{name}: music duration {dur:.3f}s outside 20..40s")
            if abs(dur - expected) > 0.02:
                errors.append(f"{name}: duration {dur:.3f}s differs from expected {expected:.3f}s")
            if name == "bgm_result" and not (20.0 <= dur <= 28.0):
                errors.append(f"{name}: result theme duration {dur:.3f}s outside 20..28s")
            elif name != "bgm_result" and not (24.0 <= dur <= 36.0):
                errors.append(f"{name}: music duration {dur:.3f}s outside ideal 24..36s")
            if float(m["min_win_rms"]) < 0.01:
                errors.append(f"{name}: silent/stalled 0.25s window (min RMS {m['min_win_rms']:.4f})")
            if not (150.0 <= float(m["centroid"]) <= 6000.0):
                errors.append(f"{name}: spectral centroid {float(m['centroid']):.0f} Hz outside sanity range")
        else:
            target = next(d for n, d, _f in SFX_SPECS if n == name)
            if abs(float(m["duration"]) - target) > 0.002:
                errors.append(f"{name}: SFX duration {m['duration']:.3f}s != {target:.2f}s")
            if bool(m["low_frac"] + m["high_frac"] <= 0.0001) or not (40.0 <= float(m["centroid"]) <= 10000.0):
                errors.append(f"{name}: spectral sanity check failed (centroid {float(m['centroid']):.0f} Hz)")
    total_size = sum(int(metrics[n]["size"]) for n in metrics if n in metrics)
    if total_size > 35 * 1024 * 1024:
        errors.append(f"total audio size {total_size / 1048576.0:.2f} MB exceeds 35 MB")
    # Report unexpected WAVs in the output directory (not a failure, just visibility).
    expected_files = {f"{n}.wav" for n in REQUIRED_MUSIC + REQUIRED_SFX}
    for p in sorted(OUT_DIR.glob("*.wav")):
        if p.name not in expected_files:
            print(f"[note] extra WAV present (not owned by this run): {p.name}")
    return len(errors) == 0, errors, metrics


def format_report(metrics: Dict[str, Dict[str, object]], errors: List[str], total_size: int, elapsed: float) -> str:
    lines: List[str] = []
    lines.append("刃響 — BLADE ECHO — Audio Generation Report")
    lines.append("=" * 104)
    lines.append(f"Format: PCM 16-bit mono {SR} Hz | target peak {TARGET_PEAK_DB:.1f} dBFS | total {total_size / 1048576.0:.2f} MB | generated in {elapsed:.1f}s")
    lines.append("")
    header = f"{'file':20s} {'kind':5s} {'dur(s)':>7s} {'frames':>7s} {'peak':>6s} {'peak dB':>8s} {'rms':>6s} {'rms dB':>7s} {'centroid':>8s} {'edge':>7s} {'KB':>7s}"
    lines.append(header)
    lines.append("-" * len(header))
    for name in REQUIRED_MUSIC + REQUIRED_SFX:
        if name not in metrics:
            lines.append(f"{name:20s} MISSING")
            continue
        m = metrics[name]
        kind = "music" if name in MUSIC_META else "sfx"
        peak = float(m["peak"])
        rms = float(m["rms"])
        pk_db = 20.0 * math.log10(max(peak, 1e-9))
        rms_db = 20.0 * math.log10(max(rms, 1e-9))
        lines.append(f"{name:20s} {kind:5s} {float(m['duration']):7.3f} {int(m['frames']):7d} {peak:6.3f} {pk_db:8.2f} {rms:6.3f} {rms_db:7.2f} {float(m['centroid']):7.0f}Hz {float(m['edge_abs']):7.5f} {int(m['size'])/1024.0:7.1f}")
    lines.append("")
    lines.append("Music arrangement notes")
    lines.append("-" * 104)
    lines.append("bgm_title   D hirajoshi, 84 BPM, 12 bars. Flute main theme over warm pads, koto arpeggios, soft bass/bells.")
    lines.append("bgm_dojo    G major pentatonic, 96 BPM, 12 bars. Shamisen-style lead plucks, koto, soft pad, light percussion.")
    lines.append("bgm_result  D hirajoshi, 80 BPM, 8 bars. Calm proud variation quoting the title motif; flute, koto, bells, soft drums.")
    lines.append("bgm_ch1     D yo pentatonic, 128 BPM, 16 bars. Breathy flute lead, koto 8ths + 16th sparkle, taiko/shime groove, bass.")
    lines.append("bgm_ch2     D Phrygian, 140 BPM, 20 bars. War-march taiko, brass saw/square stabs, aggressive lead, 8th/16th bass ostinato.")
    lines.append("bgm_ch3     E Dorian, 136 BPM, 16 bars. Celesta/glass-bell 16th arpeggios, airy pad, ice lead, crisp kick/snare/rim/shaker.")
    lines.append("bgm_ch4     A minor pentatonic, 152 BPM, 20 bars. Syncopated kick/snare, 16th chugging bass, sharp saw arps, fast lead runs.")
    lines.append("bgm_ch5     D harmonic minor, 144 BPM, 20 bars. Organ drone + low pad, heavy taiko, tritone bell clusters, wailing lead.")
    lines.append("bgm_boss    E minor pentatonic, 160 BPM, 20 bars. Driving kick/snare, distorted chugging bass, aggressive lead, breaks at bars 8 & 16.")
    lines.append("bgm_endless D Phrygian, 154 BPM, 20 bars. Hypnotic taiko + breakbeat, ostinato bass, escalating layers, dark lead, F-Eb-D climax.")
    lines.append("")
    lines.append("Validation")
    lines.append("-" * 104)
    if errors:
        lines.append(f"FAILED with {len(errors)} issue(s):")
        for e in errors:
            lines.append("  - " + e)
    else:
        lines.append(f"PASS: {len(REQUIRED_MUSIC)} music + {len(REQUIRED_SFX)} SFX present and valid.")
        lines.append("Checks: RIFF/WAVE header + declared size; 22050 Hz / 1 ch / 16-bit PCM; expected duration; peak == -1 dBFS;")
        lines.append("no clipped samples (>0.999); non-silent RMS; |DC| <= 0.002; loop edges zero (first/last sample, seam jump, 4-sample window);")
        lines.append("music 24-36 s (bgm_result 20-28 s, all within 20-40 s); total size <= 35 MB; finite samples; musical spectral balance")
        lines.append("(music centroid 150-6000 Hz, SFX centroid 40-10000 Hz); no silent gap in music (quietest 0.25 s window RMS >= -40 dBFS).")
    lines.append("")
    return "\n".join(lines)


def main() -> int:
    t_start = time.time()
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    print("BLADE ECHO - generating audio assets")
    for name, fn in MUSIC_SPECS:
        t0 = time.time()
        y = fn()
        write_wav(OUT_DIR / f"{name}.wav", y)
        print(f"  [music] {name:12s} {len(y) / SR:6.2f}s  done in {time.time() - t0:4.2f}s")
    for name, _dur, fn in SFX_SPECS:
        y = fn()
        write_wav(OUT_DIR / f"{name}.wav", y)
    print(f"  [sfx]   {len(SFX_SPECS)} files generated")
    ok, errors, metrics = verify_outputs()
    elapsed = time.time() - t_start
    total_size = sum(int(m["size"]) for m in metrics.values())
    report = format_report(metrics, errors, total_size, elapsed)
    REPORT_PATH.parent.mkdir(parents=True, exist_ok=True)
    REPORT_PATH.write_text(report, encoding="utf-8", newline="\n")
    # Print the compact table + validation result.
    print("")
    print(f"{'file':20s} {'kind':5s} {'dur(s)':>7s} {'peak':>6s} {'rms':>6s} {'rms dB':>7s} {'centroid':>9s} {'edge':>7s} {'KB':>7s}")
    for name in REQUIRED_MUSIC + REQUIRED_SFX:
        if name not in metrics:
            continue
        m = metrics[name]
        kind = "music" if name in MUSIC_META else "sfx"
        rms_db = 20.0 * math.log10(max(float(m["rms"]), 1e-9))
        print(f"{name:20s} {kind:5s} {float(m['duration']):7.3f} {float(m['peak']):6.3f} {float(m['rms']):6.3f} {rms_db:7.2f} {float(m['centroid']):8.0f}Hz {float(m['edge_abs']):7.5f} {int(m['size'])/1024.0:7.1f}")
    print("")
    if ok:
        print(f"VALIDATION PASS: {len(REQUIRED_MUSIC)} music + {len(REQUIRED_SFX)} SFX, total {total_size / 1048576.0:.2f} MB, {elapsed:.1f}s. Report: {REPORT_PATH.relative_to(ROOT)}")
    else:
        print(f"VALIDATION FAILED ({len(errors)} issues):")
        for e in errors:
            print("  - " + e)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
