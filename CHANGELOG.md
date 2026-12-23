# Changelog

## [0.0.23] - 2026-12-23

### Changed

- With a large library, the library, **Install**, **Media** and Settings open without the interface freezing, in every look.

### Fixed

- `universe doctor` no longer marks the pointer as a fault on Cinnamon on Wayland.
- On niri, a game set to full screen no longer puts its dialogs, or a second window it opens, full screen too.
- On niri and Cinnamon, one failure of the desktop no longer stops Universe from keeping a game full screen until you quit it.
- `universe extension pack` now stops at a password of five characters or one of several words in quotes, and no longer at the usual translations of "password", "token" or "key".
- The GOG login line of `universe doctor` says to sign in from Settings › Stores rather than naming a command.
- In the Switch 2, Wii U and Steam Big Picture looks, **Install** answers touch and the mouse.
- In the same three looks, the mouse wheel moves through the library.
- A page that opens by itself over a question, a list, a keyboard or the folder picker no longer leaves every button dead.
- **B** calls a launch off from the moment it starts, not only half a second later.
- In the Switch 2, Wii U and Steam Big Picture looks, the scroll bar of a long text no longer looks like a caret at the far right.
- In the PS3 look, one **Back** leaves a journal entry, the mouse wheel scrolls the options panel, the gallery shows its **A** hint, and the information page points at the screenshots below.
- In the PS5 look, the **Back** tab of a mouse or a touchscreen is a small round arrow that no longer covers the page, and with larger text the store's rows no longer run into the button above them.
- In the Steam Big Picture look, one tap acts on a settings row, the menu over a game has the header and the **A** and **B** hints and offers **Achievements** only for a game that has some, a long name stays readable atop a list at the largest text, and the volume level keeps clear of an answer.
- **HOME** over a game from a store add-on you removed no longer shows an error.
- In the PS3 look, a setting's value on two lines no longer runs into the hint under its name.
- In the Switch 2 look, first-run setup shows the whole line under **Enter the key**.

## [0.0.22] - 2026-12-23

### Added

- Ask about the game you're playing: hold the ask button, speak, let go, and the answer shows over the game, which keeps running. A long one opens in a panel, where you can ask more. The ask button is a spare one, such as **Share** or a back paddle, or **HOME** held on a pad without one, and **Ask** in the dock lets you type. Off until you turn on **Assistant** under Settings › **Features**. It answers through Codex, Claude, an OpenAI-compatible API or Ollama, and sends nothing before you ask. Your voice is read on your computer, by a model of about 430 MB downloaded at the first spoken question. `universe ask` does it from a terminal.
  ![Asking how to quit over a running game: the bubble listens, thinks, then writes the answer while the game runs](https://github.com/ilyasturki/universe/releases/download/v0.0.22/ask.avif)
- A **Steam Big Picture** look, inspired by the Steam Deck's gaming mode: recent games in a row, a side menu on **HOME** and quick access. Pick it under Settings › **Appearance**.
  ![The Steam Big Picture look: a row of recent games](https://github.com/ilyasturki/universe/releases/download/v0.0.22/look-steam.webp)
- A **Wii U** look, inspired by the console's menu: a grid of icons you can move and put in folders, and a plaza of little characters gathered around your games, one button away.
  ![The Wii U look: the grid of game icons](https://github.com/ilyasturki/universe/releases/download/v0.0.22/look-wiiu.webp)
- A **PS3** look, inspired by the console's cross: a row of categories, a column for each, over a moving wave. **Theme Settings** changes the wave's style, color, brightness, speed, amount and sparkles.
  ![The PS3 look: the cross over the wave](https://github.com/ilyasturki/universe/releases/download/v0.0.22/look-ps3.webp)
- Share the feature, store or theme you made: `universe extension pack` packs it and opens the page to propose it. Each proposal is checked automatically, then accepted by hand. **Get more…** shows the list and a page for each add-on, with who made it and what it can do. One withdrawn from the list is turned off, and Universe says why.
  ![Get more: the list of add-ons, filled with examples](https://github.com/ilyasturki/universe/releases/download/v0.0.22/addons.webp)
- COSMIC, Cinnamon on Wayland and niri are supported: Universe finds a game's window, brings it back to the front and takes its screenshot. niri's pointer hides while you play, and COSMIC records the game's window.
- **PS4 trophies**, **PS Vita trophies** and **Xbox 360 achievements**, under Settings › **Features**, list those shadPS4, Vita3K and Xenia Canary keep. shadPS4 needs your trophy key to record them.

### Changed

- First-run setup and Settings › **Appearance** show all six looks.
- The guide is half as long. The command line and developer docs moved to GitHub.
- Typing on a physical keyboard works in every look's searches and text fields, accents included. Letters no longer trigger shortcuts there, and long texts scroll at their normal size.
- Pages, video players and text fields can be used and left by touch or mouse. In the Switch 2, Wii U and Steam Big Picture looks, **Install** still needs a pad or a keyboard to pick a game.
- When a store isn't signed in, Universe says where to sign in.
- Updating an add-on installed from a link asks again when its files have changed.
- The journal's API key is hidden once entered.
- Universe needs systemd 250 or newer to start a game and says so on an older system. Ubuntu 22.04 is too old.

### Fixed

- On Hyprland 0.55 and newer, Universe brings a game's window to the front and hides the pointer again. The volume level shows over a full-screen game, and a window brought back stays full screen.
- Games in gamescope get your desktop's keyboard layout on KDE and NixOS, and on niri or Sway with Nix.
- On KDE, the pointer hides during a game after the right delay.
- **HOME** works over a game started outside Universe Big Screen.
- When a launcher opens before the game, a window recording no longer stays on the launcher. Without gamescope, it starts with the game's window.
- Achievements show your local time, and games added by hand look for theirs.
- **HOME** over a game added by hand no longer shows a "source manual" error.
- The PS5 look opens the screenshot you picked.
- A ROM folder picked by hand is remembered.
- Universe Desktop has all its icons outside GNOME.

## [0.0.21] - 2026-12-20

### Added

- A six-digit PIN under Settings › **Security** locks the Universe session: when it starts, before the machine sleeps so the lock is already up on wake, after the launcher restarts, and from **Lock** in the power menu. A controller, a keyboard or touch types it, nothing underneath reacts, and a running game stays paused behind the launcher. Forgot it? **Log out** on the lock screen, then `universe lock forget`. Asked for by @falhumai96 in #17.
  ![Settings, Security: the Set PIN row and what the PIN locks](https://github.com/ilyasturki/universe/releases/download/v0.0.21/settings-security.webp)

## [0.0.20] - 2026-12-16

### Added

- The Switch 2 look has a dark mode: **Color mode** under Settings › **Appearance** picks **System**, which follows your computer, **Light** or **Dark**.
  ![The Switch 2 look in dark mode: the HOME menu on a dark ground](https://github.com/ilyasturki/universe/releases/download/v0.0.20/look-switch2-dark.webp)
- In the Switch 2 look, holding **HOME** over a game opens **Quick Settings**: volume, sound output, a screenshot, controllers, the performance overlay, the frame rate limit, **Pause on HOME** and Sleep Mode. An add-on theme can bring an overlay of its own, an `overlay.qml` beside its `theme.qml`.
  ![Dead Cells running, then HOME held: Switch 2 Quick Settings over it, the volume raised, and B closing them](https://github.com/ilyasturki/universe/releases/download/v0.0.20/switch2-quick-settings.avif)
- Settings › **Accessibility** makes the text **Large** or **Larger** and turns on **High contrast**, each look keeping its own choice. The setup, the sign-in cards and each look's Home name their buttons and tiles for a screen reader.
  ![Settings, Accessibility: the Text size row and the High contrast switch](https://github.com/ilyasturki/universe/releases/download/v0.0.20/settings-accessibility.webp)
- Games from emulators have achievements: **PS3 trophies**, under Settings › **Features**, lists those RPCS3 keeps, with their grades, and **RetroAchievements** lists those of ten consoles with your account there. An achievement earned in hardcore mode says **Hardcore**.
- A DualSense or a DualShock 4 takes the light you pick: **Light colour** and **Light brightness** under Settings › **Controller**, or `universe controller light`. Universe puts it back each time the pad connects. Replug the pad once after the update.
- **Search on…** in a game's menu looks it up on IGDB, SteamGridDB, ProtonDB, PCGamingWiki, Lutris or HowLongToBeat, in your browser, or as a QR code for your phone where there is none. `universe links` prints the links.
- The play journal writes its entries through Claude, Google AI (Antigravity), Grok, GitHub Copilot or Mistral Vibe with the subscription you have, or through Ollama on your computer with no key.
- The installer adds **Universe Big Screen**, with its artwork, to Steam's library, and first-run setup offers it on a Steam Deck. `universe steam add` does it from a terminal, and the uninstall takes it out again.

### Changed

- First-run setup is shorter: you pick your look first, then it asks only what your machine makes a question of, every launcher's games already ticked and only the stores you use listed. With nothing found it offers three ways to start. Universe Desktop follows the same steps.
  ![First-run setup, listing the games found in other launchers, each ticked](https://github.com/ilyasturki/universe/releases/download/v0.0.20/first-run.webp)
- Home's row always starts with the games you played or added last, however few, and your library's newest releases fill the rest. Until you have played one, every look opens on the same game.
- In the PS5 look's **Game Library**, **Media Gallery** and Play Time, and the Switch 2 look's **All Software**, the shoulder buttons are drawn where they switch tabs.
- A feature that needs an account shows its fields before you turn it on.
- The installer names a system library that is missing and the package to install, and takes Python 3.15.
- The flake's packages carry a description, a license and their platforms, so NixOS search can list them.

### Fixed

- The PS5 look draws the label of a top bar button, such as **Settings**, clear of the games under it, and its menus, sheets and notices no longer let the page show through.
- Text no longer touches, overlaps or runs off its place across the three looks, on a 16:10 screen such as the Steam Deck's included.
- The Stats bars stand at their final height at once, instead of filling to the top first.
- The on-screen keyboard stays out of sight while a search keeps it below the window.
- Quitting Big Screen ends every video process it started.
- Stores and modules work where the system's Python is 3.10.

## [0.0.19] - 2026-12-05

### Added

- The PS5 look has new menu sounds and soft music on its home screen, all synthesized for Universe. The music stops when you leave the home screen, and **Home screen music** under Settings › **Appearance** › **Sounds** turns it off.
  ![Appearance in the PS5 look, with Home screen music on](https://github.com/ilyasturki/universe/releases/download/v0.0.19/ps5-appearance-sounds.webp)

### Changed

- The PS5 look's **Media Gallery** opens at once and scrolls smoothly however many screenshots, recordings and journal entries it holds, and stays where you were when a new capture arrives instead of jumping back to the top.

### Fixed

- A game played inside gamescope, its own or Big Screen's, stays in it instead of opening its window on the desktop. When Big Screen's window or its gamescope closes, or that gamescope crashes, the game ends too, even while **Pause on HOME** has it frozen.
- The Switch 2 look's **Album** and **Journal** stay where you were when a new capture or entry arrives, instead of jumping back to the top.
- A hidden game you played ranks in the stats with its cover in every look, and **A** on it opens its records.
- In the Switch 2 look's **Play Activity**, a ranked game with no artwork fits its title inside its small tile.
- Big Screen quits cleanly after one of its screens hit an error, instead of crashing on the way out, and the page saying Universe's core could not open no longer stays over Home once it opens.
- `universe extension ls` lists a theme from `~/.config/universe/themes/` as installed and `local`.

## [0.0.18] - 2026-11-28

### Added

- The Universe look has a **Stats** tab: your play time over a week, a month, a year or all time, a bar per day or month, the games ranked by time, and **A** on a game opens its records. In the Switch 2 look, the icon at the top left of the home opens **Play Activity**, and in the PS5 look **Play Time** on the Welcome tile draws your week and opens the same figures. `universe stats` prints them too.
  ![The Stats tab on All time: the hours, games, days and sessions, a bar per month, and the games ranked by time](https://github.com/ilyasturki/universe/releases/download/v0.0.18/stats.webp)
- Zelda 64, Banjo, Star Fox 64, Mario Kart 64 and Dinosaur Planet: Recompiled play on the N64 game's own entry, its artwork, play time and journal kept: pick the recomp under **Game settings** › **Launch** › **Runner**. **Install and play** on its first launch downloads it, and Universe places your dump where the recomp reads it, whatever its byte order, refusing one of another region or revision.
- The Universe look sounds of felt and wood, and the sounds you hear most, such as a move or a key typed, play one of a few takes in turn.
- A theme in `~/.config/universe/themes/<id>/` loads from there, with nothing to install: Settings › **Appearance** lists it, and your edits show at Big Screen's next start. It wins over an installed theme of the same id.

### Changed

- In the Switch 2 look, the focus ring has a blue side and a pink one that shimmer under a soft halo, and fades out as the cursor leaves. **News** is now **Journal**, and Journal and **Album** open at once, however many cards they hold.
  ![The Switch 2 look's home, the focused game in its two-tone focus ring](https://github.com/ilyasturki/universe/releases/download/v0.0.18/look-switch2.webp)
- Steam backgrounds come 3840 pixels wide, sharp on a 4K screen. A game with a smaller one from Steam gets the larger one the next time Universe starts.
- In the Universe look, the home's background spans the screen from side to side and from the top, as on a game's page, under lighter shading. A background candidate much taller than Steam's reads **Too tall**, comes after the others, and shows the part the home keeps.
- The PS5 look sets its text in Hind Light and SemiBold, light and bold as on the console, and Settings › **Appearance** takes a pair of your own, such as SST Light and SST Bold, as **Light font file** and **Bold font file**. Its settings rows, the focused game's name and the Welcome tagline are sized as the console sizes them.

### Fixed

- The Switch 2 look's System Settings spaces its captions as the console does, and a section's status, such as a game's screen mode beside **Display**, shrinks to fit instead of being cut off.
- The Switch 2 look's Journal and Album grids end above the hint bar's line.
- A recording shows the clip's own length, not its whole session's.
- In the Universe look, buttons held while a page loads reach it before any pressed once it opens.
- In the Universe look, the power question over first-run setup keeps the cursor when setup finishes looking at the machine.
- Settings › **Artwork**, opened again, no longer shows a pick you removed in the meantime.

### Performance

- `tools/dist`, which builds the release tarball, compiles Universe's core once for both the `universe` command and the Python module.

## [0.0.17] - 2026-11-23

### Fixed

- A Ctrl-C that ends a pre-launch step under `universe play` always calls the launch off, instead of sometimes saying the step refused the launch.
- The AUR and Fedora packages build on a busy builder such as Chaotic-AUR's: their tests leave out the ones that race processes, which Universe's own CI runs under load before each release.

## [0.0.16] - 2026-11-23

### Added

- When Big Screen can't read its settings file, **Start with default settings** saves it as `config.toml.broken-` plus the date and opens Home on the defaults, your controller setup kept. Universe Desktop has it as **Start With Default Settings**. Neither offers it for a read-only or home-manager settings file.
- While Universe is still getting a game ready, **B** on its poster calls the launch off in every look, and no play time is counted. Ctrl-C does the same during `universe play`.
- **Delete download…** sends a paused download you no longer want to the trash, from its menu in every look and from a trash button beside **Resume** in Universe Desktop's Store. A paused game still in your library doesn't offer it.
- Settings › System check also checks that the settings file and each game's file read, that every session reached its game's history, and that Universe can write to the games folder, and to the recordings folder while Video capture is on. A folder on a drive that isn't plugged in fails.
- `universe doctor` runs even when the settings file is broken, on the default settings.
- `universe ls --removed` lists the games `universe restore` can bring back.
- `universe login` asks for the code on a terminal or takes one piped in, then says what to run next.

### Changed

- First-run setup offers Epic Games and itch.io without Heroic or the itch app on the machine, fetching the tools they need, and lists Steam once the Steam app is installed. A launcher whose games can't come in says why.
- `universe` commands that ask before acting refuse without a terminal unless given `--yes`, and under `--json` every command that changes something prints one object with `ok`, `error`, `message` and `result`.
- **Update everything** skips a game that is in use, such as one running, and names it.
- GOG's **Depot platform** only changes what new installs download; a game already installed keeps checking and updating its own build.

### Fixed

- The page Big Screen shows when it can't start maps your controller with its saved button setup, even when the rest of the settings file is broken.
- In the Universe look, buttons pressed while a tab loads reach it in order, and **A** held as you leave a tab no longer opens a menu or starts a game on the next one.
- In the Universe look, a page that fails to open closes and says so.
- The Media tab says why when it can't read your media, and **A** (**Try again**) reads it again; a failure while it already shows items keeps them and says so.
- In the Switch 2 and PS5 looks, a game's data page and Storage say why they couldn't be read and offer to try again.
- The Universe look's Settings › Storage keeps the cursor on its row once **Measure again** succeeds.
- **Test connection** says when the test could not run, and a Wi-Fi join or Bluetooth pairing ends with a notice when the service stops answering.
- The Switch 2 look asks before **Quit** or **Log Out** closes a running game.
- In the PS5 look, a right click or long press on a game of the home row opens its game menu.
- In the Switch 2 look, a tap on a list still scrolling stops it and lands on the row under your finger.
- A controller that connects during a game is offered its button setup once the game has closed.
- A game no longer starts while its uninstall or update is under way, and says to try again once that ends.
- Restoring saves waits for a backup under way to end, and a backup waits for a restore. The backup after a session waits out an update or uninstall of the game, and moving its prefix or syncing its cloud saves is refused while its saves are being backed up.
- Removing a game with its prefix, or **Reset the Prefix…**, leaves alone a prefix another game reaches through a link.
- The result of **Uninstall…** or **Delete files…** on a store's page still shows after you leave the page.
- A GOG game's Linux build installs and updates instead of failing as its download starts, and its updates follow the installer GOG lists. A Linux build you installed without Universe shows its update as unknown.
- Offline, GOG and itch.io update checks say the store can't be reached.
- A GOG or Epic install that runs out of disk space stops and says the disk is full.
- Opening a game's page no longer asks again a store that went unanswered in the last 4 hours; the next check of every game does.
- An Epic game whose program is spelled in another letter case than Epic records reads as installed.
- A pre-launch step under `universe play` can ask its questions in the terminal, and a second Ctrl-C exits at once.
- `universe config set` refuses a key the settings file has no place for and names the closest one, and it names a bad value the file already holds.
- Settings save to a `config.toml` that is bind-mounted or in a folder Universe can't write to, and a failed write leaves the file whole.
- A game's settings, achievements or journal entry saved from two places at the same moment no longer fails.
- When a recording filed again can't replace its earlier clip, the session keeps the earlier clip and its length.

### Performance

- The PS5 look's control center shows its capture cards from thumbnails instead of full screenshots.

## [0.0.15] - 2026-11-12

### Added

- When Big Screen can't start, it says why and names a settings file it cannot read, in every look: fix the problem, then **A** on **Try again** carries on; **B** quits or logs out of the Universe session.
- Universe Desktop offers **Try Again** after a failed or stalled start, and **Show Settings File** opens the folder of a broken settings file. Actions that need the library wait until it is ready.
- **Bring back**, at the end of **Add a game** in every look, restores a hidden or removed game without a keyboard; a removed game brings its recordings back, except those you trashed, and the cursor stays on a remaining row.
- An uninstalled store game in Universe Desktop has **Install** on its page and **Install…** in its right-click menu; both open its store and ask before downloading.

### Changed

- Video capture records beside a game's finished recordings, avoiding a long copy after you quit.

### Fixed

- In the Universe look, button presses made while a page loads reach that page instead of being lost, and **LB** and **RB** can still switch tabs while a tab loads.
- Switching looks opens Appearance with the cursor ready in the new look, without a reset left over from the old page.
- The PS5 look's Add Game page lays out its status message without a sizing loop.
- First-run setup waits until Universe has looked at the machine before offering launchers or letting you continue; new steps no longer steal the skip question's focus, and **HOME** or **Start** no longer dismisses setup in the Switch 2 and PS5 looks.
- The question to set up a controller's buttons waits until first-run setup and any open menu or question have closed, instead of interrupting setup or being lost.
- Invalid settings changes are refused before `config.toml` is changed, and a failed write no longer leaves a partial settings file.
- A session that can't be added to its history is kept for the next start or launch without stopping Universe from opening; interrupted session cleanup resumes, and finishing a session from two windows no longer counts it twice.
- A session history cut off inside a character no longer hides its other sessions.
- A second launch is refused at once while a game is still starting, including its pre-launch steps.
- Uninstalling, purging and store updates refuse a game that is starting, running or having its saves backed up; Storage leaves its leftovers alone too, including a prefix reached through a link.
- Moving or resetting a prefix, restoring saves and changing cloud saves are refused while the game is still starting, not just while it runs.
- Restoring saves works after **Reset the Prefix…** and after Steam removes a game's prefix, before the next launch; saves it would replace are backed up first, and a failed backup stops the restore.
- An interrupted save backup no longer replaces a good backup with a partial one, and a new backup reaches disk before older ones are removed. Backups, restores and exports no longer change the same backups at the same time.
- A damaged list of save backups is reported without deleting the backups, and **Export the Backups** can still zip them; a failed export leaves no finished zip.
- In Big Screen, results and failures from **Data and saves**, a Lutris import or trashing Storage leftovers still show after you leave the page.
- The Universe look's Settings › Storage says when it is measuring; a failed measure puts the cursor on **Measure again**, which says why and tries again on **A**.
- A GOG game uninstalled and installed again downloads the whole game instead of trusting the old download's record.
- GOG stays signed in offline, and login and achievement requests that cannot reach GOG say so instead of claiming you signed out or entered a rejected code.
- An update check a store cannot answer no longer marks its games **Up to date**; an earlier answer stays, and the store is asked again at the next check. A GOG game with no build for the chosen system is no longer mistaken for a failed check.
- An Epic game whose folder or program is gone reads as not installed and can be downloaded again; a complete copy on a returning drive can be used again, but an unfinished replacement is not mistaken for a playable game.
- A Steam game whose folder or program is gone reads as not installed, and **Install** asks you to verify its files in Steam rather than pretending to download it again.
- Store failures show their own instructions in full, including Steam's missing-file advice, instead of an unhelpful error wrapper or a cut-off message.
- A reinstalled store game follows its new program location when the old copy is gone; scans keep a program you picked yourself, even when its drive is disconnected.
- The Switch 2 look's News names unwritten entries and offers the write, retry, cancel or removal each state allows; **Start** can show why an entry failed or waits, and an open article follows its entry as it changes.
- **Trash both** keeps the journal entry when its recording cannot be trashed, including in the Switch 2 and PS5 looks.
- Asking for a journal entry from a session with no recording or screenshots says there is nothing to write from.
- Filing a recording no longer exposes a partial copy or loses the original clip when its session cannot be updated, and retrying a filed recording keeps it in place.
- **B** can leave a recording or close What's new while its clip is still opening, without freezing Big Screen. In the Universe look, stepping to another recording gives it its own player and clears the last frame of the one you left.

## [0.0.14] - 2026-10-26

### Added

- Settings › Game defaults › **Game updates** lists the games with a newer release out, in every look and in Universe Desktop: **A** installs a store's update, and **I have the latest version** confirms one you installed yourself. The games Universe can't check sit behind **Y**, to confirm by hand.
- The Universe look's top tabs each have an icon, the focused game's name shows in the middle of the tab bar, and the library has 9 columns.
  ![The library under the tab bar, each tab with its icon and the focused game named in the middle](https://github.com/ilyasturki/universe/releases/download/v0.0.14/library.webp)
- HOME opens the dock over a game started from Universe Desktop in gamescope, in your look, and its **Home** brings Universe Desktop's window back.
- KytyPS5 and SharpEmu run PlayStation 5 games, each a folder with its `sce_sys/param.json`.
- A sixth picture, the **Wallpaper**, fills the launch screen at 16:9.
- A game whose art was never fetched, such as one imported by an older version, gets its art, description and screenshots the next time Universe starts, and **Fetch missing art** fills missing descriptions too.
- The Media tab has a row of toggles, Up from the top row, to show screenshots, recordings and journal entries or hide them.
- A journal entry's card in the Media tab shows its first screenshot, and the entry's page puts its screenshots above its text.
- A book pulses in every look's top bar while a journal entry is being written.
- **Test vibration** on a controller's page makes the pad buzz.
- The dock's **Game** button shows the running game's art, and the controllers card of the dock and of the PS5 control center opens Settings › Controller.
- In the Universe look, settings rows that name a game, such as search results, show its banner.

### Changed

- The Universe look's game page is slimmer: one line above the buttons gives your play time, when you last played and whether an update is out, and the store's screenshots sit right of the description, **Right** moving into them. Game settings, media and achievements open from **···**.
  ![A game page with its play time, its buttons, the description and a column of screenshots](https://github.com/ilyasturki/universe/releases/download/v0.0.14/game-page.webp)
- A game's page shows its version with **Up to date** or **Update available** only when Universe knows where the game stands; the guess from file dates and its **May be out of date** are gone.
- **Mark as current** moved off the game page to **I have the latest version** in Game updates; `universe update <game> --mark-current` still does it.
- A right click on a cover opens the game menu, and a second one closes it; in the Switch 2 and PS5 looks it acts as press and hold.
- In the Universe look, What's new opens as a window over Home or Settings, and **B** closes it.
- Each store and feature row has a switch that shows whether it is on.
- The Universe look's Appearance no longer shows the theme's affiliation line.
- Universe Desktop gives a game's saves, cloud saves, Wine prefix and storage their own **Saves and Storage** page, which **Storage** opens too.
- Universe Big Screen reads the controller through SDL3, which the installer needs on the system for your controller: SteamOS 3.8 and Bazzite have it, Ubuntu 24.04 and older don't.
- A GOG game under Wine fetches GOG Galaxy's stand-in service on its first launch instead of the packages shipping it.

### Fixed

- A game that minimized itself behind the dock or during a pause comes back when you return to it.
- Universe Big Screen no longer crashes under Qt 6.12.
- More games get their art from GOG GamesDB, past brackets, version numbers and edition names in their titles.
- A launch drops the fonts a Wine or Proton prefix registered from `/nix/store` files since deleted.
- A journal entry put off by a restart no longer shows as being written.
- The Universe look's game page keeps its place through a library refresh, and the Media tab's viewer opens on the screenshot picked.
- Runner logos show in settings search results.
- **B** closes the folder picker in the Switch 2 and PS5 looks instead of going up a folder.
- Universe Desktop's game page draws its header at once and its body in one go, with nothing shifting.

### Performance

- Covers on home, the library and search load in reading order.

## [0.0.13] - 2026-10-18

### Added

- A game's page shows its installed version and whether an update is out, in every look and in Universe Desktop: **Update** installs the store's, and **Mark as current** takes one you installed yourself.
  ![A game page showing its installed version under its play time](https://github.com/ilyasturki/universe/releases/download/v0.0.13/game-page.webp)
- The installed version comes from the game's files and is checked against Steam, titledb, Sony or GOG; `universe update` lists the games behind, `--all` every game's version, and **Installed version** in Game settings or `universe set <game> version.pin=<version>` sets it by hand.
- Recordings and journal entries can be removed from the Media tab, a recording with its journal entry or alone.
- `universe restore` brings a removed game back with its recordings.
- What's new shows a screenshot or a short clip under a release's main changes.
- A right click on a cover opens its game page.
  ![A right click on a cover in the library opening its game page](https://github.com/ilyasturki/universe/releases/download/v0.0.13/right-click-cover.avif)
- The play journal's **Model** defaults to **Latest**, Codex's newest, and its reasoning efforts come from the chosen model.

### Changed

- A game imported from Lutris counts as added by hand, and Universe Desktop lists it under **Added by hand**.

### Fixed

- The focused game's background shows again on home and on its page.
- Universe Desktop no longer crashes when it quits with a request still running.
- A removal in Universe Desktop that fails says why once its **Undo** goes, and the item comes back.
- Removing a journal entry trashes its own copy of a screenshot, and an entry imported before 0.0.4 finds its screenshots again.
- A game removed a second time archives its new recordings next to the ones already archived.

## [0.0.12] - 2026-10-11

### Breaking

- An all-games `layout = "xbox"` for Nintendo games is dropped once, the first time the core opens a config from before this release; set it per pad model in Settings › Controller's Nintendo games row instead. A game's own value stays.

### Added

- A guide at universe.ilyasturki.com/docs: install, first run, controllers, every settings section, and a reference of the CLI, the launch settings and config.toml.
- Reconnect and find controllers from the dock in every look, or with `universe controller reconnect`: a Bluetooth pad reconnects through BlueZ and gets back the player it held.
- Each pad has its own Nintendo games layout, from its print or set per model in a Nintendo games row on its card, in every look and in Universe Desktop.
- Switch 2 Pro controllers, with their glyphs and art; `universe doctor` checks each pad's hidraw access.
- A PlayStation controller setting for Proton games on GE-Proton 11-4 and later: native, as a DualShock 4 or as an Xbox pad, chosen by default from what the game's Steam page lists.
- A GOG game or an import with a Steam app id gets its Steam twin's protonfixes.
- A store's install that no library game uses can have its files deleted from the store page.
- A Proton crash report files the session as crashed.
- The Universe look's top bar has a library tab and a labelled power button, and a game's tools sit on its page and the hero.
- The startup animation streaks hairlines, brakes and opens home, each look's chime landing with it.

### Changed

- Reprise is now called the Universe look, and Wine prefixes are Windows game folders in setup and storage.
- Settings sections are grouped under Games, Extras and System headers with plainer names: Stores, Downloads, Game defaults, Emulators & Proton, Features, Appearance, Performance.
- What's new opens after an update by default, and Settings › About and the menus open it.
- A game's arguments are split as a shell splits words, not on commas: `-windowed -nolauncher` is two arguments, `'My Save'` one.
- Add to library on a store page brings in only that game, and the store page says whether each install is in your library and where it is.
- A store install found in a library game's folder is linked to that game.
- A module's hooks run only for the games its `applies` names.
- Quitting a game lands on its tile's cover, and home tiles crossfade between pictures.
- Stopping a game kills what is left 5 s after the last SIGTERM, and a crash in its shutdown leaves no core dump to wait for.
- Settings show module and store state as text, and the Universe look hints X and Y in settings, the library and media.

### Fixed

- A Nintendo pad's A and B are no longer swapped by sdl2-compat, an Xbox pad's triggers bind by their pull, and a DualShock 4's select button reads Share.
- NixOS: the game-devices udev rules apply their access, and `universe doctor` names the rules that open a pad's hidraw node.
- Long game titles wrap on home, the game page, search, headers and artwork, and the Switch 2 and PS5 looks' captions and settings rows take two lines.
- The screenshot shutter and flash come when the shot is grabbed, and a desktop grab that fails after the shutter no longer takes a later shot through gpu-screen-recorder.
- A frozen game is thawed before it is stopped, Universe's helper processes die with the one that spawned them, and a hook's stderr is read within its timeout again.
- Deleting a store install's files goes through a store that uninstalls its own games, never while the game is in the library.
- An old Lutris import of a GOG game uninstalls its whole folder, and its GOG manifest is found above the exe's folder.
- Steam's gamescope keeps the game's own scaling filter.
- A setup run again closes on B without asking to skip, and a keyboard closed after its folders leaves no hidden focus.
- Dozens of focus, menu and list fixes across the Universe, Switch 2 and PS5 looks.

### Performance

- A screenshot is taken inside gamescope with no relay.

## [0.0.11] - 2026-10-07

### Added

- Add-ons: modules, sources and themes from the universe-extensions index, installed, updated and removed from a Get more row in every look, in Universe Desktop, or with `universe extension`.
- Themes: an installed theme is a look of its own in Settings › Themes, and HOME held 5 s on the pad leaves it for a built-in one.
- Wi-Fi and Bluetooth in Settings, in every look: join a network, test the connection, pair a pad or headphones; first run asks for a network when it starts offline.
- GOG and Epic cloud saves sync around each session, and a game's data page shows them and settles a conflict.
- The on-screen keyboards mask passwords.
- Reprise's game page shows play time, last played and sessions.
- Universe Desktop: a right-click or long-press game menu, one main menu on every page, achievements split into unlocked and locked, sessions that say how each ended, and add-ons from the stores and modules pages.

### Changed

- MangoHud, the frame limit and the scaling filter changed from HOME apply to the running game alone: its next launch starts from its settings again.
- In emulators, player 1 is the pad you last pressed a button on, the one driving Universe.
- System tools such as gpu-screen-recorder install from inside the Universe session without a password prompt, through a helper and polkit policy every package ships.
- The PS5 look shows DualSense glyphs until a pad is seen, its store card has one action and the game's … menu, and its trophies open their whole text.
- The PS5 and Switch 2 lists scroll in their look's own motion, held arrows repeat, and a held scrub through a recording speeds up.
- The library grid fades its edge rows instead of cutting them.
- Reprise's and the PS5 look's themes take a sound folder, as Switch 2's do.
- A Universe Desktop window still loading after 30 s says where it stalled.

### Fixed

- Volume up unmutes, Reprise draws its own volume level, and a level past 100 % reads right.
- A GameCube-faced pad keeps its printed face in Dolphin, the GameCube pad and Wii remote follow the layout, and shoulders show only where they do something.
- Epic's save path is put back after a staged download.
- A gpu-screen-recorder KMS server missing its capability is reported with the `setcap` fix.
- Wine prefixes: kill stops the wineserver inside umu's sandbox, a prefix with a read-only folder moves across filesystems, winetricks with no verbs opens its GUI, and a tool failing at start is reported.
- An installed game outside the library offers Add to library, and a newer build than the system's reads Install beside it.
- Reprise's library follows home's order, ties A to Z.
- A Universe Desktop window opened after startup shows the library and game, and preferences and About wait for the core.
- The PS5 look: dozens of fixes to its hub, hero, control center, store menu, power menu, settings and trophy dates.
- The password prompt puts the terminal's echo back on Ctrl-C.

### Performance

- A game's data page asks ludusavi and the cloud status at once.

### Removed

- The HowLongToBeat rows: no source provides that data.

## [0.0.10] - 2026-10-04

### Breaking

- RAWG is no longer used: `keys.rawg`, `keys.rawg_file` and a game's `metadata.rawg_id` are ignored.

### Added

- A Universe session on the login screen: the launcher alone on the screen, like SteamOS's Game Mode, and Log out returns to the login screen. The AUR and Fedora packages and `install.sh` install it; on NixOS, `programs.universe.session.enable`.
- Save backups through ludusavi: after each session (`[saves] auto_backup`, `keep`), before a purge or a prefix reset, and on demand, with restore and export to a zip.
- A game's data on its page: install, Wine prefix, saves, recordings and logs with their sizes, a prefix moved under `prefixes_root` or reset, winecfg and winetricks in it.
- A storage page: free space per folder, games by size, and leftovers of removed games to trash. `universe data`, `universe storage` and `universe saves` do the same from the CLI.
- Settings › About shows the changelog in every look and in Universe Desktop; with `desktop.whats_new` on, the first start after an update opens what changed.
- A startup animation of the Universe mark with a quiet chime, then the look's home; Settings › Themes turns it off.
- HOME pressed while another app has the focus brings Universe up; `controller.home_summons = false` drops the press instead.
- A game's setting can go to every game it reaches (all games, all Dolphin games, all Proton and Wine games) from its page.
- Settings › Runners offers the system tools an enabled module needs, such as gpu-screen-recorder for recordings.
- Fedora 44 and newer: `universe` and `universe-desktop` from the `ilyasturki/universe` COPR.
- Installing Eden shows a notice and asks first; `universe component install` takes `--yes` to accept it.
- Settings › Themes says the looks are not affiliated with Nintendo or Sony.

### Changed

- Art and details need no API key: they come from the game's store, Steam, GOG GamesDB and libretro, and a scan, install or Lutris import fetches them. A SteamGridDB key adds its art to the picker, and `keys.prefer_sgdb` puts it first.
- First run happens once per machine, in either app: one row adds every game other launchers hold, then it asks where games, prefixes and save backups go, offering other launchers' folders. Universe Desktop's installs the runners your games need.
- Quick settings changed during a game (brightness, refresh rate, power limit, GPU clock, fan) are that game's and come back at its next launch; Y gives them to every game.
- While another app has the focus, the pad, held B and HOME leave it alone, and the looks pause their animations and videos.
- Settings › Runners installs, updates and switches each runner's builds, in every look and in Universe Desktop, in place of a separate components list.
- Module settings say what they do under their name, a game's page shows only the ones that apply to it, and the settings search finds them by their own keywords.
- A module or source made for another Universe version is unavailable, and `universe doctor` says which version it needs.
- The achievements pages are one compact list in every look, hidden locked achievements folded into a last row.
- The AUR and Fedora packages and `install.sh` install the controller udev rule and load uhid at boot; `install.sh` asks for sudo once.
- The GNOME Shell extension supports GNOME 45 to 51.

### Fixed

- `universe rm --purge` keeps a Wine prefix another library game shares.
- On a screen of its own, gamescope drives the display it read the mode from, and hides the idle cursor.
- A store scan counts only the games it added, not the ones it already had.
- The Proton builds card offers every Proton found as the default.
- Universe Desktop's runners page keeps its scroll and focus while builds install.
- A read-only `config.toml` is put down to Home Manager only when it links into the Nix store.
- A system where the HTTPS client cannot start gets an error instead of a crash.
- A recording frame cut off by leaving its page or quitting is extracted again, no longer left blank.

### Performance

- Emulator games are added first on a rescan, and their art fetched after.

## [0.0.9] - 2026-09-30

### Added

- `universe doctor` runs the checks a module brings through its new `check` hook. The journal's checks that Codex is signed in when it writes with Codex.

### Changed

- With Advanced hidden, a settings card still shows the advanced settings you changed on it.

### Fixed

- A journal entry that finds Codex signed out waits for `codex login` and is tried again every 15 minutes, without using up one of its tries.
- Dolphin: a port past your connected pads that was left bound to one is unplugged, so one pad no longer drives two players.
- Recording thumbnails are decoded on the strongest GPU that has a hardware decoder, not always the first render node, and in software when there is none.

## [0.0.8] - 2026-09-28

### Fixed

- The prebuilt release (`universe-x86_64-linux.tar.gz`) and the `universe-bin` AUR package, both missing from 0.0.7.

## [0.0.7] - 2026-09-28

### Breaking

- Art you picked for a game now lives in `games/<id>/media/picked/` and `paths.overrides` is gone. Picks under the old `~/.config/universe/overrides/<id>/` are no longer read: move them over by hand, or pick them again.
- The `[lutris]` config section is gone. `universe migrate` reads Lutris's own folders, and no longer copies art from a Pegasus library.
- The journal stays as entries in each game's folder: the Markdown note export, `paths.journal_root`, `universe journal --render` and the `UNIVERSE_JOURNAL_ROOT` hook variable are gone. Notes already written to `~/Documents/universe/journal` are left alone.
- InputPlumber is no longer used: the controls module sets up each emulator's pads itself. The NixOS option `programs.universe.inputplumber.enable` is removed and emulator runners lose their `inputplumber` option.
- `[proton]` ships with no entries. A Proton build that isn't found is downloaded by umu instead of failing the launch.
- The GNOME Shell extension supports GNOME 45 to 50 and hides the pointer itself: `cursor_extension` now defaults to empty, set it to another extension's uuid to keep using that one.

### Added

- A third look, PS5: home row and game hub, library, store and downloads, search, media and journal, trophies, a control center over a running game, settings and controller setup.
- Universe Desktop, a GTK app for mouse and keyboard: library, game pages, store, add games, game settings and preferences, controller setup with live pad art, artwork, media, journal and achievements. It adds a GNOME Shell search provider for your games and an "Open Big Screen" action.
- Steam, Epic (through legendary) and itch.io (through butler) stores next to GOG, several at once, a game from two stores kept as two games. Steam games run through Proton. Onboarding adopts the Steam, Epic and itch installs it finds, and uninstalling goes through the store when it removes the files.
- Achievements: a page per game and unlock banners in game, GOG's through its Galaxy service. `universe achievements --replay` shows unlocks again.
- Components: runner builds, the tools Universe needs (umu-run, gogdl, legendary, butler) and distribution packages such as gamescope and MangoHud are installed, updated, rolled back and uninstalled from settings, and offered before a launch that needs one.
- Works on KDE, Cinnamon, Sway, Hyprland, Niri and X11 besides GNOME: game windows, on-screen volume, screenshots, cursor hiding, keyboard layout and screen mode.
- Steam Deck: its controller with glyphs and pad art, a 16:10 layout, runs in Steam's Game Mode, and power limit, GPU clock and fan controls.
- Touch on the Reprise and Switch 2 looks.
- A power menu (hold B): suspend, reboot, power off.
- Each emulator gets one virtual pad per player, with its button bindings written before launch; a shoulders setting swaps bumpers and triggers, and a Wiimote setting holds the remote per game.
- A hybrid laptop's games can run on its discrete GPU.
- Screenshots and the volume level work inside gamescope.
- "Apply to all games" on a game's settings.
- Switch 2 look: keyboard sheet, launch and page transitions, per-action sounds with a folder to replace them, Wi-Fi and battery in the top bar.
- Settings mark changed values and name where each one comes from, with a reset.
- Doctor fixes are worded for your distribution.
- Packages: `universe`, `universe-bin` and `universe-git` on the AUR, each with a `universe-desktop` counterpart; a release tarball with `install.sh`; a `universe-fhs` environment and a Home Manager `desktop` option on Nix.

### Changed

- Keep-awake also holds a logind idle lock.
- The launcher falls back to the desktop when gamescope fails to start.
- MangoHud's frame limit works without uinput, and the HUD without mangoapp installed.
- Settings are found from the tab bar search; the Reprise, Switch 2 and add-a-game pages are trimmed.

### Fixed

- The UI restarts in place instead of freezing when its event loop gets stuck.
- `universe rm --purge` trashes a game's default Wine prefix too.
- Steam's copy of a real pad no longer shows as a second controller.
- Dolphin players past a game's own profile get a profile too.
- Azahar ROM folders are read from azahar-emu's config.
- Games show under Steam's Game Mode and the launcher survives its preload.
- GOG achievement icons are full size.
- Uruntime AppImages unpack, and the runner environment adds the libraries they miss.
- Switch 2 and PS5 dialogs scroll long text and elide long titles.
- AUR packages: the GOG Galaxy service stub ships, dependencies and versions pinned.

### Performance

- The PS5 home loads a game's hub ahead of the hero fade.

### Removed

- Reprise favourites.

## [0.0.6] - 2026-09-24

### Breaking

- Screenshots come from a new `screenshot` module instead of capture, and with modules opt-in nothing takes them until you turn it on with `universe module enable screenshot` or in Settings › Modules. It grabs the game's window alone by default, and its own per-game `window` and `cursor` settings replace capture's `source` and `cursor` for screenshots.
- The journal writes nothing until it has a writing model: set `provider` with `universe module set journal provider=codex` (or `openai`), or pick it on the journal's page, which takes you there when you turn the journal on. `universe doctor` says it is waiting. `model` is empty by default, so Codex uses its own default model instead of `gpt-5.6-sol`.
- `universe info --json` puts a game's merged module settings under `effective.modules`. The top-level `modules` is now the game's own `game.toml` table.

### Added

- The journal writes through any OpenAI-compatible endpoint: `provider = "openai"` with `base_url` and `api_key` or `api_key_file`.
- Journal settings for web lookups, reasoning effort, tries per session, the request timeout, the frame size and a `prompt_file` that replaces the built-in prompt.
- `universe journal <name> --write <session>` writes an entry on the spot for a session that has none or whose entry failed, and `--force` writes a written one again. The journal page lists every session, with Write the entry, Try again now and Write it again.
- Settings › Sound in both looks, the dock's Output row and `universe output` pick the audio output.
- A running game keeps the desktop awake, so a session played on the pad alone no longer blanks or suspends. `desktop.keep_awake` turns it off.
- Your keyboard layout reaches gamescope, so AZERTY and other layouts type right inside it, and the on-screen keyboards follow it. The UI needs the `xkbcommon` Python package.
- Mouse and keyboard in the Reprise look: hovering brightens, a click picks then presses, a right click is back, the wheel and a touchpad scroll, the keyboard types in text sheets, and the hints show keys once a keyboard or mouse was used last.
- A button walk sets up a pad's buttons and sticks one at a time, with a step back. It is offered the first time a pad with nothing learned connects, and Settings › Controller › Set up the buttons starts it again.
- Battery levels for 8BitDo pads and Bluetooth LE pads, and the battery badge tints the pad in use.
- The controller test screen draws each pad's own outline and shows the sticks' and triggers' readings and the last inputs.
- A store install under way heads the home row in both looks with its progress and turns into the game when it ends. On the store page an installed game's menu offers Play and Details.
- HOME during a launch raises the dock over the poster with Home and Quit, even before the game's session has started, and the dock gains a Sharpness row.
- Reprise shows a scrollbar on a journal entry, a game's details, a session log and settings cards.

### Changed

- A journal entry that fails for a passing reason (a quota, a timeout, an unmounted recording) is put off and tried again after 15 minutes, 1 hour, then 4 hours, or once the quota lifts. Entries are retried one at a time and never while a game runs, and a later try reuses the frames and the answer an earlier one got.
- The journal needs `codex` installed only when Codex is its writing model.
- Game settings show a sidebar of cards beside the picked card's rows in both looks, and module, source and runner pages are laid out the same way.
- Y shows the advanced settings on the settings pages, folded into the cards they belong to, instead of an Advanced row. X on a value set on the game or the runner resets it so it inherits again, and no longer opens the game's details.
- A value set on the game, the runner or globally is tagged THIS GAME, THIS RUNNER or GLOBAL, and a default reads plain.
- A setting on `auto` shows what it comes to here (`auto · 144`). On a game's page, the choice that clears the game's own value names the global value it falls back to.
- Environment variables and DLL overrides are one row each, and Add a variable takes the name and the value in one sheet.
- Notices queue and show one at a time, in Reprise's hint bar, the dock's status row and the Switch 2 top corner. A failure is marked red and stays longer.
- `universe doctor` and the Doctor page give each check a plain name, list the failing ones first and say how to fix each.
- Media tab cards show their kind: a screenshot whole, a recording with a play disc and its length, a journal entry by its title and opening lines.
- Recent games count a game added or installed as well as one played, and reinstalling a removed game from its store brings it back.
- In Reprise, focus rings sit a gap off the art and captions clear them, and the home rail holds the last twelve games, with the Library tile holding the rest.
- A screenshot taken with no game running uses the screenshot module's global settings, and a failed one says why.

### Fixed

- A launch and its recording go to a screen that is being drawn on, not one whose cable is in but whose monitor is off, and a recording moves off a monitor turned off mid-session.
- A recorder that fails to start says "Recording failed" on screen.
- 8BitDo Pro 3 in D-input mode: its lettered buttons, L4, R4 and back paddles map correctly, its sticks and triggers are told apart, and its right-hand A confirms.
- The text caret sits at the insertion point in both looks.
- A pad button sent as a key with no keysym no longer switches the hints to the keyboard's.
- The UI quits cleanly when its X display goes away, instead of crashing on the way out.
- The UI plays its sounds through PulseAudio, because Qt's PipeWire backend could freeze it for good.
- The Nix package's desktop entry claims gamescope's window class, so the GNOME overview shows Universe's icon for the fullscreen launcher.

## [0.0.5] - 2026-09-21

### Added

- `universe logs <name>` prints what a game's session wrote, and each game's Sessions page (Reprise: the Sessions pill on its details; Switch 2: Software Options › Play Log) lists its sessions and opens their logs. `universe doctor` warns when a reboot would drop them.
- Each session records how it ended (quit, stopped, crashed or killed), shown by `universe sessions`, both looks and the end-of-session toast.
- `launch.debug_log` keeps Proton's, Wine's and DXVK's full logs for each session of a Proton or Wine game.
- An empty home offers Set up beside Add a game, which opens the first-run setup again.
- In Reprise, X on a game's settings opens its details, and B brings the settings back on the same row.

### Changed

- Reprise's Library is no longer a tab: Home's library tile opens it, and B goes back to Home.
- The first-run setup has Back and Continue buttons.
- Reprise's tab bar search is on every tab, Settings included.
- In the game menu, Right opens an item with a chevron and Left goes back.

### Fixed

- The dock over a running game reads the controller again.
- Stopping a game no longer sends SIGTERM into the session's closing steps once the game has exited.
- On Reprise's Media tab, Guide and the menu key open the highlighted item's menu.
- Reprise's home rail lands on its first game when games arrive behind the setup dialog.
- Scrolling to a settings card's last row shows the card's bottom edge.

## [0.0.4] - 2026-09-21

### Breaking

- Modules are opt-in: with no `[modules] enabled` in `config.toml`, capture and the journal no longer run, while a list you set yourself is kept. Turn them on with `universe module enable capture` and `universe module enable journal`, or in Settings › Modules.
- Two defaults flip: MangoHud's overlay starts hidden (`launch.mangohud = true` shows it, the row is now Show MangoHud and the dock reads Shown or Hidden), and capture no longer records the microphone (`audio = "output+input"` does).
- `universe migrate` no longer rewrites an old `[launch] backend` as `runner`, and it no longer fills games it already imported with Lutris's wrapper, DLL overrides and Proton switches. Set `launch.runner` by hand on a game that still has `backend`.
- Journal entries that name a screenshot as `attachments/<name>` no longer find it in `screenshots/`, so drop the `attachments/` prefix in the entry's `images`. Shots left in `journal/attachments/` are no longer moved for you, and old entries no longer take their session times from `.migrated-sessions.jsonl`.
- The `switch2-white` and `switch2-black` look ids are gone and open Reprise. Pick Switch 2 again in Settings › Themes.
- A per-game module switch that an older `universe module set` wrote as `enabled = ["false"]` reads as on. Set it again.

### Added

- A first-run setup over the home screen finds Lutris, Steam, Heroic and your emulators' game folders, imports what Universe can launch, signs you in to your stores, and asks for your controller and the graphics upgrades your GPU takes. Settings › About › First-run setup opens it again.
- `universe rescan` adds the games in the folders your emulators list (Eden, Dolphin, Ryujinx, RPCS3, PCSX2, DuckStation, Cemu, shadPS4, Flycast), and `universe discover` lists what other launchers and those folders hold.
- A screen recording follows a monitor switch: the recorder moves to the new screen and the parts are joined into one file. Capture needs `ffmpeg`.
- `launch.proton` finds the newest build of a family (`proton-ge` is the latest `GE-Proton`) in Lutris's, Steam's and Heroic's folders, native or Flatpak.
- The DLSS, FSR 4 and XeSS upgrades take `auto`, which turns each one on where the GPU makes it a plain win. They stay off by default, and `true` and `false` still work.
- The banner art shows on the Switch 2 news cards and info pane when they have no picture, and behind a game or its launch when it has no background.

### Changed

- Adaptive sync is `auto` by default, on when the screen takes a variable refresh rate.
- Capture picks the best codec the GPU encodes by default (`codec = "auto"`).
- The Home Manager module leaves `config.toml` to Universe unless `programs.universe.settings` is set. When it is set, settings writes are refused with a message naming the option.
- With capture on, the NixOS module requires gpu-screen-recorder 6.1 or later.
- Settings cards start level with the page title, and store rows show square thumbnails.

### Fixed

- A Proton, Wine or native game finds the controller after an earlier session left InputPlumber holding it.
- Stopping an Eden game sends one SIGTERM, so Eden is no longer killed mid-shutdown, and `universe doctor` flags Eden asking before it closes.
- The launch poster holds until the game's window shows, however long that takes, and Cancel drops it, leaving the game starting behind the launcher.
- An enabled module whose programs are missing reads Unavailable in Settings › Modules, and a notice after the session says it ran nothing. `universe doctor` says `gsr-cli` comes with gpu-screen-recorder 6.1.

### Performance

- Screenshot grids show thumbnails the core makes in the background instead of decoding the full-size shots, and the Media list builds off the UI thread.
- Recording frames are extracted on the GPU, and the recordings page reads no file until a recording is opened.
- Behind a running game the launcher stops animating, and inside gamescope the library loads once at start.

### Removed

- The search row on the Reprise look's store page.

[0.0.23]: https://github.com/ilyasturki/universe/compare/v0.0.22...v0.0.23
[0.0.22]: https://github.com/ilyasturki/universe/compare/v0.0.21...v0.0.22
[0.0.21]: https://github.com/ilyasturki/universe/compare/v0.0.20...v0.0.21
[0.0.20]: https://github.com/ilyasturki/universe/compare/v0.0.19...v0.0.20
[0.0.19]: https://github.com/ilyasturki/universe/compare/v0.0.18...v0.0.19
[0.0.18]: https://github.com/ilyasturki/universe/compare/v0.0.17...v0.0.18
[0.0.17]: https://github.com/ilyasturki/universe/compare/v0.0.16...v0.0.17
[0.0.16]: https://github.com/ilyasturki/universe/compare/v0.0.15...v0.0.16
[0.0.15]: https://github.com/ilyasturki/universe/compare/v0.0.14...v0.0.15
[0.0.14]: https://github.com/ilyasturki/universe/compare/v0.0.13...v0.0.14
[0.0.13]: https://github.com/ilyasturki/universe/compare/v0.0.12...v0.0.13
[0.0.12]: https://github.com/ilyasturki/universe/compare/v0.0.11...v0.0.12
[0.0.11]: https://github.com/ilyasturki/universe/compare/v0.0.10...v0.0.11
[0.0.10]: https://github.com/ilyasturki/universe/compare/v0.0.9...v0.0.10
[0.0.9]: https://github.com/ilyasturki/universe/compare/v0.0.8...v0.0.9
[0.0.8]: https://github.com/ilyasturki/universe/compare/v0.0.7...v0.0.8
[0.0.7]: https://github.com/ilyasturki/universe/compare/v0.0.6...v0.0.7
[0.0.6]: https://github.com/ilyasturki/universe/compare/v0.0.5...v0.0.6
[0.0.5]: https://github.com/ilyasturki/universe/compare/v0.0.4...v0.0.5
[0.0.4]: https://github.com/ilyasturki/universe/compare/v0.0.3...v0.0.4
