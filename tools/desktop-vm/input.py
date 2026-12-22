# The guest's hands: a pad out of tests/pads and a mouse, both real uinput devices, driven by lines on stdin.
# `press SLOT`, `release SLOT`, `tap SLOT`, `move DX DY`, `click X Y`.
import sys
import time
from pathlib import Path

import evdev
from evdev import ecodes

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from padsim import corpus, devices


def main():
    pad = devices.UinputPad(corpus.load("xbox-elite-usb"))
    mouse = evdev.UInput({ecodes.EV_KEY: [ecodes.BTN_LEFT], ecodes.EV_REL: [ecodes.REL_X, ecodes.REL_Y]}, name="desktop-vm mouse")
    spot = [(ecodes.ABS_X, evdev.AbsInfo(0, 0, 1919, 0, 0, 0)), (ecodes.ABS_Y, evdev.AbsInfo(0, 0, 1079, 0, 0, 0))]
    pointer = evdev.UInput({ecodes.EV_KEY: [ecodes.BTN_LEFT], ecodes.EV_ABS: spot}, name="desktop-vm pointer")
    for line in iter(sys.stdin.readline, ""):
        verb, *args = line.split()
        if verb in ("press", "tap"):
            pad.press(args[0])
        if verb == "tap":
            time.sleep(0.15)
        if verb in ("release", "tap"):
            pad.press(args[0], False)
        if verb == "move":
            for axis, value in zip((ecodes.REL_X, ecodes.REL_Y), args, strict=True):
                mouse.write(ecodes.EV_REL, axis, int(value))
            mouse.syn()
        if verb == "click":
            for axis, value in zip((ecodes.ABS_X, ecodes.ABS_Y), args, strict=True):
                pointer.write(ecodes.EV_ABS, axis, int(value))
            pointer.syn()
            for down in (1, 0):
                time.sleep(0.15)
                pointer.write(ecodes.EV_KEY, ecodes.BTN_LEFT, down)
                pointer.syn()
        print("done", line.strip(), flush=True)


if __name__ == "__main__":
    main()
