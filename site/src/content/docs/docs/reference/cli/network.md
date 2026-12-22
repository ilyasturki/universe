---
title: "universe network"
description: "Wi-Fi through NetworkManager: the networks in range (default), joining, forgetting"
editUrl: false
sidebar:
  label: "network"
  order: 45
---

Wi-Fi through NetworkManager: the networks in range (default), joining, forgetting

```text
Usage: universe network [OPTIONS] [COMMAND]
```

## universe network ls

The link, then the Wi-Fi networks in range

```text
Usage: universe network ls [OPTIONS]
```

## universe network scan

Ask the Wi-Fi card for a fresh scan

```text
Usage: universe network scan [OPTIONS]
```

## universe network connect

Join a network; a new secured one reads its password from the terminal or stdin

```text
Usage: universe network connect [OPTIONS] <SSID>
```

### Arguments

- `<SSID>`

## universe network forget

Delete a saved network

```text
Usage: universe network forget [OPTIONS] <SSID>
```

### Arguments

- `<SSID>`

## universe network wifi

Turn Wi-Fi on or off

```text
Usage: universe network wifi [OPTIONS] <STATE>
```

### Arguments

- `<STATE>`: One of `on`, `off`.

## universe network check

Run NetworkManager's internet check now

```text
Usage: universe network check [OPTIONS]
```

## universe network watch

Stream the state and each command's outcome: what the launcher's Network pages run

```text
Usage: universe network watch [OPTIONS]
```

### Options

- `--json`: One JSON object per line on stdout, commands on stdin.
