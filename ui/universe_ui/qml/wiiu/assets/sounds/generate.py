import math
import os
import random
import struct
import wave

RATE = 48000
OUT = os.path.dirname(os.path.abspath(__file__))


def at(ms):
    return int(RATE * ms / 1000)


def envelope(n, attack, fall):
    a = max(1, at(attack))
    k = fall / 20 * math.log(10) / RATE
    tail = max(1, at(3))
    return [min(1.0, (i + 1) / a) * math.exp(k * max(0, i - a)) * min(1.0, (n - i) / tail) for i in range(n)]


# fall: dB per second after the attack; glide: ms from freq to `to`.
def tone(freq, ms, gain, attack=1.0, fall=-600, to=None, glide=0, harm=((1, 1.0),)):
    n = at(ms)
    env = envelope(n, attack, fall)
    g = max(1, at(glide))
    out = []
    phase = 0.0
    for i in range(n):
        f = freq if to is None else freq + (to - freq) * min(1.0, i / g)
        phase += 2 * math.pi * f / RATE
        out.append(gain * env[i] * sum(h * math.sin(k * phase) for k, h in harm))
    return out


def bandpass(samples, lo, hi):
    fc = math.sqrt(lo * hi)
    w = 2 * math.pi * fc / RATE
    alpha = math.sin(w) / (2 * fc / (hi - lo))
    b0, b2, a0, a1, a2 = alpha, -alpha, 1 + alpha, -2 * math.cos(w), 1 - alpha
    for _ in range(2):
        x1 = x2 = y1 = y2 = 0.0
        out = []
        for x in samples:
            y = (b0 * x + b2 * x2 - a1 * y1 - a2 * y2) / a0
            x2, x1, y2, y1 = x1, x, y1, y
            out.append(y)
        samples = out
    return samples


def noise(ms, gain, lo, hi, attack=0.3, fall=-2500, seed=1):
    rnd = random.Random(seed)
    n = at(ms)
    env = envelope(n, attack, fall)
    raw = bandpass([rnd.uniform(-1, 1) for _ in range(n)], lo, hi)
    peak = max(1e-9, *(abs(s) for s in raw))
    return [gain * e * s / peak for e, s in zip(env, raw, strict=True)]


def mix(*parts):
    n = max(at(p[0]) + len(p[1]) for p in parts)
    buf = [0.0] * n
    for offset, samples in parts:
        o = at(offset)
        for i, s in enumerate(samples):
            buf[o + i] += s
    return buf


def echo(samples, ms, gain):
    return mix((0, samples), (ms, [s * gain for s in samples]))


def write(name, samples, level):
    win = at(10)
    loud = max(math.sqrt(sum(s * s for s in samples[i : i + win]) / win) for i in range(0, max(1, len(samples) - win), win // 4))
    k = 10 ** (level / 20) / max(1e-9, loud)
    peak = max(abs(s) for s in samples) * k
    k *= min(1.0, 0.95 / peak)
    with wave.open(os.path.join(OUT, name + ".wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, s * k)) * 32767)) for s in samples))


# parts: (frequency ratio, gain, fall) per partial, each decaying on its own.
def bell(freq, ms, gain, attack, parts, to=None, glide=0):
    return mix(*[(0, tone(freq * r, ms, gain * g, attack=attack, fall=f, to=None if to is None else to * r, glide=glide)) for r, g, f in parts])


def hit(ms, gain, lo=300, hi=16000, seed=1):
    return noise(ms, gain, lo, hi, attack=0.3, fall=-3000, seed=seed)


def glass(freq, ms=24, gain=1.0, seed=1):
    return mix(
        (0, bell(freq, ms, gain, 0.4, ((1, 1.0, -2400), (1.511, 0.5, -2800), (2.15, 0.14, -3200), (2.82, 0.1, -3600)))),
        (0, noise(6, gain * 0.25, 6000, 15000, fall=-3200, seed=seed)),
    )


def chime(freq, ms, gain=1.0, fall=-160):
    return bell(freq, ms, gain, 3, ((1, 1.0, fall), (2.0, 0.22, fall * 2), (3.01, 0.08, fall * 3), (4.2, 0.04, fall * 5)))


def notes(step, *freqs, ms=220, fall=-160):
    return mix(*[(i * step, chime(f, ms, fall=fall)) for i, f in enumerate(freqs)])


def air(ms, gain, lo, hi, attack, fall, seed):
    return noise(ms, gain, lo, hi, attack=attack, fall=fall, seed=seed)


# Name: (samples, loudness in dBFS over the loudest 10 ms).
SOUNDS = {
    "tick": (glass(4700, seed=1), -19),
    "tick-tile": (glass(4700, seed=1), -19),
    "tick-side": (glass(3520, seed=2), -19),
    "edge": (mix((0, chime(523, 90, fall=-700)), (0, air(30, 0.35, 300, 900, 2, -1500, 3))), -22),
    "ok": (notes(45, 1568, 2349, ms=190, fall=-220), -14),
    "back": (notes(45, 1568, 1047, ms=170, fall=-260), -14),
    "open": (mix((0, chime(880, 180, fall=-240)), (0, air(120, 0.3, 1500, 6000, 50, -500, 4))), -16),
    "tab": (glass(2637, ms=30, seed=5), -18),
    "select": (notes(35, 2093, 2637, ms=90, fall=-500), -17),
    "deselect": (notes(35, 2637, 2093, ms=90, fall=-500), -17),
    "type": (glass(3136, ms=16, seed=6), -22),
    "page": (mix((0, air(240, 1.0, 1800, 7000, 90, -260, 7)), (60, chime(2093, 120, 0.25, fall=-400))), -20),
    "swap": (mix((0, air(420, 1.0, 900, 5000, 150, -180, 8)), (120, notes(80, 784, 1175, ms=300, fall=-140))), -18),
    "folder-open": (notes(55, 784, 988, 1319, ms=260, fall=-170), -17),
    "folder-close": (notes(55, 1319, 988, 784, ms=240, fall=-190), -18),
    "pickup": (mix((0, tone(520, 90, 1.0, attack=4, fall=-500, to=1040, glide=60))), -18),
    "drop": (mix((0, tone(880, 90, 1.0, attack=2, fall=-600, to=440, glide=50)), (0, air(20, 0.3, 800, 3000, 1, -2000, 9))), -18),
    "home": (echo(notes(70, 1319, 880, ms=260, fall=-150), 140, 0.18), -15),
    "launch": (echo(notes(90, 523, 659, 784, 1047, 1319, ms=800, fall=-55), 210, 0.22), -14),
    "boot": (echo(notes(150, 784, 1175, 1047, 1568, ms=1100, fall=-40), 240, 0.25), -15),
}

for name, (samples, level) in SOUNDS.items():
    write(name, samples, level)
