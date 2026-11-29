import math
import os
import random
import sys
import wave
from array import array
from itertools import chain

from compose import RATE, music

OUT = os.path.dirname(os.path.abspath(__file__))


def tone(freq, ms, gain=0.5, attack=0.002, curve=2.2, sweep=0.0, harmonics=((1, 1.0),)):
    n = int(RATE * ms / 1000)
    out = []
    phase = 0.0
    for i in range(n):
        t = i / RATE
        f = freq * (1.0 + sweep * (t / (ms / 1000)))
        phase += 2 * math.pi * f / RATE
        env = min(1.0, t / attack) * math.exp(-curve * t / (ms / 1000))
        out.append(gain * env * sum(g * math.sin(phase * k) for k, g in harmonics))
    return out


def whoosh(ms, gain=0.5, low=500.0, high=2400.0, peak=0.4, seed=5):
    rng = random.Random(seed)
    n = int(RATE * ms / 1000)
    out = []
    lp = bp = 0.0
    for i in range(n):
        t = i / n
        cutoff = low + (high - low) * math.sin(math.pi * min(1.0, t / (2 * peak)))
        a = 1 - math.exp(-2 * math.pi * cutoff / RATE)
        lp += a * (rng.uniform(-1, 1) - lp)
        bp += 0.08 * (lp - bp)
        env = math.sin(math.pi * t / (2 * peak)) if t < peak else math.exp(-4.0 * (t - peak) / (1 - peak))
        out.append(gain * env * (lp - bp) * 3.0)
    return out


def mix(*parts):
    n = max(len(p[1]) + p[0] for p in parts)
    buf = [0.0] * n
    for offset, samples in parts:
        for i, s in enumerate(samples):
            buf[offset + i] += s
    return buf


def write(name, *channels):
    peak = max(abs(s) for channel in channels for s in channel)
    scale = min(1.0, 0.85 / peak) * 32767
    pcm = array("h", (int(s * scale) for s in chain.from_iterable(zip(*channels, strict=True))))
    if sys.byteorder != "little":
        pcm.byteswap()
    with wave.open(os.path.join(OUT, name + ".wav"), "wb") as w:
        w.setparams((len(channels), 2, RATE, 0, "NONE", "not compressed"))
        w.writeframes(pcm.tobytes())


def at(ms):
    return int(RATE * ms / 1000)


def resonances(length, voices, stereo=False):
    left = [0.0] * at(length)
    right = left.copy() if stereo else left
    for start, hz, gain, attack, decay, *space in voices:
        phase, pan = space or (0.0, 0.0)
        offset = at(start)
        fade_at = max(0, len(left) - at(30))
        decay_step = math.exp(-1000 / (decay * RATE))
        attack_samples = max(1, at(attack))
        advance = math.tau * hz / RATE
        envelope = 1.0
        for i in range(offset, len(left)):
            elapsed = i - offset
            if elapsed < attack_samples:
                level = math.sin(math.pi * elapsed / (2 * attack_samples)) ** 2
            else:
                level = envelope
                envelope *= decay_step
            if i > fade_at:
                level *= (len(left) - 1 - i) / (len(left) - fade_at)
            value = gain * level * math.sin(advance * elapsed + phase)
            if stereo:
                left[i] += value * (1 - pan)
                right[i] += value * (1 + pan)
            else:
                left[i] += value
    return (left, right) if stereo else (left,)


# Partial onset, Hz, gain, attack and decay in ms; stereo takes add phase and pan.
RINGS = {
    "type": (
        125,
        (
            (0, 703, 0.095, 8, 17),
            (1, 1414, 0.026, 7, 10),
            (4, 203, 0.013, 12, 25),
            (3, 1180, 0.010, 12, 15),
        ),
    ),
    "edge": (
        660,
        (
            (0, 416, 0.091, 45, 79),
            (13, 312, 0.069, 59, 122),
            (29, 156, 0.038, 73, 118),
            (20, 234, 0.027, 89, 112),
            (29, 208, 0.028, 66, 125),
            (35, 104, 0.012, 90, 139),
            (46, 935, 0.011, 34, 111),
            (16, 2801, 0.008, 29, 23),
        ),
    ),
    "ok": (
        750,
        (
            (0, 220, 0.049, 78, 124),
            (3, 262, 0.044, 88, 112),
            (6, 659, 0.059, 106, 100),
            (2, 785, 0.052, 87, 108),
            (39, 223, 0.021, 146, 139),
            (48, 268, 0.017, 126, 159),
            (97, 787, 0.009, 116, 248),
            (119, 661, 0.009, 110, 234),
        ),
    ),
    "select": (
        260,
        (
            (0, 436, 0.062, 9, 19),
            (2, 536, 0.026, 7, 18),
            (17, 490, 0.024, 8, 27),
            (64, 838, 0.124, 12, 24),
            (70, 912, 0.026, 9, 14),
            (71, 750, 0.019, 11, 17),
            (75, 462, 0.014, 21, 47),
        ),
    ),
    "back": (
        940,
        (
            (0, 556, 0.065, 91, 194),
            (0, 467, 0.055, 82, 185),
            (13, 187, 0.042, 71, 210),
            (18, 156, 0.065, 153, 196),
            (63, 559.1, 0.019, 63, 189),
            (117, 468.9, 0.017, 110, 227),
            (144, 190, 0.020, 139, 156),
        ),
    ),
    "open": (
        600,
        (
            (0, 468, 0.093, 15, 39),
            (0, 624, 0.085, 16, 57),
            (2, 936, 0.025, 20, 63),
            (9, 700, 0.020, 17, 90),
            (4, 2517, 0.015, 15, 54),
            (12, 1884, 0.012, 14, 56),
            (32, 312, 0.037, 92, 113),
            (45, 233, 0.032, 78, 135),
            (46, 415, 0.018, 87, 109),
            (92, 350, 0.008, 120, 110),
        ),
    ),
    "panel": (
        830,
        (
            (0, 349, 0.061, 117, 174),
            (1, 156, 0.049, 97, 177),
            (0, 468, 0.045, 96, 206),
            (9, 937, 0.039, 48, 136),
            (13, 312, 0.026, 62, 155),
            (26, 699, 0.036, 120, 138),
            (50, 1882, 0.015, 79, 51),
            (44, 713, 0.015, 119, 171),
            (84, 952, 0.021, 148, 111),
            (138, 234, 0.032, 207, 178),
        ),
    ),
    "home": (
        1980,
        (
            (0, 233, 0.071, 203, 426),
            (4, 175, 0.051, 173, 594),
            (0, 350, 0.052, 142, 356),
            (8, 468, 0.051, 123, 379),
            (10, 117, 0.041, 269, 636),
            (12, 263, 0.017, 164, 283),
            (19, 935, 0.013, 107, 256),
            (330, 177, 0.022, 181, 492),
            (376, 699, 0.026, 206, 414),
            (394, 58, 0.014, 273, 483),
            (630, 352, 0.018, 191, 368),
        ),
    ),
    "boot": (
        3150,
        (
            (0, 58, 0.024, 202, 305),
            (0, 117, 0.047, 302, 395),
            (0, 175, 0.069, 312, 487),
            (0, 233, 0.074, 353, 819),
            (40, 349, 0.078, 453, 720),
            (7, 277, 0.019, 221, 599),
            (180, 466, 0.045, 170, 920),
            (230, 930, 0.023, 135, 307),
            (335, 262, 0.061, 141, 652),
            (375, 523, 0.039, 135, 529),
            (376, 696, 0.043, 162, 688),
            (394, 700, 0.025, 154, 626),
            (420, 1047, 0.028, 104, 443),
            (471, 1397, 0.016, 96, 534),
            (758, 294, 0.031, 152, 662),
            (785, 587, 0.055, 162, 886),
            (815, 588.3, 0.027, 153, 809),
            (833, 1175, 0.038, 127, 739),
        ),
    ),
}


def navigation():
    return resonances(
        204,
        (
            (7, 352, 0.154, 35, 35, 1.1, 0),
            (39, 697, 0.068, 42, 24, 0.9, 0.42),
            (6, 523, 0.012, 27, 41, 0, -0.4),
            (8, 176, 0.011, 38, 52, 0, 0.55),
            (43, 352, 0.077, 22, 42, 2.3, -0.65),
            (66, 697, 0.029, 18, 37, 0, -0.9),
            (84, 1215, 0.002, 23, 40, 0, 0.3),
            (84, 1924, 0.003, 23, 40, 0, 0.3),
        ),
        stereo=True,
    )


def launch():
    return mix(
        (0, whoosh(700, gain=0.3, low=300, high=2000, peak=0.45)),
        (at(40), tone(523, 420, gain=0.2, curve=2.2, harmonics=((1, 1.0), (2, 0.25)))),
        (at(160), tone(784, 460, gain=0.18, curve=2.0, harmonics=((1, 1.0), (2, 0.2)))),
        (at(300), tone(1047, 520, gain=0.16, curve=1.9)),
    )


if __name__ == "__main__":
    write("tick", *navigation())
    write("launch", launch())
    for name, (length, voices) in RINGS.items():
        write(name, *resonances(length, voices))
    write("home-music", *music())
