---
title: RetroAchievements
description: List an emulator game's achievements from retroachievements.org, with the ones you unlocked.
sidebar:
  order: 5
---

RetroAchievements is a free site that gives classic games achievements. Dolphin, PCSX2, PPSSPP, DuckStation, melonDS and RetroArch report to it. This module reads your list back, so a game's **Achievements** page shows what you unlocked and when.

## Set it up

1. Make a free account on retroachievements.org, and copy your **Web API key** from its settings page.
2. Turn it on in Settings › **Features** › **RetroAchievements**.
3. Enter your **User name** and **Web API key**. Until you do, its row reads **Set it up**. **Web API key file** reads the key from a file instead.

The emulator itself unlocks achievements when you play with your account signed in there. Universe only reads them.

## What it lists

Universe finds the game on retroachievements.org from the file you launch, so it has to be the same dump the site knows. It lists every achievement with its badge, how many players earned it, and when you did. An achievement earned in hardcore mode says **Hardcore**.

The list fills after each session. On the game's **Achievements** page, **X** asks the site again. Without a connection, the list stays as it was last time.

## Consoles

Nintendo 64, SNES, Game Boy, Game Boy Color, Game Boy Advance, DS, GameCube, PlayStation, PlayStation 2 and PSP. Wii and Dreamcast games, and compressed discs (`.chd`, `.rvz`, `.cso`, `.zip`), aren't read yet: asking says why.
