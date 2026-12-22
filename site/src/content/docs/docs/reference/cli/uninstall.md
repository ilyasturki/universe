---
title: "universe uninstall"
description: "Uninstall a game: trashes its install folder, keeps it in the library"
editUrl: false
sidebar:
  label: "uninstall"
  order: 12
---

Uninstall a game: trashes its install folder, keeps it in the library

```text
Usage: universe uninstall [OPTIONS] <NAME>
```

## Arguments

- `<NAME>`: Game: exact id, then whole word, substring or path; with --source, the store's id of an install no library game uses.

## Options

- `-y, --yes`: Do not ask for confirmation.
- `--source <SOURCE>`: Trash that store's install of \<name\>, which the library does not hold, or its stopped download.
