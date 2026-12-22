---
title: Saves
description: Back up saves after every session, restore them, and sync with GOG or Epic.
---

Universe backs up a game's saves after each session and keeps the last five.
Turn this off with **Back up after playing** in Settings › [Game defaults](/docs/settings/#game-defaults).

## Back up and restore

Press **Start** on a game, then **Manage** › **Data and saves**.

- **Back Up Now** makes a backup.
- **Restore the Latest Backup** backs up the current saves first.
- Press **A** on an older backup to restore it.
- **Export the Backups** zips them into your home folder.

Close the game before restoring.
After **Reset the Prefix…**, restore before the next launch.

## When saves aren't backed up

- If Universe can't find the saves, **Data and saves** says why.
- If the save database uses another title, run `universe set hollow-knight saves.name="Hollow Knight"`.
- Shared folders, shown as **Every game's**, aren't backed up. Eden, Ryujinx and PCSX2 use one.
- If a backup list can't be read, move the folder it names out of the backups.

## Cloud saves

GOG and Epic sync Windows games only. Cloud saves are off by default.

- Turn them on per store in Settings › [Stores](/docs/settings/#stores), or in a game's **Game settings**.
- Saves download before each session and upload after.
- If both sides changed, pick **Keep the Saves on This Device** or **Keep the Cloud's Saves**.
- Keeping the cloud's saves backs up yours first.
- Universe doesn't sync [Steam Cloud](/docs/library/stores/#steam).
