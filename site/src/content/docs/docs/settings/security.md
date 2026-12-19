---
title: Security
description: "Settings › Security sets the PIN that locks the Universe session at login, on wake and from the power menu."
sidebar:
  order: 13.5
---

Settings › **Security** sets a six-digit PIN that keeps the [Universe session](/docs/getting-started/universe-session/) locked until someone types it. It stops a guest or a child from playing or changing your settings. It doesn't protect your files from someone who can take the machine apart.

**Set PIN** asks for the PIN twice. Once it's set, the row becomes **Change PIN**, and **Remove PIN** appears. Both ask for the current PIN first.

With a PIN set, the session locks:

- when it starts, and when Universe starts again after a crash;
- before the machine goes to sleep, so waking it shows the lock screen;
- when you pick **Lock** in the power menu (hold **B**).

A game you were playing pauses under the lock screen, and stays paused under HOME once you unlock.

Type the PIN with the controller, a keyboard or the touchscreen; **B** deletes the last digit. After five wrong tries, the lock screen makes you wait before the next one, a little longer after each new mistake.

Outside the Universe session, on your desktop, nothing locks: the desktop has its own lock screen. The PIN you set there applies the next time you log in to the session.

## If you forget the PIN

Pick **Log out** on the lock screen. Your login screen asks for your account password as usual. Log in to your desktop and run `universe lock forget` in a terminal: it removes the PIN, and the session opens unlocked again.

If your machine logs you straight back in to Universe, press **Ctrl+Alt+F3** on a keyboard for a text console, log in there and run the same command.
