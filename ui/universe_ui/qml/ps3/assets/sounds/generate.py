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


GLASS = ((1, 1.0), (2.76, 0.35), (5.4, 0.12))
SOFT = ((1, 1.0), (2, 0.18))

write("tick", room(mix((0, tone(1760, 34, 0.30, 0.001, 5.0, GLASS)), (0, air(12, 0.25, 6000)))), 0.34)
write("edge", tone(392, 70, 0.3, 0.002, 4.0, SOFT), 0.25)
write("ok", room(mix((0, tone(1175, 150, 0.4, 0.002, 4.5, GLASS)), (55, tone(1760, 260, 0.35, 0.002, 4.5, GLASS)))), 0.55)
write("select", room(mix((0, tone(1319, 110, 0.4, 0.002, 4.5, GLASS)), (30, tone(1976, 120, 0.2, 0.002, 4.5)))), 0.45)
write("back", room(mix((0, tone(1175, 110, 0.35, 0.002, 4.5, GLASS)), (50, tone(784, 200, 0.35, 0.002, 4.5, GLASS)))), 0.45)
write("open", room(mix((0, air(160, 0.5, 2500)), (20, tone(880, 200, 0.2, 0.02, 3.5, SOFT, 0.5)))), 0.4)
write("panel", room(mix((0, air(180, 0.5, 1800, 9)), (0, tone(660, 180, 0.15, 0.03, 3.5, SOFT, 0.3)))), 0.35)
write("home", room(mix((0, tone(988, 160, 0.35, 0.004, 4.0, SOFT)), (60, tone(1319, 260, 0.3, 0.004, 4.0, SOFT)))), 0.45)
write("type", tone(2093, 24, 0.25, 0.001, 5.0, GLASS), 0.3)
write(
    "launch",
    room(mix((0, air(900, 0.6, 1400, 11)), (0, tone(392, 1100, 0.2, 0.05, 2.5, SOFT)), (90, tone(587, 1000, 0.2, 0.05, 2.5, SOFT)),
             (180, tone(880, 1200, 0.18, 0.08, 2.5, SOFT)))),
    0.6,
)
boot = [
    (0, tone(f, 4200, g, 1.4, 1.6, ((1, 1.0), (2, 0.25), (3, 0.08))))
    for f, g in ((130.8, 0.3), (196.0, 0.25), (261.6, 0.2), (329.6, 0.16), (392.0, 0.14), (523.3, 0.08))
]
write("boot", room(mix(*boot, (0, air(3800, 0.25, 900, 17)), (1600, tone(1568, 1800, 0.08, 0.2, 2.5, GLASS)))), 0.7)
