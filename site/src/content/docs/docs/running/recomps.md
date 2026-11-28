---
title: Recomps
description: Play an N64 game as a native PC program through its recomp, on the game's own entry.
sidebar:
  order: 7
---

A recomp is one console game rebuilt into a Linux program. It plays your own dump of the game, with no emulator in between. Universe runs five, all built on N64Recomp:

| Game | Recomp | The dump it plays |
| --- | --- | --- |
| The Legend of Zelda: Majora's Mask | Zelda 64: Recompiled | USA |
| Banjo-Kazooie | Banjo: Recompiled | USA |
| Star Fox 64 | Starfox 64: Recompiled | USA, Rev 1 |
| Mario Kart 64 | MarioKart 64: Recompiled | USA |
| Dinosaur Planet | Dinosaur Planet: Recompiled | the prototype |

## Playing a game through its recomp

Add the ROM to your library first ([Add a game](/docs/library/add-a-game/)). Then pick the recomp as the **Runner** in the **Launch** card of the game's **Game settings**. It shows there only on a ROM of its own game. The game keeps its artwork, play time and journal, and picking Mupen64Plus again takes it back to the emulator.

The first launch offers **Install and play**, which downloads the recomp. Universe keeps it up to date like an emulator ([Builds](/docs/running/runners/#builds)).

Before each launch, Universe hands the recomp your ROM the way it reads it, whatever its byte order, so the recomp never asks for it. Dinosaur Planet: Recompiled opens straight on the game. The others open on their own menu, where **Start** begins it.

## When a launch is refused

- **Another version.** A recomp plays the one dump in the table. Another region or revision is refused, and the message says which one it takes.
- **A file in the way.** The recomp's folder already holds a ROM file Universe didn't put there. Universe never replaces it: the message names it, so you can move it away and play again.

## Saves and quitting

The recomp writes its saves as you play, and Universe backs them up after each session like any game's ([Saves](/docs/library/saves/)). Saves from the emulator don't carry over.

Quitting from the dock ends the recomp. Its own quit question may show for a moment first; what the game saved stays saved.
