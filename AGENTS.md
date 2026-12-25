# Universe

The app is written by agents and its owner does not read the code: the tests are how behaviour is pinned, so a change is done when a test shows it working.

Give `nix develop` and `nix build` the flake as `.`, never `path:.`, which copies the whole folder, build output included, into the store; `git add` a new file first, since `.` only sees tracked ones.

## Testing

A test drives the app through a real **seam**:

- the CLI on a temp profile;
- the in-process core on a sealed profile (`paths::test_env()`, the Look driver on `universe_core.Core()`);
- the UI driven by keys (ui/tests/looks);
- a module hook or source run as a real process against shim binaries;
- private D-Bus, PipeWire or NetworkManager services (crates/universe/src/testbus, dbusmock).

A test stays isolated only when it pins an external format, protocol or device fact, a pure algorithm with many edge cases, or a contract across files. Use the app's own modules for real: fake only what lies outside the app (stores, systemd, compositors, devices).

Assert ids, action keys and rules. Copy, card order and layout change freely, so tests leave them alone. Golden files are for files another program reads (emulator configs), never for UI copy.

One test per new behaviour, at the highest seam that reaches it. Extend an existing test before adding one.

A test over 2 s fails unless marked `@pytest.mark.slow`. A Qt warning, or an exception escaping a slot, fails the test.

A speed budget is a test named `…_within_its_budget` whose limit comes from `speed_limit(strict, loose)` (conftest.py; `speed_limit` in crates/universe/tests/cli.rs): strict at the default 2 s budget, loose wherever `UNIVERSE_TEST_BUDGET_S` is raised or 0. `UNIVERSE_TEST_WAIT_SCALE` (default 1; `just test` passes it through) stretches every wall-clock wait of the UI suite (`until`, `settle`, the deadlines of ui/tests) on a loaded machine, never a budget. One too slow for pre-push is also `@pytest.mark.speed`, which `just test` leaves out; `just speed` runs every budget, `just frame-gaps` the quit landing's on the GPU. The release tarball is installed and started on four distros by `just release-smoke` (release.yml's smoke job before upload).

A test racing processes (a signal, a terminal, a pause shim) starts with `races_processes(why)`, one whose verdict is a time measured to the moment with `timed_to_the_moment(why)`: a packager's check() (`UNIVERSE_TEST_PACKAGER`) skips both, and `tools/race-check` replays the first under load in CI before a release. A shell stand-in that a signal must end execs into what waits, or leaves the reaping to `timeout`: bash ignores a Ctrl-C when the command it waits on exits normally, and its `wait` can spin on a trapped TERM. `just test` and the flake's pytest-ui check rerun a failed Python test once; `just test` prints each one that passed only on its rerun as RERUN, CI's run summary names it, an unstable test to fix.

A pad change is checked against the recorded pads in tests/pads: `just test-pads` replays each as a uinput pad on this desktop, `just test vm` through the real kernel drivers in a VM; `universe controller dump --walk --json` records a new one.

A screen is held to the layout check (ui/tests/layout.py: off-screen, text overflow, occlusion, text over text, overshoot) by `ui/tests/test_layout.py`, over every page, Settings section and overlay each look has, at six window sizes: `just test` and each push's CI hold each screen at the first, `just test layout` and `just check` (so `just bump`, before a release) at all six; a finding passes only through ui/tests/layout_allowlist/<look>.toml, where a look's own brief deletes its entries. The colour modes come from the look's row in ui/universe_ui/themes.py. docs/looks.md has what a look is made of and how one is added. `just layout-findings` writes every finding per look, with shots; `just crawl` reports them per state, at `UNIVERSE_CRAWL_SIZE=WxH`.

A test of a transition (a page, a menu or a list swapped) traces it frame by frame with `FocusTrace` (ui/tests/looks).

The full check is `just verify` (lint and every suite; the pre-push hook runs it). To see a UI change, follow the run-ui skill (.claude/skills/run-ui/SKILL.md). `just crawl` walks every screen of each look by its keys and fails on lost focus, dead ends and pages no key reaches, in 40 to 90 minutes: it runs once on main before a release (.claude/release.md), not on each change; `just crawl-report` shows every screen before and after a change. Neither is part of `just verify`.

## Docs

A user-facing change updates its guide page (site/src/content/docs) in the same commit, and its take in site/media (takes.toml, takes/<look>.toml) when the screen changed. site/README.md has how pages are written and what the site's build checks.
