---
title: Emulators
description: Set pads up in emulators, and list their achievements and console trophies.
---

Two features set emulators up for your pads. Turn one on with **Y** in Settings › [Features](/docs/settings/#features).

- **Emulator controls** writes your pads into each emulator's settings at every launch.
- **Virtual pads** shows the emulator one "Universe Pad" per player instead.

Each emulated game then has its own switch in **Game settings**.

## Emulator controls

It covers Eden and its forks, Ryujinx, Cemu, RPCS3, Dolphin, PCSX2, DuckStation and Azahar.
Also melonDS, mGBA, snes9x, Mupen64Plus, PPSSPP, xemu, Flycast and ScummVM.

- Start a new emulator once by itself first.
- Your old settings are kept as `<file>.before-universe`.
- To keep the emulator's own settings, turn off **Set up controllers** for that game.
- The pad you pressed last is player 1.
- **Nintendo button layout** (per game) picks where A sits.
- So does **Nintendo games** in Settings › **Controller**, for each model.
- An 8BitDo Pro 3 in X-input mode counts as an Xbox pad.
- **Triggers and bumpers** can be swapped per game.
- **Wii controller** offers Remote and Nunchuk, Remote sideways for 2D games, or Classic Controller.

## Virtual pads

The emulator sees a PlayStation-style pad with gyro, touchpad and rumble.

- Swap real pads mid-game without the emulator noticing.
- Up to eight players; each pad takes the lowest free one.
- It has no Nintendo layout, Wii or trigger options.
- With both features on, Virtual pads wins when it can.
- To give one game your real pads, turn off **Hand the pads to the emulator as virtual pads**.
- If the emulator lists your own pads, Virtual pads couldn't start. It needs SDL3 and the installer's system setup.

## HOME

HOME stays Universe's.
For the console's HOME or PS button, turn on **Share HOME with the emulator** in the feature.

## RetroAchievements

1. Make a free account on retroachievements.org and copy your **Web API key** from its settings.
2. In Settings › Features, press **A** on **RetroAchievements**.
3. Enter your **User name** and the key, then turn on **Enabled**.

- Sign in inside the emulator to unlock achievements.
- Dolphin, PCSX2, PPSSPP, DuckStation, melonDS and RetroArch support it.
- Universe lists them after each session. **X** refreshes.
- It reads N64, SNES, Game Boy, Color and Advance, DS, GameCube, PlayStation, PS2 and PSP.
- Compressed discs (`.chd`, `.rvz`, `.cso`, `.zip`) aren't read.
- Your game file must be the same dump the site knows.

## Console trophies

Turn on the one for your console in Settings › Features: **PS3 trophies**, **PS4 trophies**, **PS Vita trophies**
or **Xbox 360 achievements**. They then show on the game's **Achievements** page, new ones after each session.

- Run the game in its emulator once first.
- There's nothing to sign in to online.
- PS4: shadPS4 only records trophies once you've given it your trophy key. Until then the page says so.
- Xbox 360: you need a profile signed in to Xenia Canary. Achievements have no bronze, silver or gold.
- Turn off **List this game's trophies** to skip one game. On Xbox 360 it's **List this game's achievements**.
