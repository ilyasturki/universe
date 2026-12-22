---
title: "universe logs"
description: "What a session's processes wrote: the unit's journal, the launched command line first"
editUrl: false
sidebar:
  label: "logs"
  order: 23
---

What a session's processes wrote: the unit's journal, the launched command line first

```text
Usage: universe logs [OPTIONS] <NAME> [SESSION]
```

## Arguments

- `<NAME>`: Game: exact id, then whole word, substring or path.
- `[SESSION]`: A session id (`universe sessions`); default the running one, else the last played.

## Options

- `-n, --lines <LINES>`: The last N lines; 0 prints them all. Default `200`.
- `-f, --follow`: Keep printing as the game writes (the running session).
