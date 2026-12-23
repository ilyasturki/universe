# Extensions

An extension is a module, a source or a theme that does not ship with Universe. The UI calls them
add-ons. A module or a source is the same folder a shipped one is (`docs/api.md`, Module protocol
and Source protocol): a `module.toml` or a `source.toml` at its root, and the programs it names. A
theme is a look for Universe Big Screen: a `theme.toml` and its own QML tree, whose root is
`theme.qml` (`docs/frontends.md`, Themes). An extension runs as you, with your files and your
accounts: nothing sandboxes it, and a theme's QML can reach them as well as a program can.

## Layout

```
my-module/
  module.toml        # or source.toml: one kind's manifest, never two
  bin/…              # the hooks or the source's exe the manifest names, executable

my-theme/
  theme.toml
  theme.qml          # the look's root, loaded in place of a built-in one
  overlay.qml        # optional: what draws over a running game; without it, the Universe look's dock (frontends.md › Themes)
  screenshot.png     # what theme.toml's `screenshot` names: shown beside its name
  …                  # the rest of its QML tree, its pictures and sounds
```

Every manifest starts with the same fields: `api`, `id`, `name`, `version`, `description`, and
optionally `author`, `license`, `homepage` (an https:// address) and `screenshot` (a PNG or JPEG
inside the folder, by its path there). What they say is shown as one plain line each: control,
bidirectional and invisible characters are dropped, `<` and `>` are drawn as `‹` and `›`, and a text
is cut at 60 characters for `name`, `author` and `license`, 40 for `version`, 300 for `description`.
`examples/theme/` is a theme of a few files to start from:

```toml
api = 2
id = "sample"
name = "Sample"
version = "1.0.0"
description = "The smallest theme: the library as a row of covers, and every look a Start away."
author = "Ilyas Turki"
license = "MIT"
homepage = "https://github.com/YOU/REPO"
screenshot = "screenshot.png"
```

Universe looks extensions up in three places. On the same id, a later one wins:

1. `$XDG_DATA_HOME/universe/extensions/<module|source|theme>/<id>/`: what `universe extension install`
   put there, with `<id>.json` beside each one (where it came from, which `update` fetches again);
2. the shipped ones (`$UNIVERSE_MODULES_PATH` / `$UNIVERSE_SOURCES_PATH`, then
   `$XDG_DATA_DIRS/universe/{modules,sources}`);
3. your own, `$XDG_CONFIG_HOME/universe/{modules,sources,themes}/<id>/`, the folder to work on one in.

A theme has no shipped folder: the built-in looks (`reprise`, the Universe look, which `universe`
also names; `switch2`; `ps5`) are not folders. A theme in your own folder is loaded in place, with
the same checks as an installed one, and shows `origin` `local`.

Installing an id that ships (a built-in look's, for a theme), or that your own folder holds, is
refused, and so is an id another kind holds: two kinds never share one.

## Achievements for a game no store lists

A module gives the games of an emulator, or added by hand, an achievements list with one hook:
`achievements = "bin/list"` under `[hooks]` prints the game's achievements, one JSON object per line,
each with a `key`, a `name`, a `description`, an `unlocked_at` when earned and optionally a `grade`
(`bronze`, `silver`, `gold` or `platinum`, a console's trophy). Universe runs it when the list is asked
for and after each session. `docs/api.md`, Achievements provider, has the fields and the rules.

## API number

The manifest's `api` names the extension API it was written for. This Universe reads **api 2**.
An extension whose `api` it does not read, or that names none, is refused at install. Found later,
after an update of Universe, it stays listed but unavailable: its hooks never run, its source
verbs are refused, a theme is listed in Settings › Appearance but cannot be picked, and
`universe doctor` shows an `extension-api` line for it, whether it is on or off.

The API grows without a bump while every change is an addition: a new hook, field, setting key,
event or `api` member that an older extension simply does not use. For a theme, the API is the part
of the QML `api` object `docs/frontends.md` lists under What a theme can rely on. A change that
would break an extension written for api 2 bumps the number, and Universe then reads the range it
still supports.

`[requires] core` (comparators on Universe's version) still applies on top, for an extension that
needs a feature added later in the same api: an install refuses a module or a source it rules out, with
the version it needs.

A source's `[[tools]]` pins only stand in for its own programs: it pins nothing while it is off, a
shipped source's pin wins over an extension's of the same id, and a pin is only fetched for the
source that declares it. Once fetched, its program sits in `$XDG_DATA_HOME/universe/bin` like every
fetched tool.

## Installing

```
universe extension ls                       # the index's extensions, the installed ones and your own themes (origin "local")
universe extension install now-playing      # an id from the index
universe extension install https://example.org/now-playing-1.2.0.tar.gz
universe extension install ./now-playing.tar.gz
universe extension install ~/src/now-playing    # a folder, copied
universe extension update [id]              # every installed one when no id is given
universe extension remove now-playing
universe extension pack ~/src/now-playing   # the archive and the entry to propose (below, Sharing)
```

An install asks first, before anything is unpacked. It says on a line of its own that the extension
runs with your rights, then who wrote it, where it comes from (the index, or Unlisted for a URL, an
archive or a folder), the address of its source and what it replaces. What is installed is what was asked about: an entry that changed in between is asked about again. `--yes` accepts without asking, and still prints it. An archive is a tar (plain, gzip or xz) or a zip, holding the folder at its root or in its
one folder, as a release archive does, 50 MB at most, a local one too. It is refused past 500 MB or
20,000 files unpacked, counted while unpacking, past 32 folders deep, and for a link that leads out of its folder. URLs are https:// only, or http:// on this
machine (`127.0.0.1`, `localhost`). A path holds a `/` (`./now-playing`):
a bare word is always an id of the index. Replacing an installed extension waits until no game
runs.

Installing does not switch an extension on: `universe module enable <id>` or
`universe source enable <id>` does, and so do the Features and Stores pages. A theme is picked in
Settings › Appearance. An update replaces the folder in place. An index install takes the index's
version when it is newer: X.Y.Z compared as numbers, so an index that goes back offers nothing (a
version that is not X.Y.Z offers any other). Any other install is fetched again from its URL, archive or folder. When a
link's file is no longer the one installed, or the author changed, `update` asks before replacing it
(`--yes` accepts). Removing
switches a module or a source off, then
deletes its folder; removing the theme in use puts the default look back. What it saved under
`$XDG_DATA_HOME/universe/{modules,sources}/<id>/` stays. A theme in your own folder is not removed
by the CLI: delete its folder.

A theme that fails to load puts the default look back, with a notice. One that loads but leaves no
way out, because it breaks once running or offers no other look, is left by holding HOME on the
pad for 5 s: Universe reads that hold itself, whatever the theme's QML does, puts the default look
back with the same notice, and no longer remembers the theme as the look to start on.

In the UI, the Features and Stores pages of every look end on a "Get more…" row, Settings ›
Appearance has one after the looks, and Universe Desktop has one in Stores and in Features. It opens
the list of add-ons, and each one's page: what it does, its author, licence and source, then Install
after a confirmation that opens on its no, says it runs with your rights and names the author. The UI installs from the
index only. An unlisted extension installed from the CLI shows an Unlisted tag in the lists; its page
checks its link for a new file, asks before replacing it, and removes it.

## Sharing

`universe extension pack <folder>` checks the folder (the manifest's fields, its `api`, an id no
shipped one holds, programs that are executable, a `screenshot` inside it, nothing left of the
starter's address or picture), lists what it packs and the hidden files it leaves out, and refuses a
file that looks like a secret by its name (`.env`, `secrets.env`, `client_secret.json`, `cookies.txt`) or its content (a private key, a token, a password or an API key in a JSON, YAML, .ini or TOML file), naming it. It then writes
`<id>-<version>.tar.gz`, the screenshot, and `<id>.toml`, the registry entry. Attach the archive (and
the screenshot) to a release tagged `v<version>`, then propose the entry on the page it opens. The archive's address is
guessed from a GitHub `homepage`; `--url` sets it, `--out` says where the files go (the current
folder, or beside the packed one when run from inside it), `--no-open` keeps the browser closed. `examples/` has one folder of each kind to start from.

## By hand

The CLI is not needed:

1. Put the folder under `$XDG_DATA_HOME/universe/extensions/module/<id>/` (or `source/<id>/`,
   `theme/<id>/`), named after its manifest's `id`. Make its programs executable.
2. Switch it on: `universe module enable <id>`, or `enabled` in `config.toml`'s `[modules]` or
   `[sources]`; a theme shows in Settings › Appearance the next time it opens.

Without a `<id>.json` beside it, it reads as unlisted and `update` leaves it alone. To work on an
extension, use `$XDG_CONFIG_HOME/universe/modules/<id>/` instead: that folder wins over an
installed copy. So does `$XDG_CONFIG_HOME/universe/themes/<id>/` for a theme, which needs no
install: Settings › Appearance lists it the next time it opens. An edit to its files shows at the
UI's next start.

## The index

`extensions.index` in `config.toml`, or `UNIVERSE_EXTENSIONS_INDEX`, is an https:// URL or a file.
When empty it is the one the registry (below) publishes,
`https://raw.githubusercontent.com/ilyasturki/universe-extensions/index/index.json`:

```json
{
  "schema": 1,
  "extensions": [
    {
      "id": "now-playing",
      "kind": "module",
      "name": "Now Playing",
      "version": "1.2.0",
      "description": "Shares the game you play as your chat status.",
      "api": 2,
      "url": "https://example.org/now-playing-1.2.0.tar.gz",
      "sha256": "…",
      "size": 48000,
      "homepage": "https://example.org/now-playing",
      "author": "Ada Moreau",
      "license": "MIT"
    }
  ],
  "removed": [{"id": "old-thing", "reason": "it sent data without saying so"}]
}
```

`kind` is `module`, `source` or `theme`. `url` is the archive and `sha256` its digest: an archive
whose digest differs is refused, and so is one whose manifest holds another id, kind, name or version
than its entry. A `url` that names a file is only read from an index that is a file itself. An update that
the index lists for another `api` is not offered. The index is HTTPS plus these pins, with no
signature. Universe reads schema 1 and refuses a newer one. `author`, `license`, `screenshot` (an
https:// picture) and `removed` are optional.

An installed add-on that `removed` names is turned off, with a notice carrying the reason, told until
the player has seen it once.
Nothing is deleted: its page removes it. It cannot be switched on while withdrawn, nor updated or
installed again from any address, and stays off if the withdrawal is lifted. A theme in use gives way
to the default look at once. Universe keeps the list on disk, so what it knows withdrawn never runs,
offline too, and a damaged list is read from the copy kept beside it. With an add-on installed, each app reads the list again in the background when it starts,
and at a launch when it was last read over six hours ago; neither waits for it. During a game, the
withdrawn module's `post-launch` service stops and its later hooks do not run; the game goes on.

Universe keeps the last index it read in its cache folder. When the index cannot be reached, that
list is shown and marked as the last one seen; installing still needs the network.

The registry is [ilyasturki/universe-extensions](https://github.com/ilyasturki/universe-extensions).
To list an extension there, open a pull request adding `extensions/<id>.toml` to its `main` branch.
CI writes `index.json` to the `index` branch from those entries, so nobody edits it by hand. The
registry's README says what an entry holds and what a pull request's check covers.
