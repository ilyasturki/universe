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

A speed budget is a test named `…_within_its_budget` whose limit comes from `speed_limit(strict, loose)`. `UNIVERSE_TEST_WAIT_SCALE` stretches the UI suite's wall-clock waits on a loaded machine, never a budget. One too slow for pre-push is also `@pytest.mark.speed`, which only `just speed` runs.

A test racing processes (a signal, a terminal, a pause shim) starts with `races_processes(why)`, one whose verdict is a time measured to the moment with `timed_to_the_moment(why)`: a packager's check() skips both. A shell stand-in that a signal must end execs into what waits, or leaves the reaping to `timeout`: bash ignores a Ctrl-C when the command it waits on exits normally, and its `wait` can spin on a trapped TERM. A test listed as RERUN passed only on its second run: an unstable test to fix.

A pad change is checked against the recorded pads in tests/pads: `just test-pads` on this desktop, `just test vm` through the real kernel drivers; `universe controller dump --walk --json` records a new one.

Every screen is held to the layout check (off-screen, overflow, occlusion, overshoot): `just test` at one window size, `just test layout` at all six. A finding passes only through ui/tests/layout_allowlist/<look>.toml, with its reason. docs/looks.md has what a look is made of and how one is added.

A test of a transition (a page, a menu or a list swapped) traces it frame by frame with `FocusTrace` (ui/tests/looks).

The full check is `just verify`, which the pre-push hook runs. To see a UI change, follow the run-ui skill. `just crawl` takes 40 to 90 minutes and runs once on main before a release (.claude/release.md), not on each change; `just crawl-report` shows every screen before and after one.

## Docs

A user-facing change updates its guide page (site/src/content/docs) in the same commit, and its take in site/media (takes.toml, takes/<look>.toml) when the screen changed. site/README.md has how pages are written and what the site's build checks.
