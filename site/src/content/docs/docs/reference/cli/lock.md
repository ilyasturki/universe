---
title: "universe lock"
description: "The Universe session's PIN lock: whether a PIN is set, forgetting it, the sleep watcher"
editUrl: false
sidebar:
  label: "lock"
  order: 47
---

The Universe session's PIN lock: whether a PIN is set, forgetting it, the sleep watcher

```text
Usage: universe lock [OPTIONS] <COMMAND>
```

## universe lock status

Whether a PIN is set, and how long a wrong try left the next one waiting

```text
Usage: universe lock status [OPTIONS]
```

## universe lock forget

Remove the PIN without asking for it: the way back in when it is forgotten

```text
Usage: universe lock forget [OPTIONS]
```

## universe lock watch

Hold the system's sleep until the launcher shows its lock: what the session's launcher runs

```text
Usage: universe lock watch [OPTIONS]
```

### Options

- `--json`: One JSON object per line on stdout, commands on stdin.
