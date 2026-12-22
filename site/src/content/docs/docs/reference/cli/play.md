---
title: "universe play"
description: "Launch a game (exact › word › substring or path) and wait for it to end; the game ends with this command (Ctrl-C stops it, or calls off a launch still getting ready)"
editUrl: false
sidebar:
  label: "play"
  order: 2
---

Launch a game (exact › word › substring or path) and wait for it to end; the game ends with this command (Ctrl-C stops it, or calls off a launch still getting ready)

```text
Usage: universe play [OPTIONS] <NAME>
```

## Arguments

- `<NAME>`: Game: exact id, then whole word, substring or path.

## Options

- `--screen <SCREEN>`: DRM connector the game runs on, e.g. DP-1 (default: the desktop profile decides).
- `--no-wait`: Return once launched and leave the game to systemd instead of waiting for the session to end.
