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

## What a theme can't do

A theme draws Universe's main window and nothing else. It has no dock over a running game: holding **HOME** brings Universe back instead.

## Back to the Universe look

When a theme stops working, Universe puts its own look back and says why.

If a theme loads but leaves you no way out, hold **HOME** for 5 seconds. Universe puts its own look back and starts on it next time.

## Working on a theme

Put the theme's folder in `~/.config/universe/themes/`, named after its `id`, such as `~/.config/universe/themes/my-theme/`. There's nothing to install: Settings › **Appearance** lists it the next time it opens, as **Add-on**. Big Screen loads it from there, and your edits show at its next start.

A theme in that folder wins over an installed one of the same id. Universe won't install a theme whose id that folder holds. To remove it, delete the folder.

A checkout of Universe has a small theme to start from in `examples/theme`. [Frontends](/docs/developers/frontends/#themes) explains how a theme is loaded.
