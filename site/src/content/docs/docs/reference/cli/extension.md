---
title: "universe extension"
description: "Extensions: modules, sources and themes that do not ship with Universe, from its index, a URL, an archive or a folder"
editUrl: false
sidebar:
  label: "extension"
  order: 29
---

Extensions: modules, sources and themes that do not ship with Universe, from its index, a URL, an archive or a folder

```text
Usage: universe extension [OPTIONS] <COMMAND>
```

## universe extension ls

The index's extensions and the installed ones

```text
Usage: universe extension ls [OPTIONS]
```

## universe extension install

Install an extension, asking first: an id from the index, an https:// URL, or the path (./x, ~/x, /x) of an archive (tar or zip) or a folder

```text
Usage: universe extension install [OPTIONS] <WHAT>
```

### Arguments

- `<WHAT>`

### Options

- `-y, --yes`: Install without asking.

## universe extension update

Fetch installed extensions again from where they came from: the index's newer version, else the URL, archive or folder; every one when no id is given

```text
Usage: universe extension update [OPTIONS] [ID]
```

### Arguments

- `[ID]`

## universe extension remove

Remove an installed extension, a module or a source switched off first

```text
Usage: universe extension remove [OPTIONS] <ID>
```

### Arguments

- `<ID>`
