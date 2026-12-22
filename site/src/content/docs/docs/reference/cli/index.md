---
title: "CLI"
description: "Every universe command, as the binary describes it."
editUrl: false
sidebar:
  label: "Overview"
  order: 0
---

Universe: launch, record and remember your games

```text
Usage: universe [OPTIONS] [COMMAND]
```

## Options

- `--json`: Print raw JSON instead of tables.

## Commands

- [`universe ls`](/docs/reference/cli/ls/): Library, last played first (default command)
- [`universe play`](/docs/reference/cli/play/): Launch a game (exact › word › substring or path) and wait for it to end; the game ends with this command (Ctrl-C stops it, or calls off a launch still getting ready)
- [`universe stop`](/docs/reference/cli/stop/): Stop the running session
- [`universe status`](/docs/reference/cli/status/): Current session and last sessions
- [`universe links`](/docs/reference/cli/links/): The sites a game can be searched on (IGDB, SteamGridDB, ProtonDB, PCGamingWiki, Lutris, HowLongToBeat); with a site, opens the search where this session can
- [`universe info`](/docs/reference/cli/info/): Source, build, installed version, prefix, hours, modules
- [`universe search`](/docs/reference/cli/search/): Search a source's catalogue
- [`universe install`](/docs/reference/cli/install/): Install a title from a source
- [`universe update`](/docs/reference/cli/update/): The games with an update and how each is updated, then the store updates after asking; or update one game
- [`universe rm`](/docs/reference/cli/rm/): Remove a game: parks recordings and journal; --purge trashes the prefix
- [`universe restore`](/docs/reference/cli/restore/): Bring back a game rm removed: unhides it and moves its recordings back, never over a file already there
- [`universe uninstall`](/docs/reference/cli/uninstall/): Uninstall a game: trashes its install folder, keeps it in the library
- [`universe data`](/docs/reference/cli/data/): Where a game's data lives, each part's size: install, prefix, saves, Universe's files, recordings, logs; or act on its prefix
- [`universe storage`](/docs/reference/cli/storage/): Universe's folders with their size and free space, the games by size, and what no game holds any more
- [`universe saves`](/docs/reference/cli/saves/): A game's saves through ludusavi: where they are, the backups kept, backing up, restoring, exporting
- [`universe add`](/docs/reference/cli/add/): Add a game by its file: a program, or a ROM, image or folder for an emulator
- [`universe runner`](/docs/reference/cli/runner/): Runners: what starts a game (proton, wine, linux and the emulators), where each was found, their options
- [`universe component`](/docs/reference/cli/component/): Components: the Proton and Wine builds, emulators and tools, those on the system and those Universe installs and updates
- [`universe set`](/docs/reference/cli/set/): Set game keys: runner=dolphin proton=proton-em options.fullscreen=false capture.cursor=true hidden=true
- [`universe launch-keys`](/docs/reference/cli/launch-keys/): The launch keys: what `set` and `config set launch.*` take, with each one's type, default and scope
- [`universe sessions`](/docs/reference/cli/sessions/): Sessions of a game
- [`universe stats`](/docs/reference/cli/stats/): Play time over a week (the default), a month, a year or all time: the totals, the time of each day (week, month) or month (year, all), the games ranked by time; with a game, that game's time and its records across all time. A day runs from 06:00 to 06:00, a session past 06:00 counts on both days; hidden and removed games count; hours with no date (Lutris's) count in --all alone
- [`universe logs`](/docs/reference/cli/logs/): What a session's processes wrote: the unit's journal, the launched command line first
- [`universe journal`](/docs/reference/cli/journal/): Journal entries of a game
- [`universe recordings`](/docs/reference/cli/recordings/): Recordings of a game
- [`universe media`](/docs/reference/cli/media/): Artwork of a game (`all` refreshes every game)
- [`universe module`](/docs/reference/cli/module/): Modules and their settings
- [`universe source`](/docs/reference/cli/source/): Sources and their settings
- [`universe extension`](/docs/reference/cli/extension/): Extensions: modules, sources and themes that do not ship with Universe, from its index, a URL, an archive or a folder
- [`universe sources`](/docs/reference/cli/sources/): Sources and their state: login, cached library, install folder
- [`universe login`](/docs/reference/cli/login/): Log into a source: prints the link and what to do there, then takes the code or key, from the terminal or piped on stdin
- [`universe library`](/docs/reference/cli/library/): Owned titles of a source
- [`universe scan`](/docs/reference/cli/scan/): Scan installed games of the sources (all by default)
- [`universe migrate`](/docs/reference/cli/migrate/): Import the Lutris library (report only without --apply)
- [`universe discover`](/docs/reference/cli/discover/): What other launchers (Lutris, Steam, Heroic) and the emulators' own folders hold on this machine, and what can be imported
- [`universe doctor`](/docs/reference/cli/doctor/): Check prerequisites of the core, the enabled modules and sources; past a config.toml that does not read, on the defaults
- [`universe setup`](/docs/reference/cli/setup/): After an install: put the desktop's part in place (GNOME's shell extension), then run doctor
- [`universe steam`](/docs/reference/cli/steam/): Universe Big Screen in Steam's library, for Game Mode
- [`universe config`](/docs/reference/cli/config/): Global config
- [`universe output`](/docs/reference/cli/output/): Playback outputs; with an id, play through that one: the system default, as the desktop's own picker sets it
- [`universe screenshot`](/docs/reference/cli/screenshot/): Take a screenshot through the module that provides one
- [`universe screenshots`](/docs/reference/cli/screenshots/): The player's own screenshots, newest first: of one game, or of every game
- [`universe achievements`](/docs/reference/cli/achievements/): A game's achievements, as its store last listed them
- [`universe controller`](/docs/reference/cli/controller/): Controller macros: paddles and spare buttons bound to actions
- [`universe network`](/docs/reference/cli/network/): Wi-Fi through NetworkManager: the networks in range (default), joining, forgetting
- [`universe bluetooth`](/docs/reference/cli/bluetooth/): Bluetooth through BlueZ: paired and found devices (default), pairing, forgetting
- [`universe lock`](/docs/reference/cli/lock/): The Universe session's PIN lock: whether a PIN is set, forgetting it, the sleep watcher
- [`universe rescan`](/docs/reference/cli/rescan/): Reload config, reread the library, add the games under the emulators' own folders (universe discover lists them)

```text
Games are named by id, whole word, substring or path; an ambiguous name asks on a terminal and fails elsewhere.
A game starts through its runner: proton (umu-run), wine, linux, or an emulator (`universe runner ls`); `universe add <file> --runner <id>` adds one.
A game runs as the transient unit universe-game-<id>-<session>.service; `universe session-end` closes it when its cgroup empties.

Files:
  ~/.config/universe/config.toml — paths, launch defaults, enabled modules and sources, [modules.<id>] and [sources.<id>] settings, keys
  ~/.local/share/universe/games/<id>/ — game.toml, sessions.jsonl, journal/, media/
  ~/.config/universe/modules/<id>/, ~/.config/universe/sources/<id>/ — user modules and sources, overriding the shipped ones
  ~/.local/share/universe/modules/<id>/, ~/.local/share/universe/sources/<id>/ — their data: caches, logins
  ~/.local/share/universe/saves/<id>/ — a game's save backups, as ludusavi lays them out (paths.saves_root)
  ~/.local/share/universe/ludusavi/ — the config and manifest of Universe's ludusavi, apart from your own
  ~/.local/state/universe/current-session.json — the running session
  ~/.local/state/universe/logs/<id>/<session>/ — Proton's and DXVK's logs of a launch with debug_log on; the game's own output is the journal's (`universe logs`)
  $XDG_RUNTIME_DIR/universe/controller.lock — held by the one controller watcher (the launcher's, or a session's)
  $XDG_RUNTIME_DIR/universe/active-pad — the sysfs device of the pad a button was last pressed on: player 1 in the emulators

Environment:
  UNIVERSE_CONFIG_HOME, UNIVERSE_DATA_HOME, UNIVERSE_STATE_HOME, UNIVERSE_CACHE_HOME — replace the XDG directories
  UNIVERSE_MODULES_PATH, UNIVERSE_SOURCES_PATH — extra module and source roots, colon-separated
  RUST_LOG — tracing filter, warn (and each screenshot's timings) by default

Errors are printed as `universe: <kind>: <message>` on stderr. --json works on every command: a command that changes something
prints one object, {"ok", "error", "message", "result"}, as does any command that fails.
A command that asks first takes --yes; without a terminal, or under --json, it refuses rather than ask.

Exit status: 0 done; 1 failed, in whole or in part; 2 usage (the command line, or a question no one can answer); 130 play stopped by a second Ctrl-C.
```
