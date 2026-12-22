# Reference and developer docs

The player's guide is at [universe.ilyasturki.com/docs](https://universe.ilyasturki.com/docs/). This page is for scripting, configuring and extending Universe.

## Developer docs

- [Core API](api.md): the core, the CLI's contract, config, modules and sources
- [Frontends](frontends.md): how the UI is built, and how to write another frontend or a theme
- [Extensions](extensions.md): modules, sources and themes that do not ship with Universe

## Commands

`universe` does everything the apps do. `universe <command> --help` gives its flags, and `--json` works on every command.

| Command | Does |
| --- | --- |
| `ls` | Library, last played first (default command) |
| `play` | Launch a game (exact › word › substring or path) and wait for it to end; the game ends with this command (Ctrl-C stops it, or calls off a launch still getting ready) |
| `stop` | Stop the running session |
| `status` | Current session and last sessions |
| `links` | The sites a game can be searched on (IGDB, SteamGridDB, ProtonDB, PCGamingWiki, Lutris, HowLongToBeat); with a site, opens the search where this session can |
| `info` | Source, build, installed version, prefix, hours, modules |
| `search` | Search a source's catalogue |
| `install` | Install a title from a source |
| `update` | The games with an update and how each is updated, then the store updates after asking; or update one game |
| `rm` | Remove a game: parks recordings and journal; --purge trashes the prefix |
| `restore` | Bring back a game rm removed: unhides it and moves its recordings back, never over a file already there |
| `uninstall` | Uninstall a game: trashes its install folder, keeps it in the library |
| `data` | Where a game's data lives, each part's size: install, prefix, saves, Universe's files, recordings, logs; or act on its prefix |
| `storage` | Universe's folders with their size and free space, the games by size, and what no game holds any more |
| `saves` | A game's saves through ludusavi: where they are, the backups kept, backing up, restoring, exporting |
| `add` | Add a game by its file: a program, or a ROM, image or folder for an emulator |
| `runner` | Runners: what starts a game (proton, wine, linux and the emulators), where each was found, their options |
| `component` | Components: the Proton and Wine builds, emulators and tools, those on the system and those Universe installs and updates |
| `set` | Set game keys: runner=dolphin proton=proton-em options.fullscreen=false capture.cursor=true hidden=true |
| `launch-keys` | The launch keys: what `set` and `config set launch.*` take, with each one's type, default and scope |
| `sessions` | Sessions of a game |
| `stats` | Play time over a week (the default), a month, a year or all time: the totals, the time of each day (week, month) or month (year, all), the games ranked by time; with a game, that game's time and its records across all time. A day runs from 06:00 to 06:00, a session past 06:00 counts on both days; hidden and removed games count; hours with no date (Lutris's) count in --all alone |
| `logs` | What a session's processes wrote: the unit's journal, the launched command line first |
| `journal` | Journal entries of a game |
| `ask` | Ask the assistant about a game: the answer prints as it is written; --dry-run prints what would be sent |
| `listen` | Speak a question and print it, read on this machine; Enter or Ctrl-C ends it |
| `recordings` | Recordings of a game |
| `media` | Artwork of a game (`all` refreshes every game) |
| `module` | Modules and their settings |
| `source` | Sources and their settings |
| `extension` | Extensions: modules, sources and themes that do not ship with Universe, from its index, a URL, an archive or a folder |
| `sources` | Sources and their state: login, cached library, install folder |
| `login` | Log into a source: prints the link and what to do there, then takes the code or key, from the terminal or piped on stdin |
| `library` | Owned titles of a source |
| `scan` | Scan installed games of the sources (all by default) |
| `migrate` | Import the Lutris library (report only without --apply) |
| `discover` | What other launchers (Lutris, Steam, Heroic) and the emulators' own folders hold on this machine, and what can be imported |
| `doctor` | Check prerequisites of the core, the enabled modules and sources; past a config.toml that does not read, on the defaults |
| `setup` | After an install: put the desktop's part in place (GNOME's shell extension), then run doctor |
| `steam` | Universe Big Screen in Steam's library, for Game Mode |
| `config` | Global config |
| `output` | Playback outputs; with an id, play through that one: the system default, as the desktop's own picker sets it |
| `screenshot` | Take a screenshot through the module that provides one |
| `screenshots` | The player's own screenshots, newest first: of one game, or of every game |
| `achievements` | A game's achievements, as its store last listed them |
| `controller` | Controller macros: paddles and spare buttons bound to actions |
| `network` | Wi-Fi through NetworkManager: the networks in range (default), joining, forgetting |
| `bluetooth` | Bluetooth through BlueZ: paired and found devices (default), pairing, forgetting |
| `lock` | The Universe session's PIN lock: whether a PIN is set, forgetting it, the sleep watcher |
| `rescan` | Reload config, reread the library, add the games under the emulators' own folders (universe discover lists them) |

## Launch settings

`universe launch-keys` lists every setting a launch reads, with its type, default and scope. Set one for a game with `universe set <game> key=value`, or for every game with `universe config set launch.key value`.

## Runners

`universe runner ls` lists what starts a game, where each was found, and its options. `universe runner set <id> key=value` changes them.

## config.toml

`~/.config/universe/config.toml` holds the settings every game shares. [Every key and its default](api.md#configtoml).

## Nix options

The flake has a [NixOS module](../nix/nixos.nix) for the system and a [Home Manager module](../nix/home-manager.nix) for the apps. Each option is described where it is declared.

```nix
# NixOS configuration
imports = [ inputs.universe.nixosModules.default ];
programs.universe.enable = true;
programs.universe.session.enable = true; # optional: the Universe login session

# Home Manager configuration
imports = [ inputs.universe.homeModules.default ];
programs.universe.enable = true;
```
