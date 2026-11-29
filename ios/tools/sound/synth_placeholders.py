#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Synthesize stand-in sound effects for BARKBELL (TASK-021).

Every sound the app names (`ios/App/Services/Sound/SoundEffect.swift`) is built here from code alone (sines,
noise, filters and envelopes; Python standard library only) and converted with macOS `afconvert` to
44.1 kHz 16-bit mono CAF, peaking at -3 dBFS, at the lengths of the task's table. Nothing is downloaded and
no online service is called.

The output folder (default `ios/App/Resources/Sounds`) is git-ignored. The real sounds are dropped into the
same folder under the same names; to tell the two apart this script keeps a sidecar, `standins.json`, with the
SHA-256 of every file it wrote. It never overwrites a file it did not write (or one changed since) unless
`--force`, and it drops sidecar entries whose file is no longer its own.

    python3 ios/tools/sound/synth_placeholders.py            # write every missing or stand-in file
    python3 ios/tools/sound/synth_placeholders.py --only stamp set_log
    python3 ios/tools/sound/synth_placeholders.py --check    # measure what is in the folder (real files too)
"""
import argparse
import array
import hashlib
import json
import math
import os
import random
import subprocess
import sys
import tempfile
import wave
from pathlib import Path

RATE = 44100
PEAK_DBFS = -3.0
SIDECAR = "standins.json"
DEFAULT_OUT = Path(__file__).resolve().parents[2] / "App" / "Resources" / "Sounds"

# name -> designed length in seconds (TASK-021 table; mirrors SoundEffect.nominalLength)
LENGTHS = {
    "door_kick": 0.8, "logo_sting": 2.0, "stamp": 0.5, "set_log": 0.2, "rest_bell": 1.2, "pr_hit": 0.8,
    "score_tick": 0.03, "pack_rip": 0.7, "card_flip": 0.25, "reveal_common": 0.5, "reveal_rare": 0.8,
    "reveal_legend": 1.5, "star_up": 1.2, "fanfare": 1.2, "shield_on": 0.6,
    "ui_tap": 0.06, "ui_next": 0.25, "ui_back": 0.15, "plan_built": 1.4, "workout_start": 1.2,
    "workout_finish": 1.4, "pack_drop": 0.5, "whoosh": 0.35,
}


# ---------------------------------------------------------------------------------------------------------------
# building blocks (lists of floats at RATE)

def count(seconds):
    return max(1, int(round(seconds * RATE)))


def silence(seconds):
    return [0.0] * count(seconds)


def add(into, signal, at=0.0, gain=1.0):
    """Mixes `signal` into `into` starting at `at` seconds (clipped to `into`'s length)."""
    start = int(round(at * RATE))
    for i, v in enumerate(signal):
        j = start + i
        if j >= len(into):
            break
        if j >= 0:
            into[j] += v * gain
    return into


def tone(freqs, seconds, decay, amp=1.0, attack=0.002, sweep_to=None, sweep_time=None, phase=0.0):
    """Sum of sine partials `freqs` (Hz) with an exponential decay (`decay` seconds, per partial or one for all).
    `sweep_to`: the partials glide by the same ratio to that first-partial frequency over `sweep_time`."""
    n = count(seconds)
    decays = decay if isinstance(decay, (list, tuple)) else [decay] * len(freqs)
    amps = amp if isinstance(amp, (list, tuple)) else [amp] * len(freqs)
    out = [0.0] * n
    for f0, d, a in zip(freqs, decays, amps):
        ph = phase
        for i in range(n):
            t = i / RATE
            if sweep_to is not None:
                u = min(1.0, t / (sweep_time or seconds))
                f = f0 * (sweep_to / freqs[0]) ** u
            else:
                f = f0
            ph += 2 * math.pi * f / RATE
            env = math.exp(-t / d) * (min(1.0, t / attack) if attack > 0 else 1.0)
            out[i] += a * env * math.sin(ph)
    return out


def noise(seconds, rng, decay=None, attack=0.001, amp=1.0):
    n = count(seconds)
    out = []
    for i in range(n):
        t = i / RATE
        env = (math.exp(-t / decay) if decay else 1.0) * (min(1.0, t / attack) if attack > 0 else 1.0)
        out.append(amp * env * rng.uniform(-1.0, 1.0))
    return out


def biquad(signal, kind, freq, q=0.707):
    """RBJ cookbook low-pass, high-pass or band-pass (constant peak) filter."""
    w = 2 * math.pi * freq / RATE
    cw, sw = math.cos(w), math.sin(w)
    alpha = sw / (2 * q)
    if kind == "low":
        b0, b1, b2 = (1 - cw) / 2, 1 - cw, (1 - cw) / 2
    elif kind == "high":
        b0, b1, b2 = (1 + cw) / 2, -(1 + cw), (1 + cw) / 2
    else:
        b0, b1, b2 = alpha, 0.0, -alpha
    a0, a1, a2 = 1 + alpha, -2 * cw, 1 - alpha
    b0, b1, b2, a1, a2 = b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0
    x1 = x2 = y1 = y2 = 0.0
    out = []
    for x in signal:
        y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2, x1, y2, y1 = x1, x, y1, y
        out.append(y)
    return out


def envelope(signal, points):
    """Multiplies by a piecewise-linear envelope through (seconds, level) points."""
    out = []
    for i, v in enumerate(signal):
        t = i / RATE
        level = points[-1][1]
        for (t0, l0), (t1, l1) in zip(points, points[1:]):
            if t0 <= t <= t1:
                level = l0 + (l1 - l0) * ((t - t0) / max(1e-9, t1 - t0))
                break
        if t < points[0][0]:
            level = points[0][1]
        out.append(v * level)
    return out


def drive(signal, gain):
    """Soft clipping (tanh) for grit."""
    return [math.tanh(v * gain) for v in signal]


def saw(freq, seconds, harmonics=24, decay=10.0, attack=0.004, amp=1.0):
    """Band-limited sawtooth by additive harmonics below 9 kHz."""
    parts = [freq * k for k in range(1, harmonics + 1) if freq * k < 9000]
    return tone(parts, seconds, decay, amp=[amp / k for k in range(1, len(parts) + 1)], attack=attack)


# ---------------------------------------------------------------------------------------------------------------
# the sounds

def door_kick(rng):
    out = silence(0.8)
    add(out, tone([110], 0.5, 0.11, sweep_to=42, sweep_time=0.16, attack=0.001))      # the boot's thump
    add(out, tone([182, 297], 0.4, [0.09, 0.06], amp=[0.5, 0.3], attack=0.001))      # wood body
    add(out, biquad(noise(0.12, rng, decay=0.025), "band", 1800, 1.1), gain=1.6)     # crack
    rattle = noise(0.55, rng)
    clicks = [0.0] * len(rattle)
    t = 0.0
    while t < 0.5:
        add(clicks, [math.exp(-i / (RATE * 0.004)) for i in range(count(0.03))], at=t, gain=rng.uniform(0.3, 1.0))
        t += rng.uniform(0.018, 0.04)
    rattle = biquad([r * c for r, c in zip(rattle, clicks)], "low", 950)
    add(out, envelope(rattle, [(0, 0.0), (0.02, 0.7), (0.55, 0.0)]), at=0.1, gain=0.8)  # door rattling in its frame
    return out


def logo_sting(rng):
    out = silence(2.0)
    for at, top, gain in ((0.0, 560, 1.0), (0.2, 470, 0.85)):                         # bark, bark
        voice = tone([top * k for k in range(1, 9)], 0.22, 0.09, amp=[1 / k for k in range(1, 9)], attack=0.008,
                     sweep_to=top * 0.55, sweep_time=0.16)
        breath = noise(0.2, rng, decay=0.07, attack=0.004)
        bark = [v + 0.35 * b for v, b in zip(voice, breath)]
        bark = [a + b for a, b in zip(biquad(bark, "band", 900, 1.4), biquad(bark, "band", 2300, 2.0))]
        add(out, drive(bark, 3.0), at=at, gain=gain)
    plate = tone([233, 611, 1107, 1873, 2690], 1.55, [1.1, 0.8, 0.55, 0.35, 0.22],
                 amp=[1.0, 0.7, 0.5, 0.35, 0.25], attack=0.001)
    add(out, plate, at=0.42, gain=0.7)                                                 # iron plate
    add(out, biquad(noise(0.05, rng, decay=0.01), "high", 2500), at=0.42, gain=0.6)
    stab = [0.0] * count(1.5)
    for f in (82.41, 123.47, 164.81):                                                  # E5 power chord
        add(stab, saw(f, 1.5, decay=0.7, attack=0.005))
    stab = biquad(drive(stab, 5.0), "low", 3400)
    add(out, envelope(stab, [(0, 1), (1.0, 0.6), (1.5, 0.0)]), at=0.42, gain=0.75)    # one distorted guitar stab
    return out


def stamp(rng):
    out = silence(0.5)
    add(out, tone([72], 0.3, 0.075, sweep_to=40, sweep_time=0.08, attack=0.001))
    add(out, biquad(noise(0.1, rng, decay=0.03), "low", 1200), gain=1.2)               # rubber on the pad
    add(out, biquad(noise(0.15, rng, decay=0.05), "high", 3000), at=0.005, gain=0.35)  # paper
    return out


def set_log(rng):
    out = silence(0.2)
    add(out, tone([2150, 3480, 5210, 6900], 0.2, [0.09, 0.06, 0.04, 0.03], amp=[1, 0.6, 0.4, 0.25], attack=0.0005))
    add(out, biquad(noise(0.01, rng, decay=0.002), "high", 4000), gain=0.4)
    return out


def rest_bell(rng):
    out = silence(1.2)
    ratios, amps, decays = [1, 2.01, 2.76, 4.07, 5.43], [1, 0.6, 0.45, 0.3, 0.2], [0.85, 0.6, 0.45, 0.3, 0.2]
    for at in (0.0, 0.34):                                                             # ding, ding
        add(out, tone([1180 * r for r in ratios], 1.2 - at, decays, amp=amps, attack=0.001), at=at, gain=0.9)
        add(out, biquad(noise(0.02, rng, decay=0.004), "high", 3000), at=at, gain=0.5)
    return out


def pr_hit(rng):
    out = silence(0.8)
    add(out, tone([92], 0.3, 0.1, sweep_to=50, sweep_time=0.1, attack=0.001))         # the punch lands
    add(out, biquad(noise(0.1, rng, decay=0.04), "low", 2000), gain=1.0)
    rise = tone([300, 600, 900], 0.62, 10.0, amp=[1, 0.4, 0.2], sweep_to=1200, sweep_time=0.5, attack=0.03)
    add(out, envelope(rise, [(0, 0), (0.1, 0.5), (0.45, 0.6), (0.62, 0)]), at=0.08, gain=0.6)
    add(out, tone([2400, 3600], 0.25, 0.08, amp=[0.5, 0.3]), at=0.52, gain=0.5)       # a sparkle at the top
    return out


def score_tick(rng):
    out = silence(0.03)
    add(out, tone([1300], 0.03, 0.004, attack=0.0003))
    add(out, biquad(noise(0.01, rng, decay=0.0015), "high", 3500), gain=0.6)
    return out


def pack_rip(rng):
    out = silence(0.7)
    grains = [0.0] * count(0.7)
    t = 0.0
    while t < 0.62:
        add(grains, [math.exp(-i / (RATE * 0.0025)) for i in range(count(0.015))], at=t, gain=rng.uniform(0.4, 1.0))
        t += rng.uniform(0.0015, 0.004)
    hiss = noise(0.7, rng)
    torn = [h * g for h, g in zip(hiss, grains)]
    low, high = biquad(torn, "band", 1600, 0.9), biquad(torn, "band", 4200, 0.9)
    n = len(torn)
    swept = [low[i] * (1 - i / n) + high[i] * (i / n) for i in range(n)]               # the tear runs up the foil
    add(out, envelope(swept, [(0, 0), (0.04, 1), (0.45, 0.8), (0.7, 0)]))
    return out


def card_flip(rng):
    out = silence(0.25)
    add(out, envelope(biquad(noise(0.1, rng), "low", 1500), [(0, 0), (0.05, 0.25), (0.1, 0)]))  # air
    add(out, biquad(noise(0.04, rng, decay=0.008), "high", 2000), at=0.06, gain=1.2)  # snap
    add(out, tone([160], 0.12, 0.03, attack=0.001), at=0.06, gain=0.6)
    return out


def reveal(rng, seconds, boom, chord, ring, rise_to, grit):
    out = silence(seconds)
    add(out, tone([boom], 0.5, 0.12, sweep_to=boom * 0.55, sweep_time=0.12, attack=0.001))   # the slap
    add(out, biquad(noise(0.12, rng, decay=0.035), "low", 2600), gain=0.9)
    sting = tone(chord, seconds, ring, amp=[1 / (k + 1) ** 0.5 for k in range(len(chord))], attack=0.004)
    add(out, drive(sting, grit), gain=0.6)
    riser = tone([chord[0] * 2], seconds * 0.7, 10.0, sweep_to=rise_to, sweep_time=seconds * 0.6, attack=0.02)
    add(out, envelope(riser, [(0, 0), (seconds * 0.2, 0.35), (seconds * 0.7, 0)]), at=0.02, gain=0.5)
    return out


def reveal_common(rng):
    return reveal(rng, 0.5, 95, [880, 1320], 0.22, 1400, 1.2)


def reveal_rare(rng):
    return reveal(rng, 0.8, 80, [660, 990, 1320], 0.4, 2200, 1.8)


def reveal_legend(rng):
    out = reveal(rng, 1.5, 55, [523.25, 659.25, 783.99, 1046.5], 0.9, 3000, 2.6)
    add(out, biquad(noise(1.2, rng, decay=0.5), "high", 5000), at=0.05, gain=0.18)     # shimmer
    return out


def star_up(rng):
    out = silence(1.2)
    charge = tone([200, 400], 0.46, 10.0, amp=[1, 0.4], sweep_to=1000, sweep_time=0.45, attack=0.01)
    add(out, envelope(charge, [(0, 0.05), (0.44, 0.7), (0.46, 0)]))                    # charge…
    hiss = biquad(noise(0.46, rng), "high", 2500)
    add(out, envelope(hiss, [(0, 0), (0.44, 0.45), (0.46, 0)]))
    add(out, tone([55], 0.7, 0.18, sweep_to=35, sweep_time=0.2, attack=0.001), at=0.45, gain=1.1)  # …burst
    add(out, biquad(noise(0.6, rng, decay=0.14), "low", 4000), at=0.45, gain=0.8)
    add(out, tone([1568, 2093, 2637], 0.75, [0.4, 0.3, 0.25], amp=[0.5, 0.4, 0.3]), at=0.45, gain=0.5)
    return out


def fanfare(rng):
    out = silence(1.2)

    def brass(freq, seconds):
        note = [0.0] * count(seconds)
        for f, gain in ((freq, 1.0), (freq * 1.5, 0.6)):                                 # root and fifth
            add(note, saw(f, seconds, harmonics=14, decay=seconds * 1.5, attack=0.02), gain=gain)
        note = biquad(drive(note, 2.2), "low", 3200)
        return envelope(note, [(0, 1), (seconds - 0.04, 0.8), (seconds, 0)])

    add(out, brass(392.0, 0.12), at=0.0, gain=0.7)                                     # da
    add(out, brass(392.0, 0.12), at=0.15, gain=0.7)                                    # da
    add(out, brass(523.25, 0.88), at=0.3, gain=0.9)                                    # DAAA
    crunch = [0.0] * count(0.88)
    for f in (130.81, 196.0):
        add(crunch, saw(f, 0.88, decay=0.6, attack=0.005))
    add(out, envelope(biquad(drive(crunch, 4.0), "low", 2800), [(0, 1), (0.88, 0)]), at=0.3, gain=0.45)
    return out


def shield_on(rng):
    out = silence(0.6)
    add(out, tone([420, 1032, 1655, 2422, 3310], 0.6, [0.45, 0.32, 0.24, 0.17, 0.11],
                  amp=[1, 0.75, 0.55, 0.4, 0.3], attack=0.0005))
    add(out, biquad(noise(0.04, rng, decay=0.008), "high", 2200), gain=0.8)
    add(out, tone([120], 0.2, 0.05, attack=0.001), gain=0.5)
    return out


def ui_tap(rng):
    out = silence(0.06)
    add(out, tone([1900, 3100], 0.06, [0.012, 0.008], amp=[1, 0.5], attack=0.0004))
    add(out, biquad(noise(0.012, rng, decay=0.002), "high", 3000), gain=0.5)
    return out


def ui_next(rng):
    out = silence(0.25)
    add(out, tone([150, 92], 0.25, [0.07, 0.11], amp=[1, 0.8], attack=0.001, sweep_to=70, sweep_time=0.1))
    add(out, biquad(noise(0.05, rng, decay=0.012), "band", 1800, q=1.2), gain=0.7)
    return out


def ui_back(rng):
    out = silence(0.15)
    add(out, tone([420], 0.15, 0.04, attack=0.001, sweep_to=260, sweep_time=0.08))
    add(out, biquad(noise(0.02, rng, decay=0.004), "high", 2500), gain=0.3)
    return out


def plan_built(rng):
    out = silence(1.4)
    for step, freq in enumerate([1250, 1480, 1760, 2090, 2350]):
        add(out, tone([freq, freq * 2.4], 0.3, [0.06, 0.03], amp=[1, 0.4], attack=0.0005), at=0.11 * step, gain=0.6)
        add(out, biquad(noise(0.03, rng, decay=0.006), "band", 2200, q=1.5), at=0.11 * step, gain=0.4)
    add(out, tone([880, 1320, 1760, 2640], 0.8, [0.5, 0.4, 0.3, 0.2], amp=[1, 0.7, 0.5, 0.3], attack=0.002), at=0.6)
    return out


def workout_start(rng):
    out = silence(1.2)
    add(out, tone([1180, 2360, 3550, 4720], 1.2, [0.7, 0.5, 0.3, 0.2], amp=[1, 0.6, 0.35, 0.2], attack=0.001))
    add(out, tone([70, 110], 0.35, [0.12, 0.09], amp=[1, 0.7], attack=0.001, sweep_to=48, sweep_time=0.15), gain=0.9)
    add(out, biquad(noise(0.08, rng, decay=0.02), "band", 900, q=0.9), gain=0.6)
    return out


def workout_finish(rng):
    out = silence(1.4)
    for step in range(3):
        add(out, tone([1180, 2360, 3550, 4720], 0.9, [0.45, 0.3, 0.2, 0.12], amp=[1, 0.6, 0.35, 0.2], attack=0.001),
            at=0.17 * step, gain=0.8)
    return out


def pack_drop(rng):
    out = silence(0.5)
    add(out, tone([120, 78], 0.4, [0.09, 0.13], amp=[1, 0.8], attack=0.001, sweep_to=55, sweep_time=0.12))
    add(out, biquad(noise(0.18, rng, decay=0.05), "high", 4500), gain=0.5)
    return out


def whoosh(rng):
    out = silence(0.35)
    swept = biquad(noise(0.35, rng), "band", 1400, q=0.8)
    add(out, envelope(swept, [(0, 0), (0.16, 1), (0.35, 0)]))
    return out


SOUNDS = {name: globals()[name] for name in LENGTHS}


# ---------------------------------------------------------------------------------------------------------------
# rendering and files

def render(name):
    """The finished samples of one sound: exact length, short fade at the end, peak at PEAK_DBFS."""
    rng = random.Random(name)  # deterministic: the same bytes on every run
    samples = SOUNDS[name](rng)
    n = count(LENGTHS[name])
    samples = (samples + [0.0] * n)[:n]
    fade = min(count(0.012), n // 3)
    for i in range(fade):
        samples[n - 1 - i] *= i / fade
    peak = max(abs(v) for v in samples) or 1.0
    scale = 10 ** (PEAK_DBFS / 20) / peak
    return [v * scale for v in samples]


def write_wav(path, samples):
    data = array.array("h", (max(-32767, min(32767, int(round(v * 32767)))) for v in samples))
    if sys.byteorder == "big":
        data.byteswap()
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(data.tobytes())


def to_caf(wav, caf):
    subprocess.run(["afconvert", "-f", "caff", "-d", f"LEI16@{RATE}", "-c", "1", str(wav), str(caf)],
                   check=True, capture_output=True)


def sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def load_sidecar(folder):
    try:
        return json.loads((folder / SIDECAR).read_text())
    except (OSError, ValueError):
        return {}


def is_standin(folder, sidecar, file_name):
    entry = sidecar.get("files", {}).get(file_name)
    target = folder / file_name
    return bool(entry) and target.exists() and sha256(target) == entry.get("sha256")


def measure(path):
    """(seconds, peak dBFS, clipped samples, channels, rate) of any audio file, decoded with afconvert."""
    with tempfile.TemporaryDirectory() as tmp:
        wav = Path(tmp) / "m.wav"
        subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16", str(path), str(wav)], check=True, capture_output=True)
        with wave.open(str(wav), "rb") as w:
            frames, channels, rate = w.getnframes(), w.getnchannels(), w.getframerate()
            data = array.array("h", w.readframes(frames))
    if sys.byteorder == "big":
        data.byteswap()
    peak = max((abs(v) for v in data), default=0)
    clipped = sum(1 for v in data if abs(v) >= 32767)
    return frames / rate, (20 * math.log10(peak / 32767) if peak else -math.inf), clipped, channels, rate


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT, help="folder (default: ios/App/Resources/Sounds)")
    parser.add_argument("--only", nargs="+", choices=sorted(LENGTHS), help="just these sounds")
    parser.add_argument("--force", action="store_true", help="also overwrite files this script did not write")
    parser.add_argument("--check", action="store_true", help="measure the files in the folder, write nothing")
    args = parser.parse_args(argv)
    folder = args.out
    names = args.only or list(LENGTHS)

    if args.check:
        sidecar = load_sidecar(folder)
        problems = 0
        for name in names:
            path = folder / (name + ".caf")
            if not path.exists():
                print(f"{name:14} missing")
                problems += 1
                continue
            seconds, peak, clipped, channels, rate = measure(path)
            kind = "stand-in" if is_standin(folder, sidecar, path.name) else "real"
            flags = []
            if abs(seconds - LENGTHS[name]) > max(0.05, LENGTHS[name] * 0.25):
                flags.append(f"length {seconds:.2f}s vs {LENGTHS[name]}s")
            if clipped:
                flags.append(f"{clipped} clipped samples")
            if peak > -0.5:
                flags.append("peak above -0.5 dBFS")
            if channels != 1 or rate != RATE:
                flags.append(f"{channels} ch @ {rate} Hz")
            problems += bool(flags)
            print(f"{name:14} {kind:8} {seconds:5.2f}s  peak {peak:6.1f} dBFS  {'; '.join(flags) or 'ok'}")
        return 1 if problems else 0

    folder.mkdir(parents=True, exist_ok=True)
    sidecar = load_sidecar(folder)
    files = sidecar.get("files", {})
    # Entries whose file was replaced (the real sound) or removed are no longer stand-ins.
    files = {k: v for k, v in files.items() if is_standin(folder, {"files": files}, k)}
    refused = []
    with tempfile.TemporaryDirectory() as tmp:
        for name in names:
            file_name = name + ".caf"
            target = folder / file_name
            if target.exists() and file_name not in files and not args.force:
                refused.append(file_name)
                print(f"{name:14} kept: not written by this script (or changed since); --force overwrites it")
                continue
            samples = render(name)
            wav = Path(tmp) / (name + ".wav")
            write_wav(wav, samples)
            staged = Path(tmp) / file_name
            to_caf(wav, staged)
            os.replace(staged, target)
            files[file_name] = {"sha256": sha256(target), "seconds": LENGTHS[name]}
            peak = 20 * math.log10(max(abs(v) for v in samples))
            print(f"{name:14} wrote {LENGTHS[name]:.2f}s  peak {peak:.1f} dBFS")
    sidecar = {
        "generator": "ios/tools/sound/synth_placeholders.py",
        "note": "Synthesized stand-ins (TASK-021). A file listed here with this digest is a stand-in; any other "
                "file in this folder is a real sound and is never overwritten without --force.",
        "files": dict(sorted(files.items())),
    }
    (folder / SIDECAR).write_text(json.dumps(sidecar, indent=2) + "\n")
    if refused:
        print(f"{len(refused)} file(s) kept as they are: {', '.join(refused)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
