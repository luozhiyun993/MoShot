#!/usr/bin/env python3
"""Synthesizes the soundtrack for the MoShot intro video: out/music.wav.

Everything is generated here from sine waves and noise, so there is no third-party audio to
license. The tempo is 120 BPM (a bar is 2 s) and the video's scene cuts sit on bar lines.
Sound effects are placed from out/cues.json, which render.mjs writes from the animation
timeline, so they stay in sync when the animation timing changes.

    python3 music.py            # needs numpy
    OUT=out/shot python3 music.py   # for the video rendered into that folder
"""
import json
import os
import wave
from pathlib import Path

import numpy as np

SR = 48000
BEAT = 0.5
BAR = 2.0
OUT = Path(__file__).parent / os.environ.get("OUT", "out")
CUES = json.loads((OUT / "cues.json").read_text())
DUR = float(CUES["duration"])
N = int(SR * DUR)
TAIL = SR * 4
rng = np.random.default_rng(7)

SEMITONE = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}


def hz(name: str) -> float:
    midi = SEMITONE[name[0]] + (1 if "#" in name else 0) + 12 * (int(name[-1]) + 1)
    return 440.0 * 2 ** ((midi - 69) / 12)


def seconds(n: int) -> np.ndarray:
    return np.arange(n) / SR


def edges(sig: np.ndarray, attack: float = 0.003, release: float = 0.01) -> np.ndarray:
    """Short fades at both ends so nothing starts or stops with a click."""
    n = sig.shape[-1]
    a, r = min(n, int(attack * SR)), min(n, int(release * SR))
    env = np.ones(n)
    if a:
        env[:a] = np.linspace(0, 1, a)
    if r:
        env[-r:] *= np.linspace(1, 0, r)
    return sig * env


class Bus:
    def __init__(self):
        self.buf = np.zeros((2, N + TAIL))

    def add(self, sig: np.ndarray, at: float, gain: float = 1.0, pan: float = 0.0):
        start = int(round(at * SR))
        if start < 0:
            sig, start = sig[..., -start:], 0
        n = min(sig.shape[-1], self.buf.shape[1] - start)
        if n <= 0:
            return
        if sig.ndim == 1:
            angle = (pan + 1) * np.pi / 4
            self.buf[0, start:start + n] += sig[:n] * np.cos(angle) * gain
            self.buf[1, start:start + n] += sig[:n] * np.sin(angle) * gain
        else:
            self.buf[:, start:start + n] += sig[:, :n] * gain


def band_noise(n: int, lo: float, hi: float, stereo: bool = False) -> np.ndarray:
    """White noise limited to lo…hi Hz with soft edges."""
    def one():
        spectrum = np.fft.rfft(rng.standard_normal(n))
        f = np.fft.rfftfreq(n, 1 / SR)
        mask = 1 / (1 + (lo / np.maximum(f, 1e-6)) ** 6) / (1 + (f / hi) ** 6)
        y = np.fft.irfft(spectrum * mask, n)
        return y / (np.abs(y).max() + 1e-9)
    return np.stack([one(), one()]) if stereo else one()


# ---------------------------------------------------------------- instruments

def pluck(freq: float, dur: float = 0.7, bright: float = 1.0) -> np.ndarray:
    n = int(dur * SR)
    t = seconds(n)
    out = np.zeros((2, n))
    for cents, pan in ((-6, -0.55), (6, 0.55)):
        f = freq * 2 ** (cents / 1200)
        y = np.zeros(n)
        k = 1
        while k * f < 9000 and k <= 14:
            y += (1 / k) * np.exp(-t * (2.6 + k * 2.1 / bright)) * np.sin(2 * np.pi * k * f * t)
            k += 1
        angle = (pan + 1) * np.pi / 4
        out[0] += y * np.cos(angle)
        out[1] += y * np.sin(angle)
    return edges(out, 0.002, 0.03)


def pad(freq: float, dur: float, bright: float = 1.0, attack: float = 0.3, release: float = 0.6) -> np.ndarray:
    n = int((dur + release) * SR)
    t = seconds(n)
    out = np.zeros((2, n))
    for cents, pan in ((-9, -0.8), (0, 0.0), (9, 0.8)):
        f = freq * 2 ** (cents / 1200)
        y = np.zeros(n)
        for k in range(1, 9):
            if k * f > 7000:
                break
            y += np.sin(2 * np.pi * k * f * t + rng.uniform(0, 6.28)) / k ** (2.4 - 0.7 * bright)
        angle = (pan + 1) * np.pi / 4
        out[0] += y * np.cos(angle)
        out[1] += y * np.sin(angle)
    env = np.minimum(1, t / attack) * np.minimum(1, np.maximum(0, (dur + release - t) / release))
    return out * env * (0.85 + 0.15 * np.sin(2 * np.pi * 0.4 * t))


def bass(freq: float, dur: float = 0.23) -> np.ndarray:
    n = int(dur * SR)
    t = seconds(n)
    y = np.sin(2 * np.pi * freq * t) + 0.4 * np.sin(2 * np.pi * 2 * freq * t) + 0.15 * np.sin(2 * np.pi * 3 * freq * t)
    return edges(np.tanh(1.4 * y) * np.exp(-t * 2.5), 0.004, 0.04)


def kick() -> np.ndarray:
    n = int(0.42 * SR)
    t = seconds(n)
    f = 46 + 120 * np.exp(-t / 0.028)
    y = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t / 0.15)
    click = band_noise(n, 1500, 6000) * np.exp(-t / 0.003) * 0.25
    return edges(np.tanh(1.6 * (y + click)), 0.0005, 0.03)


def clap() -> np.ndarray:
    n = int(0.32 * SR)
    t = seconds(n)
    env = np.zeros(n)
    for offset in (0.0, 0.011, 0.023):
        env = np.maximum(env, np.where(t >= offset, np.exp(-(t - offset) / 0.007), 0))
    env = np.maximum(env, np.where(t >= 0.03, 0.75 * np.exp(-(t - 0.03) / 0.07), 0))
    return edges(band_noise(n, 900, 7500, stereo=True) * env, 0.0005, 0.02)


def hat(decay: float = 0.028) -> np.ndarray:
    n = int(decay * 7 * SR)
    return edges(band_noise(n, 7500, 16000) * np.exp(-seconds(n) / decay), 0.0005, 0.005)


def epiano(freq: float, dur: float) -> np.ndarray:
    """A soft FM bell/electric-piano voice for the melody."""
    n = int((dur + 0.5) * SR)
    t = seconds(n)
    out = np.zeros((2, n))
    for cents, pan in ((-4, -0.3), (4, 0.3)):
        f = freq * 2 ** (cents / 1200)
        index = 2.0 * np.exp(-t * 5) + 0.35
        y = np.sin(2 * np.pi * f * t + index * np.sin(2 * np.pi * 2 * f * t))
        angle = (pan + 1) * np.pi / 4
        out[0] += y * np.cos(angle)
        out[1] += y * np.sin(angle)
    env = np.exp(-t / 0.9) * np.minimum(1, np.maximum(0, (dur + 0.5 - t) / 0.5))
    return edges(out * env, 0.006, 0.02)


def sweep(dur: float, lo: float, hi: float, curve: float = 2.0) -> np.ndarray:
    """Noise whose band climbs from lo to hi while it gets louder (riser / whoosh building block)."""
    n = int(dur * SR)
    t = seconds(n) / dur
    centers = np.geomspace(lo, hi, 9)
    out = np.zeros((2, n))
    for i, c in enumerate(centers):
        window = np.exp(-0.5 * ((t - i / (len(centers) - 1)) / 0.16) ** 2)
        out += band_noise(n, c / 1.5, c * 1.5, stereo=True) * window
    return out * t ** curve


def reverse_cymbal(dur: float = 0.9) -> np.ndarray:
    n = int(dur * SR)
    return edges(band_noise(n, 5000, 15000, stereo=True) * np.exp((seconds(n) - dur) / 0.22), 0.01, 0.004)


def crash(decay: float = 0.55) -> np.ndarray:
    n = int(decay * 5 * SR)
    return edges(band_noise(n, 3500, 15000, stereo=True) * np.exp(-seconds(n) / decay), 0.001, 0.05)


def boom() -> np.ndarray:
    n = int(1.6 * SR)
    t = seconds(n)
    f = 38 + 30 * np.exp(-t / 0.12)
    return edges(np.tanh(2 * np.sin(2 * np.pi * np.cumsum(f) / SR)) * np.exp(-t / 0.45), 0.001, 0.1)


def tone(freq: float, dur: float, decay: float, partials=((1, 1.0),)) -> np.ndarray:
    n = int(dur * SR)
    t = seconds(n)
    y = sum(a * np.sin(2 * np.pi * freq * k * t) for k, a in partials)
    return edges(y * np.exp(-t / decay), 0.002, 0.02)


# ---------------------------------------------------------------- effects

def ping_pong(buf: np.ndarray, time: float, feedback: float, mix: float, taps: int = 4) -> np.ndarray:
    out = buf.copy()
    step = int(time * SR)
    for k in range(1, taps + 1):
        shifted = np.zeros_like(buf)
        shifted[:, k * step:] = buf[:, :-k * step]
        if k % 2:
            shifted = shifted[::-1] * np.array([[1.0], [0.6]])
        out += shifted * mix * feedback ** (k - 1)
    return out


def reverb(buf: np.ndarray, rt: float = 1.7) -> np.ndarray:
    n = int(rt * 1.4 * SR)
    t = seconds(n)
    ir = band_noise(n, 350, 6500, stereo=True) * np.exp(-t * 6.9 / rt)
    ir[:, : int(0.012 * SR)] = 0
    ir /= np.sqrt((ir ** 2).sum(axis=1, keepdims=True))
    size = 1 << int(np.ceil(np.log2(buf.shape[1] + n)))
    wet = np.fft.irfft(np.fft.rfft(buf, size) * np.fft.rfft(ir, size), size)
    return wet[:, : buf.shape[1]]


# ---------------------------------------------------------------- the song

CHORDS = {
    "F": dict(bass="F2", pad=["F3", "A3", "C4", "G4"], arp=["F4", "A4", "C5", "F5", "C5", "A4"]),
    "C": dict(bass="C2", pad=["E3", "G3", "C4", "G4"], arp=["E4", "G4", "C5", "E5", "C5", "G4"]),
    "G": dict(bass="G2", pad=["D3", "G3", "B3", "G4"], arp=["D4", "G4", "B4", "D5", "B4", "G4"]),
    "Am": dict(bass="A2", pad=["E3", "A3", "C4", "G4"], arp=["E4", "A4", "C5", "E5", "C5", "A4"]),
}
LOOP = ["F", "C", "G", "Am"]
ARP_STEPS = [0, 3, 6, 8, 11, 14]                      # sixteenths: the 3-3-2 pattern
MELODY_A = [
    [(0, 1, "A4"), (1, 0.5, "C5"), (1.5, 1.5, "D5"), (3, 1, "C5")],
    [(0, 1.5, "E5"), (1.5, 0.5, "D5"), (2, 2, "C5")],
    [(0, 1, "B4"), (1, 0.5, "D5"), (1.5, 1.5, "G5"), (3, 1, "D5")],
    [(0, 1.5, "E5"), (1.5, 0.5, "D5"), (2, 1, "C5"), (3, 1, "A4")],
]
MELODY_B = [
    [(0, 1, "C5"), (1, 0.5, "F5"), (1.5, 1.5, "A5"), (3, 1, "G5")],
    [(0, 1.5, "G5"), (1.5, 0.5, "E5"), (2, 2, "C5")],
    [(0, 1, "D5"), (1, 0.5, "G5"), (1.5, 1.5, "B5"), (3, 1, "A5")],
    [(0, 1.5, "G5"), (1.5, 0.5, "E5"), (2, 2, "C5")],
]

drums, kicks, low, pads, plucks, lead, fx, sfx = (Bus() for _ in range(8))
KICK, CLAP, HAT, OPEN_HAT, SHAKER = kick(), clap(), hat(), hat(0.11), hat(0.014)
kick_times: list[float] = []


def chord_for(bar: int) -> str:
    return LOOP[(bar - 4) % 4]


# Where the sections are. A video that is not laid out like the 52-second ones says so in
# cues.json: when the feature grid starts, when the ending starts, and where each demo begins.
# The demo is made of four-bar phrases; the feature grid always takes the three bars before the ending.
STRUCTURE = CUES.get("structure") or {}
DEMO = float(STRUCTURE.get("demo", 8.0))
FEAT = float(STRUCTURE.get("feat", 40.0))
END = float(STRUCTURE.get("cta", 46.0))
DROPS = [float(t) for t in STRUCTURE.get("drops", [DEMO])]
FIRST_BAR, FEAT_BAR, END_BAR = int(DEMO / BAR), int(FEAT / BAR), int(END / BAR)
assert FIRST_BAR == 4 and END_BAR - FEAT_BAR == 3 and (FEAT_BAR - FIRST_BAR) % 4 == 0, "unsupported structure"

PHRASES = [
    dict(),                                               # groove only
    dict(clap=True, melody=MELODY_A),
    dict(light=True),                                     # thinner arrangement
    dict(clap=True, open_hat=True, melody=MELODY_B),
]
ENDING = dict(clap=True, open_hat=True, melody=MELODY_A)


# intro (bars 0–1): one stab per line of text, then three falling notes as the lines are struck out
for at, name in ((0.0, "Am"), (1.0, "F"), (2.0, "G")):
    for note in CHORDS[name]["pad"]:
        plucks.add(pluck(hz(note), 0.9, 1.3), at, 0.13)
    low.add(bass(hz(CHORDS[name]["bass"]), 0.5), at, 0.4)
for note in ("A2", "E3", "A3"):
    pads.add(pad(hz(note), 3.3, 0.5, attack=0.6), 0.0, 0.07)
for at, note in ((3.0, "E5"), (3.14, "D5"), (3.28, "C5")):
    plucks.add(pluck(hz(note), 0.5, 1.4), at, 0.24)
fx.add(reverse_cymbal(0.7), 3.3, 0.16)

# logo (bars 2–3): chord swell, arpeggio fades in, riser into the drop
fx.add(crash(0.5), 4.0, 0.14)
for note in CHORDS["F"]["pad"]:
    plucks.add(pluck(hz(note) * 2, 1.2, 1.5), 4.0, 0.13)
lead.add(epiano(hz("C6"), 1.2), 4.0, 0.16)
fx.add(sweep(2.0, 300, 9000), 6.0, 0.2)
fx.add(reverse_cymbal(1.0), 7.0, 0.2)
for at in (7.5, 7.75):
    kicks.add(KICK, at, 0.6)

for bar in range(2, END_BAR):
    start = bar * BAR
    groove = bar >= FIRST_BAR
    ending = bar >= FEAT_BAR
    phrase = ENDING if ending else (PHRASES[((bar - FIRST_BAR) // 4) % len(PHRASES)] if groove else {})
    name = ("F", "G")[bar - 2] if not groove else (("F", "C", "G")[bar - FEAT_BAR] if ending else chord_for(bar))
    chord = CHORDS[name]
    light = phrase.get("light", False)

    intensity = 0.55 if not groove else (1.15 if ending else 1.0)
    for note in chord["pad"]:
        pads.add(pad(hz(note), BAR, 0.8 if not groove else 1.0), start, 0.06 * intensity)

    octave = 2 if light else 1
    for i, step in enumerate(ARP_STEPS):
        at = start + step * BEAT / 4
        level = 0.24 if groove else 0.12 + 0.12 * (at - 4) / 4
        plucks.add(pluck(hz(chord["arp"][i]) * octave, 0.6, 1.2), at, level * (1.0 if i % 3 == 0 else 0.8))

    if not groove:
        continue

    for beat in range(4):
        kicks.add(KICK, start + beat * BEAT, 0.8)
        kick_times.append(start + beat * BEAT)
        drums.add(HAT, start + beat * BEAT + BEAT / 2, 0.34 if beat % 2 else 0.27, pan=0.2)
    if bar % 4 == 3 or bar == END_BAR - 1:        # push into the next phrase
        kicks.add(KICK, start + 3.5 * BEAT, 0.7)
        fx.add(reverse_cymbal(0.9), start + BAR - 0.9, 0.2)
    for eighth in range(8):
        accent = 1.0 if eighth % 2 else 0.8
        low.add(bass(hz(chord["bass"])), start + eighth * BEAT / 2, 0.42 * accent)
    if phrase.get("clap"):
        for beat in (1, 3):
            drums.add(CLAP, start + beat * BEAT, 0.5)
    if bar >= FIRST_BAR + 4:
        for sixteenth in range(16):
            drums.add(SHAKER, start + sixteenth * BEAT / 4, 0.12 if sixteenth % 4 == 2 else 0.07, pan=-0.3)
    if phrase.get("open_hat") and bar % 2:
        drums.add(OPEN_HAT, start + 3.5 * BEAT, 0.2, pan=0.2)
    if ending:
        for beat in range(4):
            drums.add(OPEN_HAT, start + beat * BEAT + BEAT / 2, 0.13, pan=0.2)

    melody = phrase.get("melody")
    if melody:
        for beat, length, note in melody[bar - FEAT_BAR if ending else (bar - FIRST_BAR) % 4]:
            lead.add(epiano(hz(note), length * BEAT), start + beat * BEAT, 0.22)

# a crash where a phrase starts, except going into a thin one, and at the feature grid
for bar in range(FIRST_BAR, FEAT_BAR + 1, 4):
    if bar == FEAT_BAR or not PHRASES[((bar - FIRST_BAR) // 4) % len(PHRASES)].get("light"):
        fx.add(crash(), bar * BAR, 0.16)
for at in DROPS:
    fx.add(boom(), at, 0.5)

# build into the ending: snare roll and riser across the last beat and a half before it
for i in range(12):
    at = END - 1.5 + i * 0.125
    drums.add(CLAP, at, 0.12 + 0.24 * i / 11)
fx.add(sweep(1.5, 400, 10000), END - 1.5, 0.2)

# outro: land on C, arpeggio climbs, long tail
fx.add(crash(0.8), END, 0.2)
fx.add(boom(), END, 0.55)
kicks.add(KICK, END, 0.9)
for note in ("C3", "G3", "E4", "G4", "D5"):
    pads.add(pad(hz(note), 3.6, 1.1, attack=0.05, release=1.8), END, 0.07)
low.add(bass(hz("C2"), 1.6), END, 0.6)
for i, note in enumerate(("C4", "E4", "G4", "C5", "E5", "G5", "C6")):
    plucks.add(pluck(hz(note), 1.4, 1.4), END + i * 0.25, 0.17)
lead.add(epiano(hz("E6"), 1.5), END + 1.75, 0.13)

# ---------------------------------------------------------------- sound effects from the timeline

POP_SCALE = [hz(n) for n in ("C5", "E5", "G5", "A5", "C6", "D6", "E6")]
pop_index = 0
for cue in CUES["cues"]:
    at, kind, gain = cue["t"], cue["type"], cue.get("gain", 1.0)
    if kind == "hit":
        n = int(0.3 * SR)
        t = seconds(n)
        thud = np.sin(2 * np.pi * np.cumsum(55 + 60 * np.exp(-t / 0.03)) / SR) * np.exp(-t / 0.09)
        sfx.add(edges(thud), at, 0.38 * gain)
    elif kind == "scratch":
        n = int(0.26 * SR)
        t = seconds(n)
        y = band_noise(n, 1800, 5200) * (0.6 + 0.4 * np.sin(2 * np.pi * 31 * t)) * np.sin(np.pi * t / 0.26) ** 0.7
        sfx.add(y, at, 0.1 * gain, pan=-0.2)
    elif kind == "whoosh":
        n = int(0.45 * SR)
        y = sweep(0.45, 500, 6000, curve=1.0) * np.sin(np.pi * seconds(n) / 0.45) ** 2
        sfx.add(y, at - 0.1, 0.16 * gain)
    elif kind == "click":
        sfx.add(tone(2100, 0.03, 0.004) + band_noise(int(0.03 * SR), 2500, 9000) * np.exp(-seconds(int(0.03 * SR)) / 0.002) * 0.6,
                at, 0.2 * gain)
    elif kind == "key":
        sfx.add(tone(1150, 0.07, 0.012) + tone(190, 0.07, 0.03) * 0.9, at, 0.3 * gain)
    elif kind == "pop":
        is_feature = FEAT <= at < FEAT + 3.0
        base = POP_SCALE[pop_index % len(POP_SCALE)] if is_feature else hz("G5")
        pop_index += is_feature
        n = int(0.16 * SR)
        t = seconds(n)
        f = base * (0.55 + 0.45 * np.minimum(1, t / 0.035))
        sfx.add(edges(np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t / 0.045)), at, 0.22 * gain)
    elif kind == "tick":
        sfx.add(tone(hz("A5"), 0.12, 0.05, ((1, 1.0), (2, 0.25))), at, 0.2 * gain)
    elif kind == "go":
        sfx.add(tone(hz("E6"), 0.5, 0.16, ((1, 1.0), (2, 0.3))), at, 0.22 * gain)
    elif kind == "ding":
        sfx.add(tone(hz("E6"), 0.9, 0.22, ((1, 1.0), (1.5, 0.5), (3, 0.12))), at, 0.13 * gain)
    elif kind == "type":
        sfx.add(tone(rng.uniform(1700, 2300), 0.025, 0.004), at, 0.1 * gain, pan=rng.uniform(-0.3, 0.3))

# ---------------------------------------------------------------- mix

duck = np.ones(N + TAIL)
curve_t = seconds(int(0.4 * SR))
curve = 1 - 0.6 * np.exp(-curve_t / 0.11) * np.minimum(1, curve_t / 0.004)
for at in kick_times:
    i = int(at * SR)
    duck[i:i + len(curve)] = np.minimum(duck[i:i + len(curve)], curve)

plucks.buf = ping_pong(plucks.buf, 0.375, 0.5, 0.3)
lead.buf = ping_pong(lead.buf, 0.375, 0.45, 0.25)

dry = (kicks.buf + low.buf * duck + pads.buf * duck + plucks.buf * (0.6 + 0.4 * duck)
       + lead.buf + drums.buf + fx.buf + sfx.buf)
wet = reverb(plucks.buf * 0.5 + lead.buf * 0.7 + pads.buf * 0.5 + drums.buf * 0.25 + fx.buf * 0.5 + sfx.buf * 0.45)
mix = (dry + 0.2 * wet)[:, :N]

fade = int(1.6 * SR)
mix[:, -fade:] *= np.linspace(1, 0, fade) ** 1.5
for label, bus in (("kick", kicks), ("bass", low), ("pad", pads), ("pluck", plucks), ("lead", lead),
                   ("drums", drums), ("fx", fx), ("sfx", sfx)):
    print(f"  {label:6s} peak {np.abs(bus.buf).max():.2f}  rms {np.sqrt((bus.buf[:, 8 * SR:40 * SR] ** 2).mean()):.3f}")
# Leave headroom, then a soft clip that only touches the loudest kick peaks.
mix *= 0.7 / np.percentile(np.abs(mix), 99.9)
print(f"  pre-clip peak {np.abs(mix).max():.2f}")
mix = np.tanh(mix)
mix *= 0.89 / np.abs(mix).max()

OUT.mkdir(exist_ok=True)
with wave.open(str(OUT / "music.wav"), "wb") as f:
    f.setnchannels(2)
    f.setsampwidth(2)
    f.setframerate(SR)
    f.writeframes((mix.T * 32767).astype("<i2").tobytes())
rms = 20 * np.log10(np.sqrt((mix ** 2).mean()))
print(f"music: {OUT / 'music.wav'}  {DUR:.0f} s, peak {20 * np.log10(np.abs(mix).max()):.1f} dBFS, rms {rms:.1f} dBFS, {len(CUES['cues'])} cues")
