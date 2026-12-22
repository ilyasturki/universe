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


# A soft swish of air: noise that swells then falls.
def swish(ms, gain, lo, hi, seed):
    return noise(ms, gain, lo, hi, attack=ms * 0.55, fall=-260, seed=seed)


def tock(freq, seed):
    return mix(
        (0, tone(freq, 120, 1.0, attack=2.5, fall=-520, to=freq * 0.94, glide=30, harm=((1, 1.0), (2.01, 0.12)))),
        (0, noise(20, 0.22, 1800, 6000, attack=0.6, fall=-2400, seed=seed)),
    )


# Name: (samples, loudness in dBFS over the loudest 10 ms).
SOUNDS = {
    "tick": (tock(620, 1), -22),
    "tick-side": (tock(830, 2), -22),
    "tick-tile": (tock(520, 3), -20),
    "edge": (
        mix(
            (0, tone(150, 130, 1.0, attack=4, fall=-420, to=108, glide=80, harm=((1, 1.0), (2, 0.25)))),
            (0, noise(40, 0.3, 200, 900, attack=2, fall=-1100, seed=4)),
        ),
        -18,
    ),
    "ok": (
        mix(
            (0, tone(587, 110, 0.8, attack=3, fall=-520, harm=((1, 1.0), (2, 0.18)))),
            (48, tone(880, 190, 1.0, attack=4, fall=-300, harm=((1, 1.0), (2, 0.1), (3, 0.04)))),
            (0, noise(18, 0.25, 2000, 7000, attack=0.5, fall=-2600, seed=5)),
        ),
        -16,
    ),
    "back": (
        mix(
            (0, tone(660, 100, 0.9, attack=3, fall=-560, harm=((1, 1.0), (2, 0.14)))),
            (44, tone(440, 170, 1.0, attack=4, fall=-340, harm=((1, 1.0), (2, 0.1)))),
        ),
        -17,
    ),
    "open": (mix((0, swish(220, 0.5, 700, 4200, 6)), (20, tone(330, 190, 0.6, attack=40, fall=-300, to=495, glide=140))), -18),
    "home": (mix((0, swish(260, 0.7, 500, 3600, 7)), (0, tone(196, 240, 0.8, attack=30, fall=-240, to=294, glide=150))), -15),
    "type": (mix((0, tone(1240, 34, 1.0, attack=1, fall=-1700)), (0, noise(12, 0.35, 3000, 9000, fall=-3200, seed=8))), -21),
    "tab": (mix((0, swish(180, 1.0, 1200, 6500, 9)), (30, tone(740, 90, 0.35, attack=14, fall=-520, to=900, glide=60))), -19),
    "select": (mix((0, tone(523, 70, 0.8, attack=3, fall=-700)), (52, tone(784, 140, 1.0, attack=3, fall=-380))), -17),
    "deselect": (mix((0, tone(784, 70, 0.8, attack=3, fall=-700)), (52, tone(523, 140, 1.0, attack=3, fall=-380))), -17),
    "boot": (
        mix(
            (0, swish(900, 0.3, 400, 3200, 11)),
            (0, tone(98, 1500, 0.8, attack=500, fall=-30, to=147, glide=700, harm=((1, 1.0), (2, 0.3)))),
            (420, tone(294, 1400, 0.45, attack=60, fall=-30, harm=((1, 1.0), (2, 0.12)))),
            (520, tone(440, 1350, 0.4, attack=60, fall=-30)),
            (660, bell(587, 1500, 0.7, 8, ((1, 1.0, -28), (2, 0.2, -55), (3, 0.06, -90)))),
        ),
        -14,
    ),
    "launch": (
        mix(
            (0, tone(110, 2000, 0.9, attack=900, fall=-32, harm=((1, 1.0), (2, 0.35), (3, 0.12)))),
            (120, tone(220, 1850, 0.6, attack=1000, fall=-34, to=226, glide=1400)),
            (260, tone(330, 1700, 0.45, attack=950, fall=-36, harm=((1, 1.0), (2, 0.15)))),
            (400, tone(659, 1500, 0.2, attack=800, fall=-38)),
            (0, noise(1800, 0.12, 300, 2600, attack=1100, fall=-44, seed=10)),
        ),
        -13,
    ),
}

if __name__ == "__main__":
    for name, (samples, level) in SOUNDS.items():
        write(name, samples, level)
        print(name, f"{len(samples) / RATE * 1000:.0f} ms")
