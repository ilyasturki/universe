---
title: Play journal
description: After each session, a model writes a journal entry from its recording and your screenshots.
sidebar:
  order: 4
---

After each session, the Play journal has a model write an entry about it, from the session's recording when [Video capture](/docs/add-ons/video-capture/) is on, and from the screenshots you took. A session with neither gets no entry, and asking for one says so. Entries show in the [Media](/docs/using/media/#the-journal) tab and on the game's Journal page.

## Set it up

Turn it on in Settings › **Features** › **Play journal**, then pick a **Writing model**. Until you do, its row reads **Set it up**.

- **Codex** runs the `codex` command, which has to be installed and signed in (`codex login` in a terminal). Its **Model**, **Latest** by default, follows Codex's newest model. The other commands work the same way: each has to be installed and signed in, and **Latest** leaves the choice of model to them. Universe runs them as they are installed and never reads their sign-in.
- **Claude** runs the `claude` command with your Claude subscription (`claude auth login` in a terminal). It reads the pictures.
- **Google AI (Antigravity)** runs the `agy` command, which serves Google AI Pro and Ultra now that Gemini CLI no longer does (`agy login`). It reads the text only.
- **Grok** runs the `grok` command with SuperGrok or X Premium+ (`grok login`). It reads the text only.
- **GitHub Copilot** runs the `copilot` command with your Copilot plan (`copilot login`). It reads the pictures.
- **Mistral Vibe** runs the `vibe` command (`vibe --setup`). It reads the text only.
- **OpenAI-compatible API** sends the request to the **API endpoint** with your **API key**. Pick its **Model** by name, one that reads images: **Latest** works with the commands above only.
- **Ollama (on this computer)** sends the request to Ollama, which listens at `http://localhost:11434/v1` and needs no key. Pick its **Model** by name, one that reads images. If Ollama runs elsewhere, change **Ollama address** in the advanced rows.
- **Stub (no model)** writes a placeholder entry, to check that the rest works.

The journal also needs ffmpeg.

## What the model gets

The session's pictures, the game's title, when you played and for how long, the previous entry, and what the journal remembers of the game so far, such as its characters and places. With **Let the model look the game up on the web** on, the model is also asked to search the web for the game. A provider that reads the text only gets none of the pictures, so its entries have no gallery.

## Settings

**Entry language**, on Auto, writes in the game's on-screen language. **Write a journal entry after each session** turns the journal off for one game, in its **Game settings**. **Y** shows the advanced rows, such as how hard the model thinks and how long a try may take.

Universe's checks (`universe doctor`, Settings › Modules) tell whether Codex, Claude and Antigravity are signed in without asking them anything. Grok, Copilot and Vibe have no such command, so their check is skipped: a request spends part of a metered plan each time. Turn on **Test the sign-in with a request** in the advanced rows to have the checks send one.

## While it writes

A book pulses in the top bar while an entry is being written, and a notice tells you once it is written or has failed. Quitting Universe leaves it writing. Turning the computer off or restarting it puts the entry off, and it is written once Universe is open again.

## Retries

An entry that fails on a quota, a sign-out or a timeout is tried again later, never while a game runs. One that can't succeed, as with no API key or an unknown model, fails at once.

On the game's Journal page, **Start** on a session offers **Write the entry**, **Try again now** or **Write it again**, which replaces a written one.
