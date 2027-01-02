Give `nix develop`, `nix build` and `--inputs-from` the flake as `.`, never `path:.`, which copies the whole folder, build output included, into the store; `git add` a new file first, since `.` only sees tracked ones.

A test drives the app through a real seam (the CLI on a temp profile, the in-process core, the UI by its keys, a hook as a real process) and fakes only what lies outside the app. It asserts ids, action keys and rules, never copy, card order or layout, which change freely.

`just crawl` takes 40 to 90 minutes: once on main before a release, not on each change.
