---
title: "universe data"
description: "Where a game's data lives, each part's size: install, prefix, saves, Universe's files, recordings, logs; or act on its prefix"
editUrl: false
sidebar:
  label: "data"
  order: 13
---

Where a game's data lives, each part's size: install, prefix, saves, Universe's files, recordings, logs; or act on its prefix

```text
Usage: universe data [OPTIONS] <NAME> [COMMAND]
```

## Arguments

- `<NAME>`: Game: exact id, then whole word, substring or path.

## universe data move-prefix

Move the prefix into prefixes\_root (a rename, or a copy across filesystems); every game on it follows. Steam's compatdata stays

```text
Usage: universe data <NAME> move-prefix [OPTIONS]
```

### Options

- `-y, --yes`: Do not ask for confirmation.

## universe data reset-prefix

Trash Universe's prefix once its saves are backed up: the next launch makes a fresh one

```text
Usage: universe data <NAME> reset-prefix [OPTIONS]
```

### Options

- `-y, --yes`: Do not ask for confirmation.

## universe data winecfg

winecfg in the game's prefix

```text
Usage: universe data <NAME> winecfg [OPTIONS]
```

## universe data winetricks

winetricks in the game's prefix, with its verbs; none opens its window

```text
Usage: universe data <NAME> winetricks [OPTIONS] [VERBS]...
```

### Arguments

- `[VERBS]...`

## universe data run

Run a Windows program in the game's prefix

```text
Usage: universe data <NAME> run [OPTIONS] <EXE> [ARGS]...
```

### Arguments

- `<EXE>`
- `[ARGS]...`

## universe data kill

Stop the prefix's wineserver, and every program in the prefix with it

```text
Usage: universe data <NAME> kill [OPTIONS]
```
