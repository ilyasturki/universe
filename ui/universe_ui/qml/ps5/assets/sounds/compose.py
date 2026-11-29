import math
import random
from array import array

RATE = 44100
SECONDS = 20
FRAMES = RATE * SECONDS

F_B_FLAT = ((174.61, 0.126), (233.08, 0.081), (349.23, 0.076), (466.16, 0.022))
C_G = ((196.00, 0.097), (261.63, 0.113), (392.00, 0.046), (523.25, 0.028))
BELLS = (
    (1.65, 932.33, 0.028, 0.5),
    (4.70, 698.46, 0.024, -0.35),
    (8.75, 783.99, 0.022, 0.3),
    (12.30, 1046.50, 0.024, -0.5),
    (18.10, 698.46, 0.020, 0.2),
)


def smoothstep(x):
    x = max(0.0, min(1.0, x))
    return x * x * (3.0 - 2.0 * x)


def chord_blend(t):
    return smoothstep((t - 5.0) / 5.0) * smoothstep((19.5 - t) / 4.0)


def loop_step(hz):
    # Whole cycles keep the oscillator phase continuous across the WAV seam.
    return math.tau * round(hz * SECONDS) / FRAMES


def add_pads(left, right, rng):
    blend = array("f", (chord_blend(i / RATE) for i in range(FRAMES)))
    sin = math.sin
    for chord, bed, swing in ((F_B_FLAT, 1.0, -0.86), (C_G, 0.12, 0.88)):
        for hz, gain in chord:
            center_step = loop_step(hz)
            left_step = loop_step(hz * 0.997)
            right_step = loop_step(hz * 1.0037)
            breath_step = loop_step(rng.randint(2, 5) / SECONDS)
            center_phase, left_phase, right_phase, breath_phase = (rng.uniform(0, math.tau) for _ in range(4))
            for i, chord_mix in enumerate(blend):
                phase = center_step * i + center_phase
                breath = 0.88 + 0.12 * sin(breath_step * i + breath_phase)
                level = gain * breath * (bed + swing * chord_mix)
                center = 0.78 * sin(phase) + 0.068 * sin(2 * phase + 0.7)
                left[i] += level * (center + 0.28 * sin(left_step * i + left_phase))
                right[i] += level * (center + 0.28 * sin(right_step * i + right_phase))


def add_air(channel, rng):
    noise = rng.randbytes(FRAMES)
    low_step = 1 - math.exp(-math.tau * 580 / RATE)
    high_step = 1 - math.exp(-math.tau * 2250 / RATE)
    low = high = 128.0
    # Warm the filters with the end of this same noise so the loop has no reset transient.
    for sample in noise[-4096:]:
        low += low_step * (sample - low)
        high += high_step * (sample - high)
    for i, sample in enumerate(noise):
        low += low_step * (sample - low)
        high += high_step * (sample - high)
        channel[i] += (high - low) * (0.026 / 128)


def add_bells(left, right):
    delay = round(0.31 * RATE)
    for start, hz, gain, pan in BELLS:
        first = round(start * RATE)
        left_gain = gain * (1 - pan)
        right_gain = gain * (1 + pan)
        for i in range(round(3.3 * RATE)):
            t = i / RATE
            phase = math.tau * hz * t
            attack = smoothstep(t / 0.28)
            release = smoothstep((3.3 - t) / 0.7)
            color = 0.19 * math.sin(2.01 * phase) + 0.10 * math.sin(2.72 * phase)
            bell = attack * release * math.exp(-1.6 * t) * (math.sin(phase) + color * math.exp(-3.5 * t))
            at = (first + i) % FRAMES
            echo_at = (at + delay) % FRAMES
            left[at] += left_gain * bell
            right[at] += right_gain * bell
            left[echo_at] += 0.21 * right_gain * bell
            right[echo_at] += 0.21 * left_gain * bell


def music():
    rng = random.Random(503)
    left = array("f", [0.0]) * FRAMES
    right = array("f", [0.0]) * FRAMES
    add_pads(left, right, rng)
    add_air(left, rng)
    add_air(right, rng)
    add_bells(left, right)
    return left, right
