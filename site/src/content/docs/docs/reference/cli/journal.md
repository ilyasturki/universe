---
title: "universe journal"
description: "Journal entries of a game"
editUrl: false
sidebar:
  label: "journal"
  order: 24
---

Journal entries of a game

```text
Usage: universe journal [OPTIONS] [NAME]
```

## Arguments

- `[NAME]`: Game: exact id, then whole word, substring or path.

## Options

- `--remove <SESSION>`: Trash the entry of this session (a pending one is cancelled).
- `--write <SESSION>`: Write the entry of this session now: a retry, or a first entry for a session that never had one.
- `--force`: With --write: replace the entry the session already has.
- `--retry`: Start the entry owed to the oldest session waiting for another try; without a game, across the library.
- `-y, --yes`: Do not ask for confirmation.
