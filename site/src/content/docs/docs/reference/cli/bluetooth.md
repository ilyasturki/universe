---
title: "universe bluetooth"
description: "Bluetooth through BlueZ: paired and found devices (default), pairing, forgetting"
editUrl: false
sidebar:
  label: "bluetooth"
  order: 46
---

Bluetooth through BlueZ: paired and found devices (default), pairing, forgetting

```text
Usage: universe bluetooth [OPTIONS] [COMMAND]
```

## universe bluetooth ls

The adapter, then the paired devices and those a scan found

```text
Usage: universe bluetooth ls [OPTIONS]
```

## universe bluetooth scan

Look for devices for a while, then list them

```text
Usage: universe bluetooth scan [OPTIONS]
```

### Options

- `--seconds <SECONDS>`: Default `10`.

## universe bluetooth pair

Pair, trust and connect a device; a passkey or PIN is asked here

```text
Usage: universe bluetooth pair [OPTIONS] <ADDRESS>
```

### Arguments

- `<ADDRESS>`

## universe bluetooth connect

```text
Usage: universe bluetooth connect [OPTIONS] <ADDRESS>
```

### Arguments

- `<ADDRESS>`

## universe bluetooth disconnect

```text
Usage: universe bluetooth disconnect [OPTIONS] <ADDRESS>
```

### Arguments

- `<ADDRESS>`

## universe bluetooth remove

Unpair a device and forget it

```text
Usage: universe bluetooth remove [OPTIONS] <ADDRESS>
```

### Arguments

- `<ADDRESS>`

## universe bluetooth power

Turn the adapter on or off

```text
Usage: universe bluetooth power [OPTIONS] <STATE>
```

### Arguments

- `<STATE>`: One of `on`, `off`.

## universe bluetooth watch

Stream the state, pairing questions and each command's outcome: what the launcher's Bluetooth pages run

```text
Usage: universe bluetooth watch [OPTIONS]
```

### Options

- `--json`: One JSON object per line on stdout, commands on stdin.
