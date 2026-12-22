---
title: "universe saves"
description: "A game's saves through ludusavi: where they are, the backups kept, backing up, restoring, exporting"
editUrl: false
sidebar:
  label: "saves"
  order: 15
---

A game's saves through ludusavi: where they are, the backups kept, backing up, restoring, exporting

```text
Usage: universe saves [OPTIONS] <COMMAND>
```

## universe saves list

Where ludusavi finds the saves, and the backups kept

```text
Usage: universe saves list [OPTIONS] <NAME>
```

### Arguments

- `<NAME>`: Game: exact id, then whole word, substring or path.

## universe saves backup

Back the saves up now; unchanged saves make no new backup

```text
Usage: universe saves backup [OPTIONS] <NAME>
```

### Arguments

- `<NAME>`: Game: exact id, then whole word, substring or path.

## universe saves restore

Put a backup's saves back where the game reads them

```text
Usage: universe saves restore [OPTIONS] <NAME> [BACKUP]
```

### Arguments

- `<NAME>`: Game: exact id, then whole word, substring or path.
- `[BACKUP]`: The backup's id (`universe saves list`); the latest when omitted.

### Options

- `-y, --yes`: Do not ask for confirmation.

## universe saves export

Every backup of the game in one zip, which any ludusavi restores from once unpacked

```text
Usage: universe saves export [OPTIONS] <NAME> [TO]
```

### Arguments

- `<NAME>`: Game: exact id, then whole word, substring or path.
- `[TO]`: The folder the zip lands in. Default `.`.

## universe saves cloud

The game's cloud saves through its store: their state, a sync now, or the side a conflict keeps

```text
Usage: universe saves cloud [OPTIONS] <NAME>
```

### Arguments

- `<NAME>`: Game: exact id, then whole word, substring or path.

### Options

- `--download`: Bring the cloud's saves down, as before a session.
- `--upload`: Send the saves up, as after a session.
- `--keep-local`: Settle a conflict with the saves on this device: the cloud's are replaced.
- `--keep-cloud`: Settle a conflict with the cloud's saves: the ones here are backed up, then replaced.
- `-y, --yes`: Do not ask for confirmation.
