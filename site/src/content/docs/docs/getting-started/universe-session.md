---
title: Universe session
description: Log in straight to Universe, like a console.
---

The Universe session is a choice on your login screen. It shows Universe full screen, with no desktop. It needs gamescope.

## Start it

The Arch and Fedora packages and the installer add it. On your login screen, pick **Universe**.

On NixOS, set `programs.universe.session.enable`. To boot straight into it:

```nix
services.displayManager.defaultSession = "universe";
services.displayManager.autoLogin.user = "alice"; # your user name
```

## Inside

- Hold **B**, then **Log out** to return to the login screen.
- There's no lock screen unless you set a PIN in **Settings** › **Security**.
- Join Wi-Fi in **Network**, pair pads in **Bluetooth**.
- Plug your first controller in by cable.
- Install gamescope, MangoHud or the recorder in **Settings** › **Emulators & Proton** › **Tools**.

Back at the login screen by itself? Log in to your desktop and open **Settings** › [System check](/docs/settings/#system-check).
