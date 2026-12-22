---
title: "universe runner"
description: "Runners: what starts a game (proton, wine, linux and the emulators), where each was found, their options"
editUrl: false
sidebar:
  label: "runner"
  order: 17
---

Runners: what starts a game (proton, wine, linux and the emulators), where each was found, their options

```text
Usage: universe runner [OPTIONS] <COMMAND>
```

## universe runner ls

Every runner: its platforms, where its program was found, whether it is usable

```text
Usage: universe runner ls [OPTIONS]
```

## universe runner options

One runner's options and their current global values

```text
Usage: universe runner options [OPTIONS] <ID>
```

### Arguments

- `<ID>`: Runner id.

## universe runner set

Set a runner's global keys: exe=/path args="--flag" fullscreen=false gamescope=false (an empty value resets)

```text
Usage: universe runner set [OPTIONS] <ID> [PAIRS]...
```

### Arguments

- `<ID>`: Runner id.
- `[PAIRS]...`: key=value, validated against the runner's options.
