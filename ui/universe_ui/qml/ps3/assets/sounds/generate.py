import math
import os
import random
import sys
import wave
from array import array
from itertools import chain

RATE = 48000
OUT = os.path.dirname(os.path.abspath(__file__))


def tone(freq, ms, gain=0.5, attack=0.002, decay=4.0, harmonics=((1, 1.0),), sweep=0.0):
    n = int(RATE * ms / 1000)
    out = []
    phase = 0.0
    for i in range(n):
        t = i / RATE
        phase += 2 * math.pi * freq * (1.0 + sweep * t / (ms / 1000)) / RATE
        env = min(1.0, t / attack) * math.exp(-decay * t / (ms / 1000))
        out.append(gain * env * sum(g * math.sin(phase * k) for k, g in harmonics))
    return out


def air(ms, gain=0.3, cutoff=3000.0, seed=3):
    rng = random.Random(seed)
    n = int(RATE * ms / 1000)
    a = 1 - math.exp(-2 * math.pi * cutoff / RATE)
    lp = 0.0
    out = []
    for i in range(n):
        lp += a * (rng.uniform(-1, 1) - lp)
        out.append(gain * lp * math.sin(math.pi * i / n) ** 2)
    return out


def mix(*parts):
    buf = [0.0] * max(int(RATE * at / 1000) + len(p) for at, p in parts)
    for at, samples in parts:
        offset = int(RATE * at / 1000)
        for i, s in enumerate(samples):
            buf[offset + i] += s
    return buf


def room(samples, taps=((23, 0.22), (37, 0.15), (59, 0.09))):
    return mix((0, samples), *[(at, [s * g for s in samples]) for at, g in taps])


def write(name, samples, peak=0.85):
    top = max(abs(s) for s in samples)
    scale = min(1.0, peak / top) * 32767
    pcm = array("h", (int(s * scale) for s in chain.from_iterable(zip(samples, samples, strict=True))))
    if sys.byteorder != "little":
        pcm.byteswap()
    with wave.open(os.path.join(OUT, name + ".wav"), "wb") as w:
        w.setparams((2, 2, RATE, 0, "NONE", "not compressed"))
        w.writeframes(pcm.tobytes())


SOFT = ((1, 1.0), (2, 0.18))


# The cursor click as measured on the console (research/motion-ps3.md): pitch, envelope and level, synthesised.
def click(freq):
    out = []
    for i in range(int(RATE * 0.030)):
        t = i / RATE
        env = t / 0.003 if t < 0.003 else math.exp(-(t - 0.003) / 0.0027) + 0.12 * math.exp(-(t - 0.003) / 0.03)
        env *= min(1.0, (0.030 - t) / 0.004)
        partials = ((1.0, 1.0), (1.30, 0.16), (0.713, 0.14), (0.419, 0.12), (0.914, 0.12))
        out.append(env * sum(g * math.sin(2 * math.pi * freq * k * t) for k, g in partials))
    return out


for name in ("tick", "ok", "select", "open", "panel", "home"):
    write(name, click(6837), 0.154)
write("back", click(6453), 0.074)
write("type", click(6837), 0.09)
# The gameboot sound starts 630 ms after the press, with the logo.
write("launch", mix((0, [0.0] * int(RATE * 0.63)), (630, room(tone(2341, 900, 0.3, 0.06, 3.0, SOFT)))), 0.2)
thumps = [(at, tone(70, 160, 0.5, 0.004, 5.0, SOFT)) for at in (0, 180, 420)]
chord = [(600, tone(f, 7000, g, 2.8, 2.2, ((1, 1.0),))) for f, g in ((420, 0.3), (840, 0.18), (1270, 0.1), (210, 0.12))]
write("boot", room(mix(*thumps, *chord)), 0.5)
