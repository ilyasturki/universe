---
title: "universe component"
description: "Components: the Proton and Wine builds, emulators and tools, those on the system and those Universe installs and updates"
editUrl: false
sidebar:
  label: "component"
  order: 18
---

Components: the Proton and Wine builds, emulators and tools, those on the system and those Universe installs and updates

```text
Usage: universe component [OPTIONS] <COMMAND>
```

## universe component ls

Every component: what runs, what Universe installed, what the catalogue offers

```text
Usage: universe component ls [OPTIONS]
```

### Options

- `--refresh`: Fetch the catalogue even when the cached one is less than a day old.

## universe component install

Install a build: the newest this machine runs when no version is given

```text
Usage: universe component install [OPTIONS] <ID> [VERSION]
```

### Arguments

- `<ID>`: Component id (universe component ls).

### Options

- `-y, --yes`: Accept the component's notice without asking.

## universe component remove

Remove a build Universe installed

```text
Usage: universe component remove [OPTIONS] <ID> <VERSION>
```

### Arguments

- `<ID>`

## universe component uninstall

Remove every build Universe installed of a component

```text
Usage: universe component uninstall [OPTIONS] <ID>
```

### Arguments

- `<ID>`

## universe component update

Install what is newer than Universe's builds, keeping the previous one; every component when no id is given

```text
Usage: universe component update [OPTIONS] [ID]
```

### Arguments

- `[ID]`

## universe component rollback

Remove Universe's newest build and never take its version again

```text
Usage: universe component rollback [OPTIONS] <ID>
```

### Arguments

- `<ID>`

## universe component use

What runs: latest (Universe's newest build), system (a runner's own program) or a version

```text
Usage: universe component use [OPTIONS] <ID> <BUILD>
```

### Arguments

- `<ID>`
- `<BUILD>`
