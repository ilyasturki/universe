---
title: "universe config"
description: "Global config"
editUrl: false
sidebar:
  label: "config"
  order: 39
---

Global config

```text
Usage: universe config [OPTIONS] <COMMAND>
```

## universe config get

Resolved config, or one dotted key

```text
Usage: universe config get [OPTIONS] [KEY]
```

### Arguments

- `[KEY]`: Dotted key, e.g. launch.proton.

## universe config set

Write a dotted key (an empty value deletes it); a key config.toml does not take is refused, naming the closest one

```text
Usage: universe config set [OPTIONS] <KEY> [VALUE]
```

### Arguments

- `<KEY>`: Dotted key, e.g. launch.proton.
- `[VALUE]`: Empty deletes the key.
