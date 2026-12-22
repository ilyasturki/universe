---
title: "universe module"
description: "Modules and their settings"
editUrl: false
sidebar:
  label: "module"
  order: 27
---

Modules and their settings

```text
Usage: universe module [OPTIONS] <COMMAND>
```

## universe module ls

Installed modules

```text
Usage: universe module ls [OPTIONS]
```

## universe module enable

Enable a module

```text
Usage: universe module enable [OPTIONS] <ID>
```

### Arguments

- `<ID>`: Module id.

## universe module disable

Disable a module

```text
Usage: universe module disable [OPTIONS] <ID>
```

### Arguments

- `<ID>`: Module id.

## universe module settings

Settings of a module, global or merged with a game's

```text
Usage: universe module settings [OPTIONS] <ID> [GAME]
```

### Arguments

- `<ID>`: Module id.
- `[GAME]`: Game: exact id, then whole word, substring or path: merge its overrides.

## universe module set

Set module settings: key=value…, globally or for --game

```text
Usage: universe module set [OPTIONS] <ID> [PAIRS]...
```

### Arguments

- `<ID>`: Module id.
- `[PAIRS]...`: key=value, validated against the module's settings.

### Options

- `--game <GAME>`: Write into this game's game.toml instead of config.toml.
