---
title: "universe update"
description: "The games with an update and how each is updated, then the store updates after asking; or update one game"
editUrl: false
sidebar:
  label: "update"
  order: 9
---

The games with an update and how each is updated, then the store updates after asking; or update one game

```text
Usage: universe update [OPTIONS] [NAME]
```

## Arguments

- `[NAME]`: Game: exact id, then whole word, substring or path; lists pending updates when omitted, of the games not hidden.

## Options

- `--all`: Every game, hidden ones too: its version, upstream's latest and its status.
- `--mark-current <BUILD>`: After updating the game by hand: take upstream's newest build, or BUILD, as the one installed.
- `-y, --yes`: Do not ask before updating.
