import math
import os
import random
import struct
import wave

RATE = 48000
OUT = os.path.dirname(os.path.abspath(__file__))


def at(ms):
    return int(RATE * ms / 1000)


def gauss(n, seed):
    rnd = random.Random(seed)
    return [rnd.gauss(0.0, 1.0) for _ in range(n)]


def peak(x):
    return max(1e-9, *(abs(s) for s in x))


def mix(*parts):
    n = max(at(offset) + len(x) for offset, x in parts)
    out = [0.0] * n
    for offset, x in parts:
        o = at(offset)
        for i, s in enumerate(x):
            out[o + i] += s
    return out


# RBJ's 2nd-order Butterworth biquads; its state carries over a change of corner, so a band can move under running noise.
class Biquad:
    def __init__(self, kind, hz):
        self.x1 = self.x2 = self.y1 = self.y2 = 0.0
        self.tune(kind, hz)

    def tune(self, kind, hz):
        w = 2 * math.pi * min(hz, RATE * 0.475) / RATE
        alpha, cos = math.sin(w) / math.sqrt(2), math.cos(w)
        b = (1 - cos) / 2 if kind == "low" else (1 + cos) / 2
        a0 = 1 + alpha
        self.b0, self.b1, self.b2 = b / a0, (2 * b if kind == "low" else -2 * b) / a0, b / a0
        self.a1, self.a2 = -2 * cos / a0, (1 - alpha) / a0

    def run(self, x):
        out = []
        b0, b1, b2, a1, a2 = self.b0, self.b1, self.b2, self.a1, self.a2
        x1, x2, y1, y2 = self.x1, self.x2, self.y1, self.y2
        for s in x:
            y = b0 * s + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2, x1, y2, y1 = x1, s, y1, y
            out.append(y)
        self.x1, self.x2, self.y1, self.y2 = x1, x2, y1, y2
        return out


def band(x, lo, hi):
    x = Biquad("low", hi).run(x)
    return Biquad("high", lo).run(x) if lo > 0 else x


# Damped sines at f0 × ratio, each with its own decay: a struck block. hardness rolls the mallet off over the high modes,
# attack_ms is the contact time (felt 1.5-4 ms).
def modes(f0, ratios, amps, taus, ms, hardness, attack_ms, detune=0.0, seed=0):
    rnd = random.Random(seed)
    n = at(ms)
    out = [0.0] * n
    for k, a, tau in zip(ratios, amps, taus, strict=True):
        f = f0 * k * (1 + detune * rnd.uniform(-1, 1))
        if f >= RATE * 0.45:
            continue
        g, phase = a * math.exp(-f / hardness), rnd.uniform(0, 2 * math.pi)
        w, fall = 2 * math.pi * f / RATE, math.exp(-1 / (tau * RATE))
        for i in range(n):
            out[i] += g * math.sin(w * i + phase)
            g *= fall
    rise = attack_ms / 1000 * RATE
    for i in range(min(n, int(rise) + 1)):
        out[i] *= 0.5 - 0.5 * math.cos(math.pi * min(1.0, i / rise))
    return out


def click(ms, lo, hi, tau_ms, gain=1.0, seed=1):
    x = band(gauss(at(ms), seed), lo, hi)
    k, fall = gain / peak(x), math.exp(-1 / (tau_ms / 1000 * RATE))
    out = []
    for s in x:
        out.append(k * s)
        k *= fall
    return out


def air(ms, lo, hi, gain=1.0, peak_at=0.4, lo_end=None, hi_end=None, seed=2, fall=4.0):
    total, steps = at(ms), 24
    noise = gauss(total, seed)
    lo_end, hi_end = lo_end or lo, hi_end or hi
    low, high = Biquad("low", hi), Biquad("high", lo)
    x = []
    for s in range(steps):
        u = s / (steps - 1)
        low.tune("low", hi * (hi_end / hi) ** u)
        high.tune("high", lo * (lo_end / lo) ** u)
        x += high.run(low.run(noise[total * s // steps : total * (s + 1) // steps]))
    k = gain / peak(x)
    out = []
    for i, s in enumerate(x):
        u = i / total
        env = math.sin(math.pi / 2 * u / peak_at) ** 2 if u < peak_at else math.exp(-fall * (u - peak_at) / (1 - peak_at))
        out.append(k * s * env)
    return out


# decay_ms is 20 dB down, the tail peaking at wet × the dry peak. Fewer lines, or combs, ring on a held tone.
def room(x, wet, decay_ms, tone=5000, predelay_ms=8):
    pre = at(predelay_ms)
    n = len(x) + pre + at(decay_ms * 3)
    dry = [0.0] * pre + x + [0.0] * (n - len(x) - pre)
    lengths = [int(ms * RATE / 1000) for ms in (7.3, 11.1, 13.7, 17.9, 19.3, 23.1, 29.3, 31.7)]
    gains = [math.exp(-2.3 * d / (decay_ms / 1000 * RATE)) for d in lengths]
    lines = [[0.0] * d for d in lengths]
    signs = (1, -1, 1, -1, 1, -1, 1, -1)
    tail = [0.0] * n
    for i in range(n):
        v = [g * line[i % d] for g, line, d in zip(gains, lines, lengths, strict=True)]
        m = sum(v) / 4
        for line, d, sign, y in zip(lines, lengths, signs, v, strict=True):
            line[i % d] = y - m + sign * dry[i]
        tail[i] = sum(sign * y for sign, y in zip(signs, v, strict=True))
    tail = Biquad("low", tone).run(tail)
    k = wet * peak(x) / peak(tail)
    return [(x[i] if i < len(x) else 0.0) + k * t for i, t in enumerate(tail)]


def finish(x, max_ms=None, fade_ms=12):
    a, prev, y, out = 1 / (1 + 2 * math.pi * 30 / RATE), 0.0, 0.0, []
    for s in x:
        y = a * (y + s - prev)
        prev = s
        out.append(y)
    if max_ms and len(out) > at(max_ms):
        out, fade_ms = out[: at(max_ms)], max(fade_ms, max_ms / 4)
    floor = peak(out) * 10 ** (-54 / 20)
    out = out[: max(i for i, s in enumerate(out) if abs(s) > floor) + 1]
    f = min(len(out), at(fade_ms))
    for j in range(f):
        out[len(out) - f + j] *= (1 - j / max(1, f - 1)) ** 2
    return out


def level(x):
    w = at(100)
    x = x + [0.0] * max(0, w - len(x))
    run = sum(s * s for s in x[:w])
    best = run
    for i in range(w, len(x)):
        run += x[i] * x[i] - x[i - w] * x[i - w]
        best = max(best, run)
    return math.sqrt(max(best, 0.0) / w)


WOOD_RATIOS, WOOD_AMPS = (1, 2.76, 5.40, 8.93), (1, 0.45, 0.18, 0.07)


def wood(f0, tau_ms, ms=None, hardness=3200, attack_ms=1.6, gain=1.0, knock=0.5, seed=0):
    ms = ms or tau_ms * 7
    taus = [tau_ms / 1000 / (1 + 1.6 * i) for i in range(4)]
    body = modes(f0, WOOD_RATIOS, WOOD_AMPS, taus, ms, hardness, attack_ms, 0.004, seed)
    k = 1 / peak(body)
    contact = click(ms, f0 * 1.5, min(f0 * 7, 9000), 2.2, knock, seed + 11)
    return [gain * (k * b + c) for b, c in zip(body, contact, strict=True)]


def thump(f0, tau_ms, ms=None, gain=1.0):
    ms = ms or tau_ms * 6
    return [gain * s for s in modes(f0, (1, 1.5), (1, 0.15), (tau_ms / 1000, tau_ms / 2000), ms, 1e9, 3.0)]


def tick(f0=880.0, seed=1):
    return wood(f0, 16, 90, hardness=2600, attack_ms=1.4, knock=0.35, seed=seed)


def typed(f0=640.0, seed=3):
    return mix((0, wood(f0, 11, 70, hardness=3800, attack_ms=0.8, knock=0.8, seed=seed)), (0, thump(f0 * 170 / 640, 9, 50, 0.5)))


# Boot's beats are Boot.qml's: the brake at 900 ms, the opening at 1350 ms.
SOUNDS = {
    "tick": tick,
    "tick-2": lambda: tick(880 * 0.98, 101),
    "tick-3": lambda: tick(880 * 1.02, 201),
    "kbtick": lambda: wood(1240, 12, 70, hardness=3000, attack_ms=1.0, knock=0.3, seed=2),
    "type": typed,
    "type-2": lambda: typed(640 * 1.02, 103),
    "type-3": lambda: typed(640 * 0.98, 203),
    "backspace": lambda: mix(
        (0, wood(470, 12, 80, hardness=3000, attack_ms=0.9, knock=0.7, seed=4)),
        (24, wood(400, 10, 70, hardness=2400, attack_ms=1.2, knock=0.3, gain=0.45, seed=5)),
    ),
    "edge": lambda: mix((0, wood(230, 9, 60, hardness=900, attack_ms=2.5, knock=0.25, seed=6)), (0, thump(110, 14, 70, 0.6))),
    "panel": lambda: room(
        mix(
            (0, air(140, 300, 1800, 0.18, peak_at=0.5, hi_end=900, seed=7)),
            (60, wood(560, 26, 160, hardness=2200, attack_ms=2.0, knock=0.3, seed=8)),
        ),
        0.10,
        140,
    ),
    "space": lambda: mix(
        (0, wood(700, 13, 80, hardness=2600, knock=0.35, seed=9)),
        (46, wood(940, 14, 90, hardness=2800, knock=0.35, gain=0.8, seed=10)),
    ),
    "enter": lambda: room(
        mix((0, wood(620, 42, 300, hardness=3000, attack_ms=1.6, knock=0.55, seed=11)), (0, thump(155, 38, 240, 0.65))),
        0.14,
        200,
    ),
    "cancel": lambda: room(
        mix((0, wood(410, 30, 220, hardness=1800, attack_ms=2.4, knock=0.3, seed=12)), (0, thump(120, 30, 180, 0.45))),
        0.1,
        160,
    ),
    "sort": lambda: mix(
        (0, wood(700, 14, 80, hardness=2800, knock=0.35, gain=0.7, seed=13)),
        (34, wood(930, 24, 160, hardness=3000, knock=0.4, seed=14)),
    ),
    "collection": lambda: mix(
        *((i * 38, wood(f, 16, 110, hardness=2800, knock=0.35, gain=g, seed=15 + i)) for i, (f, g) in enumerate(((620, 0.6), (780, 0.75), (930, 1.0))))
    ),
    "favourite-on": lambda: room(
        mix(
            (0, wood(660, 18, 120, hardness=2800, knock=0.35, gain=0.7, seed=20)),
            (62, wood(990, 40, 280, hardness=3200, knock=0.4, seed=21)),
        ),
        0.12,
        180,
    ),
    "favourite-off": lambda: room(
        mix(
            (0, wood(990, 16, 110, hardness=2600, knock=0.3, gain=0.6, seed=22)),
            (62, wood(660, 26, 200, hardness=2000, knock=0.3, gain=0.85, seed=23)),
        ),
        0.1,
        160,
    ),
    "launch": lambda: room(
        mix(
            (0, air(260, 120, 900, 0.25, peak_at=0.7, hi_end=2400, seed=24)),
            (180, wood(196, 220, 1300, hardness=1400, attack_ms=3.0, knock=0.25, seed=25)),
            (180, thump(98, 160, 900, 0.7)),
            (240, wood(294, 160, 1000, hardness=1600, attack_ms=3.0, knock=0.15, gain=0.45, seed=26)),
        ),
        0.22,
        420,
    ),
    "shutter": lambda: mix(
        (0, click(40, 1800, 7000, 3.0, 1.0, seed=27)),
        (0, wood(1500, 6, 40, hardness=6000, attack_ms=0.4, knock=0.6, gain=0.6, seed=28)),
        (58, click(40, 1400, 5500, 4.0, 0.7, seed=29)),
        (58, wood(1100, 7, 50, hardness=5000, attack_ms=0.5, knock=0.5, gain=0.5, seed=30)),
    ),
    "boot": lambda: room(
        mix(
            (0, air(930, 90, 500, 0.22, peak_at=0.92, hi_end=2600, seed=31)),
            (905, wood(98, 500, 2600, hardness=900, attack_ms=4.0, knock=0.2, seed=32)),
            (905, thump(49, 420, 2000, 0.8)),
            (930, wood(294, 380, 2200, hardness=1400, attack_ms=3.5, knock=0.1, gain=0.35, seed=33)),
            (1350, wood(587, 300, 2000, hardness=1600, attack_ms=3.0, knock=0.1, gain=0.25, seed=34)),
            (1350, air(500, 600, 3000, 0.05, peak_at=0.3, hi_end=1200, seed=35)),
        ),
        0.3,
        700,
    ),
}

# Each cue's longest ms, as a tail holds a voice busy, and its loudest 100 ms in dBFS RMS: measured on the picked set's WAVs,
# whose A-weighted loudness matched the cues they replaced, so the balance between events stays. A take is its cue's.
CUES = {
    "tick": (120, -34.1),
    "kbtick": (100, -35.9),
    "type": (100, -31.8),
    "backspace": (120, -33.2),
    "edge": (120, -38.7),
    "space": (200, -32.8),
    "sort": (300, -26.6),
    "collection": (400, -31.3),
    "panel": (450, -30.7),
    "enter": (520, -16.5),
    "cancel": (450, -15.7),
    "favourite-on": (600, -21.8),
    "favourite-off": (500, -21.4),
    "shutter": (160, -24.9),
    "launch": (1800, -11.5),
    "boot": (4200, -17.2),
}


def write(name, samples):
    with wave.open(os.path.join(OUT, name + ".wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1.0, min(1.0, s)) * 32767)) for s in samples))


def render(name):
    max_ms, db = CUES[name[:-2] if name[-2:] in ("-2", "-3") else name]
    x = finish(SOUNDS[name](), max_ms)
    k = min(10 ** (db / 20) / level(x), 0.7 / peak(x))
    return [k * s for s in x]


if __name__ == "__main__":
    for name in SOUNDS:
        x = render(name)
        write(name, x)
        print(f"{name:14s} {len(x) / RATE * 1000:5.0f} ms")
