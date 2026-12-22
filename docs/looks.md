# Adding a look

A look is one row in `THEMES` (`ui/universe_ui/themes.py`) and one folder, `ui/universe_ui/qml/<id>/`. The setup, Settings, the tests and the tools list the looks from those rows. A console look (Switch 2, PS5, Wii U, PS3) draws its own shell and pages over the shared kit, `ui/universe_ui/qml/kit/`; the Universe look (`reprise`, at the root of `qml/`) keeps its own shell. The pages' contract (`shell`, `args`, `hints`, `closeRequested`) is in `qml/switch2/README.md`, what `api` holds in `docs/frontends.md`.

## The registry row

| Key | What it says |
|---|---|
| `id`, `name` | the folder's name, and the name in the pickers |
| `entry` | the root of its QML, `<id>/theme.qml`; the look's folder is this file's |
| `overlay` | what opens over a game; `hold_ms` where a HOME hold there differs |
| `osd` | the volume level's drawing |
| `ask` | the assistant's colours, type, sounds and keyboard, for the bubble and panel every look shares; without it, the Universe look's |
| `lock` | the PIN pad's drawing; without it, the plain one in the look's `ground` and `accent` |
| `frame` | true only when the look answers `covered()`, to bridge the swap with the game's frame |
| `ground`, `accent`, and `dark_ground`, `dark_accent` | what the window, the opening animation and the lock screen are drawn in |
| `detail` | one line under the name in Settings |
| `unlocked` | the heading of an achievement |
| `schemes` | `["dark"]`, `["light"]`, or both: both give the colour modes in Settings, the tests and the takes |
| `owner`, `trademark` | who owns the console's name: the trademark line of Settings › About is made from them |

The id also goes into `BUILTIN_THEMES` (`crates/universe/src/extensions.rs`), so that no installed theme takes it; `test_core_contract.py` fails until it does.

## Files, in order

1. The row, and the id in `BUILTIN_THEMES`.
2. `qml/<id>/LookPicture.qml`: the look in miniature, drawn from shapes at any size, with no text to read. The setup and Settings show it in a list of six, about 200 px wide.
3. `qml/<id>/core/Theme.qml` and `sound/Sound.qml`, singletons each named in the `qmldir` beside it: colours per scheme, sizes multiplied by the text size, durations. The kit cannot import them, so it takes colours, fonts and durations as properties and plays sounds through `shell.play(name)`.
4. `qml/<id>/theme.qml`: a `Kit.Shell` holding the home, the page stack, the dialog, the text sheet, the folder sheet, the chooser and the launch screen.
5. `pages/OnboardingPage.qml`, then Home, Settings with its `pages/Sections.js`, the forms, the library, the game page, the store, media, the journal, statistics, and the overlay. The shell pushes pages by name: keep the names the other consoles use.
6. `ui/tests/looks/<id>.py`: an `Adapter(Look)` with only what differs from the console `Look` of `ui/tests/looks/__init__.py` (names of pages and popups, keys, sections left out and why). A look with nothing to say needs no file.
7. `ui/tests/layout_allowlist/<id>.toml`: findings of the layout check that are right as drawn, each with its reason. Start without it.
8. `site/media/takes/<id>.toml`: its docs pictures, the first one `look-<id>`. `site/README.md` has the format.

## What the shell expects of the look's items

`theme.qml` hands `Kit.Shell` these. Dialog, sheet, folder sheet and chooser derive from `Kit.Modal`, which gives `open`, `present(done)` and `finish(answer)`.

| Item | What it has |
|---|---|
| `dialog` | `show({message, detail, buttons, index, danger}, done)`, `done(i)`; `finish(-1)` withdraws it; `detail` can change while open (a passkey being typed) |
| `sheet` (text) | `show({title, value, secret, numeric, path, max}, done)`, `done(text)`; `showPair({title, labels, first, second}, done)`, `done([a, b])`; `done(null)` and `finish(null)` when cancelled |
| `folder` | `show({title, path, files}, done)`, `done(path)`, `done(null)` when cancelled |
| `chooser` | `open` alone for the shell, which fills it through the theme's `choose(title, items, done)` and `rechoose(items)` |
| `splash` | `begin(game, from)` starts the launch (it calls `game.launch()`); `done()` ends it; `running`, `waiting` (launched, its window not up), `launchedSession`; signals `finished()` and `failed(game, message)` |

The theme also defines `pick(spec, done)`, which the kit's pages open a list with: `{title, choices, icons, index, alt, at}`, `done(i, toAll)` with -1 when cancelled, `toAll` true for the second button, named `alt`. Its `hints` read the open item's `hints`.

## What the kit gives

- `Shell.qml`: the stack, questions and menus, launching, closing and resuming a game, the power menu, pairing, components, add-ons, install proposals, journals left to write, and the keys no page took. The first block of the file is what a look overrides: `play`, `choose`, `powerItems`, `closeQuestion`, `homeBack`, and the words that differ (`machine`, `restMode`, `settingsName`).
- Pages without their drawing: `FormPage`, `GameSettingsPage`, `ControllersPage`, `AddGamePage`, `SessionLogPage`, `ArtworkSlotPage`, `DataPage`, `SettingsSearchPage`. The look's page derives from one, hands it its lists and draws them.
- `LoginCard`: the card of a sign-in or of an add-on's source: when it shows, its words, the room its picture gets. `FormPage` gives its `link`, and `metaLine(danger)`, the meta and warning escaped for a `StyledText`.
- Pieces: `Modal`, `HintGlyph`, `JobLine`, `Scrollbar`, `HomeMusic`, and for the pointer `Touch` (tap, long press, right click), `Swipe` (drag and fling), `Block` (nothing beneath gets the press).
- Functions: `Forms.js` (form rows and their editors), `Artwork.js`, `Details.js`, `Groups.js`, `Removal.js`.

Share something once two looks hold it the same. Keep a copy where sharing would take more options than the copy has lines.

The look's `Label` sets `textFormat: Text.PlainText`: an add-on's name, author and description are a stranger's words, and an automatic format would draw their markup and fetch their pictures. `test_addons.py` holds every look to it.

Three traps of QML that cost time here:

- A component with a `required` property loses `modelData` when it is a `Repeater`'s or a list's delegate: give the property a default.
- A property `home` beside one named `onHome` leaves `onHome` unbound, since `on<Name>` is read as a signal handler: hence the shell's `homePage`.
- An `id` wins over a property of the same name inside its file: `rows: rows` hands the item called `rows` to the base.

## Running and checking

```sh
UNIVERSE_UI_ARGS="--fake --no-gamepad --theme <id>" just ui-shot <dir> Wait:3 Shot:home.png
.venv/bin/python -m pytest -q -n 4 ui/tests -k <id>
.venv/bin/python -m pytest -q -n 4 ui/tests/test_layout.py -k <id> -m "not layout_matrix"
just test layout
just layout-findings
```

The third command holds every screen of the look at one window size, `just test layout` at all six, and `just layout-findings` writes each finding with a shot. Shots are drawn without shaders; `just ui-record` records with them.

## Before landing

These came back again and again while the Switch 2 and PS5 looks were made. Check each on every screen.

- **Text fits** at Large and Larger, at 1280x800: rows grow and wrap; descriptions, side lists, captions, tile titles, a title beside a logo.
- **Layers are opaque.** Menus, notices and sheets hide what they cover and leave the hint strip clear; content ends above it.
- **The setup** shows nothing of the home before its card, and the card has the focus before the old screen lifts. B, Home and Start inside it, a change of look halfway, and a skip that asks first.
- **A refresh keeps the place.** Lists, grids and open menus keep cursor and scroll when their rows reload; when the row under the cursor goes, the cursor lands on its neighbour.
- **A result after its page closed** (an uninstall, a removal, an import, a timer, the video player) changes nothing on screen and logs no error.
- **An error says why** and A tries again; an empty list offers its first action.
- **A running or launching game:** no uninstall, a question before quitting or powering off, B on the launch screen calls the launch off, and the launch screen goes when the game ends or fails.
- **B and focus:** B closes the keyboard, the sheet or the dialog on top and nothing under it, the focus returns where it was, and a pairing request waits for an open sheet.
- **Pointer:** touch, right click, long press, wheel and swipe do what the keys do; a hidden strip takes no tap; a finger put down stops a coasting list.
- **Missing data:** no art, no logo, no thumbnail, an odd date, a picture with an absolute address, and `api` gone while the window closes.
- **The same actions everywhere:** what the other looks offer on a game, a recording, a journal entry or a setting is there too.
- **One motion:** every list scrolls with the same duration and curve.
