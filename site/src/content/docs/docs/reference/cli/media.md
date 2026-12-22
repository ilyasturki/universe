---
title: "universe media"
description: "Artwork of a game ("
editUrl: false
sidebar:
  label: "media"
  order: 26
---

Artwork of a game (`all` refreshes every game)

```text
Usage: universe media [OPTIONS] <NAME> <COMMAND>
```

## Arguments

- `<NAME>`: Game: exact id, then whole word, substring or path, or `all`.

## universe media refresh

Fetch art and details from the game's store, Steam, GOG GamesDB, libretro (and SteamGridDB with a key)

```text
Usage: universe media <NAME> refresh [OPTIONS]
```

### Options

- `--force`: Fetch again even when every slot is filled.

## universe media status

Every slot: what shows, the fetched default, the override, where each came from

```text
Usage: universe media <NAME> status [OPTIONS]
```

## universe media set

Pick a file or a URL for a slot: its override, kept over what refresh fetches

```text
Usage: universe media <NAME> set [OPTIONS] <SLOT> <SOURCE>
```

### Arguments

- `<SLOT>`: One of `box_front`, `square`, `banner`, `background`, `logo`, `wallpaper`, `screenshot`.
- `<SOURCE>`: Image file or http(s) URL, placed under the game's media/picked/.

## universe media unset

Remove a slot's pick, so it shows the fetched default again

```text
Usage: universe media <NAME> unset [OPTIONS] <SLOT>
```

### Arguments

- `<SLOT>`: One of `box_front`, `square`, `banner`, `background`, `logo`, `wallpaper`, `screenshot`.

## universe media candidates

List the candidates of a slot

```text
Usage: universe media <NAME> candidates [OPTIONS] [SLOT]
```

### Arguments

- `[SLOT]`: One of `box_front`, `square`, `banner`, `background`, `logo`, `wallpaper`, `screenshot`. Default `box_front`.

### Options

- `--page <PAGE>`: The provider's page (50 per page). Default `0`.

## universe media search

Search the provider's games by name (the title when empty), to find the id to pin

```text
Usage: universe media <NAME> search [OPTIONS] [QUERY]...
```

### Arguments

- `[QUERY]...`

## universe media pin

Pin the game to a provider id

```text
Usage: universe media <NAME> pin [OPTIONS] <PROVIDER> <ID>
```

### Arguments

- `<PROVIDER>`: One of `steam`, `gamesdb`, `sgdb`.
- `<ID>`: The game's id at the provider.
