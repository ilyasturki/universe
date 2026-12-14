---
title: Themes
description: Install a theme others made, pick it, and get back to the Universe look.
sidebar:
  order: 7
---

A theme is a look for Universe Big Screen that someone else made. It's listed after the three built-in [looks](/docs/using/looks/) and picked the same way.

## Installing and picking one

Settings › **Appearance** › **Get more…** lists the themes in Universe's index ([Installing add-ons](/docs/add-ons/installing/)). Installing one keeps the look you have.

Then press **A** on **Theme**, in the same section, and pick the theme. It shows **Add-on** under its name, and **Can't be used** when it can't run. The switch happens at once.

## What a theme leaves to Universe

A theme draws Universe's main window. Whatever else a look has, such as the panel over a running game, comes from the Universe look unless the theme brings its own.

Over a game, **HOME** opens that panel, which is Universe's dock, and holding **HOME** brings Universe back.

## An overlay of its own

A theme that has a file named `overlay.qml` next to its `theme.qml` draws that over the game instead of the dock.

The file is a QML item with these rules:

- It's drawn when `api.home.open` is true, and it takes the controller then.
- It closes itself with `api.home.closeDock()`, and calls `api.home.dockClosed()` once it has faded out. The game gets its input back then.
- `api.home.toLauncher()` brings Universe back and `api.home.stop()` quits the game.
- It scales by its window's height over 1080.

Universe opens it when **HOME** is pressed over a game, and closes it on the next press.

## Back to the Universe look

When a theme stops working, Universe puts its own look back and says why.

If a theme loads but leaves you no way out, hold **HOME** for 5 seconds. Universe puts its own look back and starts on it next time.

## Working on a theme

Put the theme's folder in `~/.config/universe/themes/`, named after its `id`, such as `~/.config/universe/themes/my-theme/`. There's nothing to install: Settings › **Appearance** lists it the next time it opens, as **Add-on**. Big Screen loads it from there, and your edits show at its next start.

A theme in that folder wins over an installed one of the same id. Universe won't install a theme whose id that folder holds. To remove it, delete the folder.

A checkout of Universe has a small theme to start from in `examples/theme`. [Frontends](/docs/developers/frontends/#themes) explains how a theme is loaded.
