# The Steam Big Picture look

The Steam Deck's gaming mode on the same host; how looks load and switch is `docs/frontends.md` ›
Themes. Everything is authored at 1080p and scaled by the window height through `Theme.dp()`. The
sizes, curves and durations in `core/Theme.qml` are measured from the Steam client's Big Picture CSS
and footage of the Deck; nothing of Valve's is copied in. The face is Figtree (OFL,
`assets/fonts/`). `python assets/sounds/generate.py` rebuilds the bundled effects without
recordings.

## The screens

- **Home** (`pages/HomePage.qml`): the recent games in a row, the first one wide, then What's New,
  captures, achievements and recently added below. An install under way heads the row.
- **Main menu** (`ui/MainMenu.qml`) from the left and **quick access** (`ui/QuickAccess.qml`) from
  the right, anywhere; over a running game they are the overlay (`ui/QuickSettings.qml`).
- **Game page** (`pages/GamePage.qml`): the hero, Play, then the game's activity and facts.
- **Library**, **Media**, **Journal**, **Install** and **Downloads**, **Stats**
  (`pages/UserPage.qml`, in the achievements page's language), **Settings** and the per-game pages.
