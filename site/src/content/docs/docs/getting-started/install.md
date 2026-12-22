---
title: Install
description: Install, update or remove Universe.
---

You need x86_64 Linux with systemd 250 or newer. Ubuntu 22.04 is too old. Install **gamescope**, which runs each game in its own screen. It gives you the dock, a menu over a running game, and the [Universe session](/docs/getting-started/universe-session/). Fedora and NixOS bring it.

You get two apps on one library. **Universe Big Screen** is for a controller. **Universe Desktop** is for mouse and keyboard.

## Arch Linux

```sh
paru -S universe universe-desktop
```

- Add `-bin` to a name for the prebuilt package, or `-git` for `main`.
- Optional: gamescope, MangoHud, gpu-screen-recorder, `game-devices-udev`.

## Fedora

Fedora 44 and newer:

```sh
sudo dnf copr enable ilyasturki/universe
sudo dnf install universe universe-desktop
```

## SteamOS, Bazzite and others

```sh
curl -fsSL https://github.com/ilyasturki/universe/releases/latest/download/install.sh | sh
```

- Installs in `~/.local`. It asks for your password once.
- Needs Python 3.11 to 3.15 and SDL3. Ubuntu 24.04 and older lack SDL3.
- Voice questions also need `pw-record`, `pw-dump` and `libgomp`.
- If a library is missing, the installer names the package. Install it and run again.
- On a Steam Deck, [set a password first](/docs/getting-started/steam-deck/#installing-on-steamos).
- From a git checkout, run `./install.sh` (needs cargo).

## Nix

```nix
# flake.nix
inputs.universe.url = "github:ilyasturki/universe";

# NixOS configuration
imports = [ inputs.universe.nixosModules.default ];
programs.universe.enable = true;
programs.universe.session.enable = true; # optional: the Universe login session

# Home Manager configuration
imports = [ inputs.universe.homeModules.default ];
programs.universe.enable = true;
```

Settings written in `programs.universe.settings` can't be changed in the app. All [Nix options](https://github.com/ilyasturki/universe/blob/main/docs/reference.md#nix-options).

## After installing

On GNOME with the Arch or Fedora package, run this once. Then log out and back in.

```sh
universe setup
```

Open **Universe Big Screen** from your app menu. The [first run](/docs/getting-started/first-run/) finds your games.

## Update

Universe doesn't update itself. Your library and settings stay.

| Installed with | Update with |
| --- | --- |
| Arch | `paru -Syu` (add `--devel` for `-git`) |
| Fedora | `sudo dnf upgrade` |
| Installer | Run the installer again |
| Nix | `nix flake update universe`, then rebuild |

Proton, emulators and tools that Universe installed update by themselves. After an update, **What's new** shows the changes.

## Uninstall

```sh
sudo pacman -Rs universe universe-desktop        # Arch
sudo dnf remove universe universe-desktop        # Fedora
curl -fsSL https://github.com/ilyasturki/universe/releases/latest/download/install.sh | sh -s -- --uninstall
```

- On Nix, remove the Universe lines from your flake and configuration, then rebuild.
- If Steam was open, remove it there: **Manage** › **Remove non-Steam game from your library**.
- On GNOME, `gnome-extensions uninstall universe@ilyasturki.github.io` removes the extension.

Your data stays:

| Folder | Holds |
| --- | --- |
| `~/.config/universe` | Settings |
| `~/.local/share/universe` | Library, play time, save backups, sign-ins, Wine prefixes (the folders Windows games run in) |
| `~/.local/state/universe`, `~/.cache/universe` | Logs and caches |
| `~/Games`, `~/Videos/universe` | Games and recordings, unless you moved them |

:::caution
Deleting `~/.local/share/universe` erases play time, save backups and saves kept in Wine prefixes.
:::

Before deleting `~/Games`, check no other launcher uses it.
