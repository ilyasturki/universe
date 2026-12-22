---
title: "universe source"
description: "Sources and their settings"
editUrl: false
sidebar:
  label: "source"
  order: 28
---

Sources and their settings

```text
Usage: universe source [OPTIONS] <COMMAND>
```

## universe source ls

Installed sources

```text
Usage: universe source ls [OPTIONS]
```

## universe source enable

Enable a source

```text
Usage: universe source enable [OPTIONS] <ID>
```

### Arguments

- `<ID>`: Source id.

## universe source disable

Disable a source

```text
Usage: universe source disable [OPTIONS] <ID>
```

### Arguments

- `<ID>`: Source id.

## universe source settings

Settings of a source, global or merged with a game's

```text
Usage: universe source settings [OPTIONS] <ID> [GAME]
```

### Arguments

- `<ID>`: Source id.
- `[GAME]`: Game: exact id, then whole word, substring or path: merge its overrides.

## universe source set

Set source settings: key=value…, globally or for --game

```text
Usage: universe source set [OPTIONS] <ID> [PAIRS]...
```

### Arguments

- `<ID>`: Source id.
- `[PAIRS]...`: key=value, validated against the source's settings.

### Options

- `--game <GAME>`: Write a game-scope key into this game's game.toml instead of config.toml.
