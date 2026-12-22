---
title: "universe controller"
description: "Controller macros: paddles and spare buttons bound to actions"
editUrl: false
sidebar:
  label: "controller"
  order: 44
---

Controller macros: paddles and spare buttons bound to actions

```text
Usage: universe controller [OPTIONS] <COMMAND>
```

## universe controller ls

Connected pads with their buttons, then the macros and presets

```text
Usage: universe controller ls [OPTIONS]
```

## universe controller watch

Run the macro engine (the launcher and a game's unit start it themselves)

```text
Usage: universe controller watch [OPTIONS]
```

### Options

- `--json`: One JSON object per line on stdout, commands on stdin.
- `--wait`: Wait for the running watcher to end instead of exiting at once.

## universe controller bind

Bind an action to a button

```text
Usage: universe controller bind [OPTIONS] <FAMILY> <BUTTON> <TRIGGER> <ACTION>
```

### Arguments

- `<FAMILY>`: Family: dualsense-edge, xbox-elite, … or `*` for every pad.
- `<BUTTON>`: Button: paddle\_left, fn\_right, guide, ….
- `<TRIGGER>`: press or hold. One of `press`, `hold`.
- `<ACTION>`: volume\_up, volume\_down, mute, screenshot, mangohud, stop, keys, command.

### Options

- `--keys <KEYS>`: For `keys`: the combo, e.g. Super\_L+F12.
- `--command <COMMAND>`: For `command`: run with sh -c.

## universe controller unbind

Remove a button's macro (both triggers when none is given)

```text
Usage: universe controller unbind [OPTIONS] <FAMILY> <BUTTON> [TRIGGER]
```

### Arguments

- `<FAMILY>`
- `<BUTTON>`
- `[TRIGGER]`: One of `press`, `hold`.

## universe controller learn

Press a button on the pad: its code becomes the slot's

```text
Usage: universe controller learn [OPTIONS] <FAMILY> <SLOT>
```

### Arguments

- `<FAMILY>`
- `<SLOT>`: The slot the pressed button will drive.

## universe controller forget

Forget a learned button (the shipped codes apply again)

```text
Usage: universe controller forget [OPTIONS] <FAMILY> <SLOT>
```

### Arguments

- `<FAMILY>`
- `<SLOT>`

## universe controller dump

A pad as tests/pads records it: ids, keys, axis ranges, driver, HID report descriptor and what the modules see (SDL3's view)

```text
Usage: universe controller dump [OPTIONS] [ID]
```

### Arguments

- `[ID]`: A pad's id from `controller ls`; every pad when none.

### Options

- `--walk`: Ask for each button, stick and trigger in turn and record what the pad reports for it.

## universe controller light

Set a pad's lightbar (a DualSense or DualShock 4): kept for the pad and put on again when it connects while Universe runs

```text
Usage: universe controller light [OPTIONS] <ID> <COLOUR>
```

### Arguments

- `<ID>`: A pad's id from `controller ls`.
- `<COLOUR>`: blue, red, green, pink, white, orange, yellow, purple, cyan, off or #rrggbb; `default` forgets the choice.

### Options

- `--brightness <BRIGHTNESS>`: Percent of the colour's full brightness. Default `100`.

## universe controller reconnect

Drop a Bluetooth pad's link and bring it back, then tell the running game's modules (a cable's pad has to be re-plugged)

```text
Usage: universe controller reconnect [OPTIONS] [ID]
```

### Arguments

- `[ID]`: A pad's id from `controller ls`, or `all`. Default `all`.
