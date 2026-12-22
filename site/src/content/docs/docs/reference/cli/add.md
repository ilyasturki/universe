---
title: "universe add"
description: "Add a game by its file: a program, or a ROM, image or folder for an emulator"
editUrl: false
sidebar:
  label: "add"
  order: 16
---

Add a game by its file: a program, or a ROM, image or folder for an emulator

```text
Usage: universe add [OPTIONS] --runner <RUNNER> <FILE>
```

## Arguments

- `<FILE>`: The game file (a .exe for proton/wine, a native program for linux, a ROM or image for an emulator).

## Options

- `-r, --runner <RUNNER>`: Runner id: proton, wine, linux, dolphin, eden, ryujinx, rpcs3, melonds, mgba, pcsx2, duckstation, cemu, azahar, ppsspp, xemu, xenia, shadps4, kytyps5, sharpemu, vita3k, mupen64plus, snes9x, flycast, scummvm, dosbox, mame (an alias such as yuzu or citra works).
- `-t, --title <TITLE>`: Title; the file's name, cleaned of release tags, when omitted.
- `-p, --platform <PLATFORM>`: Platform; the runner's first when omitted (Dolphin: "Nintendo GameCube" or "Nintendo Wii").
- `--media`: Fetch artwork right away.
