---
title: RetroAchievements
description: List an emulator game's achievements from retroachievements.org, with the ones you unlocked.
sidebar:
  order: 5
---

RetroAchievements is a free site that gives classic games achievements. Dolphin, PCSX2, PPSSPP, DuckStation, melonDS and RetroArch report to it. This module reads your list back, so a game's **Achievements** page shows what you unlocked and when.

## Set it up

1. Make a free account on retroachievements.org. Open its **Settings** page, at retroachievements.org/settings, and copy your **Web API key** from the **Keys** section.
2. In Universe, open Settings › **Features**, focus **RetroAchievements** and press **A** to open its page.
3. Enter your **User name** and the **Web API key**: they are on the page while the module is off. Then turn on **Enabled**. If you turn it on first, its row reads **Set it up** until both are entered.

**Web API key file**, one of the advanced rows (**Y** shows them), reads the key from a file when **Web API key** is empty. Settings › [System check](/docs/settings/system-check/) checks the account once both are entered.

The emulator itself unlocks achievements when you play with your account signed in there. Universe only reads them.

## What it lists

Universe finds the game on retroachievements.org from the file you launch, so it has to be the same dump the site knows. It lists every achievement with its badge, how many players earned it, and when you did. An achievement earned in hardcore mode says **Hardcore**.

The list fills after each session. On the game's **Achievements** page, **X** asks the site again. Without a connection, the list stays as it was last time.

## Consoles

Nintendo 64, SNES, Game Boy, Game Boy Color, Game Boy Advance, DS, GameCube, PlayStation, PlayStation 2 and PSP. Wii and Dreamcast games, and compressed discs (`.chd`, `.rvz`, `.cso`, `.zip`), aren't read yet: asking says why.
