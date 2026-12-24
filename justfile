# Every recipe runs inside `nix develop` against .dev/; UNIVERSE_DEV names another profile (`UNIVERSE_DEV=.dev-empty just ui`).

dev := justfile_directory() / env("UNIVERSE_DEV", ".dev")
export UNIVERSE_DATA_HOME := dev / "data"
export UNIVERSE_CONFIG_HOME := dev / "config"
export UNIVERSE_STATE_HOME := dev / "state"
export UNIVERSE_CACHE_HOME := dev / "cache"
export UNIVERSE_MODULES_PATH := justfile_directory() / "modules"
export UNIVERSE_SOURCES_PATH := justfile_directory() / "sources"
export UNIVERSE_BIN := justfile_directory() / "target/debug/universe"
export RUST_LOG := env("RUST_LOG", "info")
export VIRTUAL_ENV := justfile_directory() / ".venv"

nix := "nix develop --quiet --command"
python := VIRTUAL_ENV / "bin/python"
ui_bin := VIRTUAL_ENV / "bin/universe-ui"

# First run: build, create .dev/ with a ready config.toml, wire the git hooks, run doctor
setup: build env
    @git config core.hooksPath .githooks
    @{{ nix }} target/debug/universe doctor

# Build the CLI (debug)
build:
    @{{ nix }} cargo build

# .venv on the dev shell's Python: the core extension via maturin, universe_ui editable; a no-op while nothing it builds from is newer than the last install
develop:
    #!/usr/bin/env -S nix develop --quiet --command bash
    set -euo pipefail
    home="$(dirname "$(command -v python3)")"
    if ! grep -qxF "home = $home" "$VIRTUAL_ENV/pyvenv.cfg" 2>/dev/null; then
        rm -rf "$VIRTUAL_ENV"
        python3 -m venv --system-site-packages "$VIRTUAL_ENV"
    fi
    stamp="$VIRTUAL_ENV/.develop-stamp"
    if [ -e "$stamp" ] && [ -z "$(find crates Cargo.toml Cargo.lock ui/pyproject.toml flake.lock -name __pycache__ -prune -o -type f -newer "$stamp" -print -quit)" ]; then
        exit 0
    fi
    env -u RUST_LOG maturin develop --quiet -m crates/universe-py/Cargo.toml
    "$VIRTUAL_ENV/bin/pip" install --quiet --no-index --no-build-isolation --no-deps -e ui
    touch "$stamp"

# The CLI against .dev/: just cli migrate --apply, just cli scan gog, just cli play <game>…
cli *args: build env
    @{{ nix }} target/debug/universe {{ args }}

# Host UI on the in-process core; flags pass through (--windowed, --no-gamepad, --keys "…")
ui *args: build develop env
    @{{ nix }} {{ ui_bin }} {{ args }}

# Host UI on a fixture library, no core — for UI work
ui-fake *args: develop
    @{{ nix }} {{ ui_bin }} --fake {{ args }}

# The UI offscreen and silent: no window, no focus change, no audio. Keys run then it quits; every `Shot:` lands under DIR. just ui-shot DIR [keys…] (UNIVERSE_UI_ARGS="--fake --theme switch2" replaces the default --fake --no-gamepad; UNIVERSE_UI_SIZE=1280x800 the 1920x1080 window)
ui-shot dir *keys: build develop env
    #!/usr/bin/env -S nix develop --quiet --command bash
    set -euo pipefail
    mkdir -p "{{ dir }}"
    keys="{{ keys }}"
    script="Wait"
    gaps=1
    for k in $keys; do
        case "$k" in
            Shot:/*|Shot:) script="$script $k" ;;
            Shot:*) script="$script Shot:{{ dir }}/${k#Shot:}" ;;
            Wait:[0-9]*) script="$script $k"; gaps=$((gaps + ${k#Wait:} - 1)) ;;
            *) script="$script $k" ;;
        esac
        gaps=$((gaps + 1))
    done
    [[ "$script" == *Shot:* ]] || { script="$script Shot:{{ dir }}/shot.png"; gaps=$((gaps + 1)); }
    gap=${UNIVERSE_UI_GAP:-120}
    export QT_QPA_PLATFORM=offscreen PIPEWIRE_REMOTE=/nonexistent
    "{{ ui_bin }}" ${UNIVERSE_UI_ARGS---fake --no-gamepad} --size "${UNIVERSE_UI_SIZE:-1920x1080}" --key-gap "$gap" --keys "$script" --quit-after $((1200 + gap * (gaps + 8)))

# .dev-showcase from this profile's games: games sold DRM-free with full artwork only (--emulated keeps every game), for shots and recordings (UNIVERSE_DEV=.dev-showcase just ui-record …)
showcase *args: build env
    @{{ nix }} tools/showcase-profile "{{ dev }}" "{{ justfile_directory() }}/.dev-showcase" {{ args }}

# The UI recorded to OUT (H.264, 60 fps) in a headless sway on the GPU: no window, nothing on the speakers (UNIVERSE_RECORD_AUDIO=1 puts its sound in OUT). just ui-record OUT.mp4 [keys…] (UNIVERSE_UI_ARGS, UNIVERSE_UI_SIZE and UNIVERSE_UI_GAP as for ui-shot; `tools/ui-record --help`)
ui-record out *keys: build develop env
    @{{ nix }} tools/ui-record "{{ out }}" {{ keys }}

# The docs' screenshots and clips, site/media's (takes.toml, takes/<look>.toml): UNIVERSE_DEV=.dev-showcase just docs-media record [name…] films them on the GPU (its gamescope clips launch the sample game), then check [--strict X.Y.Z], publish X.Y.Z onto the site-media branch, fetch [ref]; dry-run plays the fake takes offscreen (`tools/docs-media --help`)
docs-media *args: build develop env
    @{{ nix }} tools/docs-media {{ args }}

# The videos posted outside the repo, tools/promo.toml's: UNIVERSE_DEV=.dev-showcase just promo record [take…] films them with their sound (its gamescope take launches Dead Cells), then cut [video…] into target/promo/NAME.mp4; check (`tools/promo --help`)
promo *args: build develop env
    @{{ nix }} tools/promo {{ args }}

# The README's clips: just readme-video [DIR] writes DIR/home.avif and home-over-game.avif (docs/images by default) from the home and home-over-game takes `just docs-media record` cut
readme-video *args: develop
    @{{ nix }} tools/readme-video {{ args }}

# The GTK desktop app on the core, against .dev/
desktop *args: build env
    @{{ nix }} target/debug/universe-desktop {{ args }}

# The desktop app in a headless compositor, nothing on screen: the steps run, then it quits. just desktop-shot DIR [steps…]: size:WxH wait:MS action:win.sort::a-z button:ACTION has:ACTION view:NAME dialog:RESPONSE answer:RESPONSE lacks:ACTION gone:ACTION toast:close said:FILE copy:FROM:TO feed:FROM:TO move:FROM:TO shot:NAME.png, each shot under DIR (default: one shot once loaded)
[positional-arguments]
desktop-shot dir *steps: build env
    #!/usr/bin/env -S nix develop --quiet --command bash
    set -euo pipefail
    mkdir -p "{{ dir }}"
    script=""
    shift
    for step in "$@"; do
        case "$step" in
            shot:/*) script="$script $step" ;;
            shot:*) script="$script shot:{{ dir }}/${step#shot:}" ;;
            *) script="$script $step" ;;
        esac
    done
    [[ "$script" == *shot:* ]] || script="$script wait:1500 shot:{{ dir }}/shot.png"
    socket="universe-shot-$$"
    weston --backend=headless --no-config --idle-time=0 --socket="$socket" --width=1920 --height=1200 2>"{{ dir }}/weston.log" &
    compositor=$!
    trap 'kill $compositor 2>/dev/null' EXIT
    for _ in $(seq 50); do [ -S "$XDG_RUNTIME_DIR/$socket" ] && break; sleep 0.1; done
    # A shot draws the window's render node, which an offloaded video (a subsurface) is not part of.
    WAYLAND_DISPLAY="$socket" GDK_BACKEND=wayland GDK_DISABLE=offload,dmabuf UNIVERSE_DESKTOP_SCRIPT="$script" target/debug/universe-desktop

# Follow the units of games, hooks and session ends
logs:
    journalctl --user -f -u 'universe-*'

# The website in site/: just site [build|dev|preview]; its screenshots and clips from `just docs-media fetch` (placeholders without them, an error under DOCS_STRICT=1)
site *args="build":
    #!/usr/bin/env -S nix develop --quiet --command bash
    set -euo pipefail
    cd "{{ justfile_directory() }}/site"
    bun install --frozen-lockfile --silent
    exec bun --bun run {{ args }}

# Every screen of each look walked by its keys on the fake core, offscreen under a frozen clock; fails on a finding (lost focus, a dead end, B that never gets home, a page no key reaches, cut-off text, a warning). Graph, findings and a shot per screen under DIR (default .crawl/<commit>). Not part of verify
crawl dir="": develop
    #!/usr/bin/env -S nix develop --quiet --command bash
    set -euo pipefail
    cd "{{ justfile_directory() }}"
    out="{{ dir }}"
    [ -n "$out" ] || out=".crawl/$(git rev-parse --short HEAD)$(git diff --quiet HEAD -- ui || echo -dirty)"
    tools/crawl "$out"

# One run of the layout check over every screen, size and mode of each look: DIR/<look>.md lists the findings (counts by kind, then each with its screen, sizes, items and a shot in DIR/shots). Not part of verify
layout-findings dir=".layout-findings": develop
    #!/usr/bin/env -S nix develop --quiet --command bash
    set -euo pipefail
    cd "{{ justfile_directory() }}"
    raw="$(mktemp -d)"
    trap 'rm -rf "$raw"' EXIT
    workers=$(( $(nproc) / 3 )); workers=$(( workers < 1 ? 1 : workers > 8 ? 8 : workers ))
    status=0
    UNIVERSE_LAYOUT_OUT="$raw" tools/reap "{{ python }}" -m pytest -q -n "$workers" -p no:cacheprovider ui/tests/test_layout.py || status=$?
    "{{ python }}" ui/tests/layout_report.py "$raw" "{{ dir }}"
    exit "$status"

# The screens before and after this checkout: a crawl of main and one of this checkout (a finished `just crawl` of a clean commit is taken as is), then .crawl/<commit>/report.html, the screens that changed first. A report: it never fails on a change
crawl-report: develop
    #!/usr/bin/env -S nix develop --quiet --command bash
    set -euo pipefail
    cd "{{ justfile_directory() }}"
    base="$(git rev-parse --short main)"
    before=".crawl/main-$base"
    if [ ! -e "$before/done" ]; then
        tree="$(mktemp -d)"
        trap 'rm -rf "$tree"' EXIT
        git archive main | tar -x -C "$tree"
        tools/crawl "$before" "$tree" || true
    fi
    after=".crawl/$(git rev-parse --short HEAD)"
    if ! git diff --quiet HEAD -- ui; then
        after="$after-dirty"
        rm -f "$after/done"
    fi
    [ -e "$after/done" ] || tools/crawl "$after" || true
    tools/crawl-report "$before" "$after"

# Every suite, or the ones named: rust, python, or one of python's ui, modules, sources, bindings; layout is the layout check at all six sizes (`just check`'s, python runs the first); a failed Python test runs once more, and passing then it is listed as RERUN, an unstable test to fix; desktop runs the GTK app in a headless weston; vm (never by default, KVM) boots a NixOS VM whose kernel drivers read every recorded pad of tests/pads
test *suites: build develop env
    #!/usr/bin/env -S nix develop --quiet --command bash
    set -euo pipefail
    cd "{{ justfile_directory() }}"
    suites="{{ suites }}"
    [ -n "$suites" ] || suites="rust python desktop"
    # A third of the cores, at most 8: more workers wait on each other and push tests past their 2 s.
    workers=$(( $(nproc) / 3 )); workers=$(( workers < 1 ? 1 : workers > 8 ? 8 : workers ))
    for suite in $suites; do
        case "$suite" in
            rust) cargo test ;;
            python) tools/reap "{{ python }}" -m pytest -q -n "$workers" -m "not speed and not layout_matrix" --reruns 1 -rR ;;
            bindings) tools/reap "{{ python }}" -m pytest -q crates/universe-py/tests ;;
            ui|modules|extension|sources) tools/reap "{{ python }}" -m pytest -q -n "$workers" -m "not speed and not layout_matrix" --reruns 1 -rR "$suite" ;;
            layout) tools/reap "{{ python }}" -m pytest -q -n "$workers" --reruns 1 -rR ui/tests/test_layout.py ;;
            desktop) tools/desktop-test ;;
            vm) nix build .#vmChecks.x86_64-linux.pads --no-link -L ;;
            *) echo "test: unknown suite '$suite' (rust, python, ui, modules, extension, sources, bindings, layout, desktop, vm)" >&2; exit 2 ;;
        esac
    done

# Format every tree (rust python qml js nix), the ones named, or `--files a.rs b.py`; `--check` only reports
fmt *args:
    @{{ nix }} tools/fmt {{ args }}

# Every linter (rust python fmt js shell actions) or the sections named; what CI runs
lint *args:
    @{{ nix }} tools/lint {{ args }}

# Every local gate, lint then every suite: what the pre-push hook runs (`just check` is the sandboxed version)
verify: lint test

# Universe in one real desktop's VM (a file of nix/desktops), its screenshots and verdicts in .dev/desktop-vm/<desktop>: about 5 min a run and 4 GB of memory, after the release build
desktop-vm desktop out="":
    tools/desktop-vm/run {{ desktop }} {{ out }}

# Each recorded pad of tests/pads as a uinput pad on this desktop (Steam and other apps see it for a moment, under a name of its own), read by `controller ls`, the watcher and the launcher, then taken away: just test-pads [pad…]
test-pads *pads: build develop
    #!/usr/bin/env -S nix develop --quiet --command bash
    set -euo pipefail
    cd "{{ justfile_directory() }}"
    UNIVERSE_UI_BIN="{{ ui_bin }}" "{{ python }}" tools/pad-check --via uinput --universe "{{ UNIVERSE_BIN }}" {{ pads }}

# The speed budgets, at their strict limits on a quiet machine: home on a 1,000-game library (left out of `just test`), `ls --json` on 1,000 games, a pad's screenshot to its grab; `just frame-gaps` is the quit landing's, on the GPU
speed: build develop env
    #!/usr/bin/env -S nix develop --quiet --command bash
    set -euo pipefail
    cd "{{ justfile_directory() }}"
    cargo test --quiet -p universe --test cli within_its_budget
    tools/reap "{{ python }}" -m pytest -q -k within_its_budget

# The quit landing's speed budget, on the GPU: a gamescope take (tools/ui-record) of the sample game in .dev-frames, launched, quit from HOME's dock and landing home, then the longest the picture stands still from the Return on Quit to the landing, before the game's exit (tools/frame-gaps); over LIMIT ms it fails. The take is target/frame-gaps.mp4
frame-gaps limit="100": build develop
    #!/usr/bin/env -S nix develop --quiet --command bash
    set -euo pipefail
    cd "{{ justfile_directory() }}"
    export UNIVERSE_DEV=.dev-frames
    [ -d .dev-frames/data/games/sample-game ] || just sample install
    UNIVERSE_RECORD_GAMESCOPE=1 UNIVERSE_UI_ARGS=--no-gamepad UNIVERSE_UI_GAP=400 timeout -k 15 300 just ui-record target/frame-gaps.mp4 \
        Wait:4 Expect:sample-game Return Wait:12 Guide Wait:3 Right Right Return Wait:3 Down Wait:2 Mark:quit Return Wait:15 Mark:landed
    tools/frame-gaps target/frame-gaps.mp4 quit+0.4 quit+1.0 "{{ limit }}"

# Against this machine: transient units on the user systemd, a scope around the test process, the DRM cards
test-live: build
    @{{ nix }} cargo test -- --ignored live

# Build the flake packages and run the sandboxed checks: what nixos-rebuild and CI run
check:
    nix build .#universe .#universe-ui --no-link
    nix flake check

# Each desktop profile started in an Arch container, no GPU: windows, cursor, OSD and shots. just smoke [sway x11 kde niri]
smoke *profiles:
    tools/container arch-desktops tools/desktop-smoke {{ profiles }}

# Test, dist, install.sh, CLI and UI on another distro, in a container: just distro-check arch|ubuntu|fedora
distro-check distro:
    tools/container {{ distro }} tools/distro-check

# The release tarball installed and started in Arch, Ubuntu 22.04 and 24.04 and Fedora containers, as release.yml does before upload: just release-smoke [TARBALL] (default: built as release.yml builds it, Universe Desktop on Arch then tools/dist on Ubuntu 22.04); DISTROS="arch fedora" for fewer
release-smoke tarball="":
    #!/usr/bin/env bash
    set -euo pipefail
    cd "{{ justfile_directory() }}"
    version="$(sed -n '/^\[workspace.package\]/,/^\[/{s/^version = "\(.*\)"$/\1/p}' Cargo.toml)"
    tarball="{{ tarball }}"
    if [ -z "$tarball" ]; then
        rev="$(git rev-parse --short HEAD)"
        tools/container arch env UNIVERSE_GIT_REV="$rev" bash -c \
            'cargo build --release --locked -p universe-desktop && install -Dm755 "$CARGO_TARGET_DIR/release/universe-desktop" /out/universe-desktop'
        tools/container -v "$PWD/target/container/arch/universe-desktop:/desktop/universe-desktop:ro" ubuntu-22.04 \
            env UNIVERSE_GIT_REV="$rev" UNIVERSE_DESKTOP_BIN=/desktop/universe-desktop bash -c '
                set -euo pipefail
                python3.11 -m venv /tmp/py && /tmp/py/bin/pip install --quiet --upgrade pip
                PYTHON=/tmp/py/bin/python tools/dist "/tmp/dist/universe-$1" > /dev/null
                tar -C /tmp/dist -czf /out/universe-x86_64-linux.tar.gz "universe-$1"' release "$version"
        tarball=target/container/ubuntu-22.04/universe-x86_64-linux.tar.gz
    fi
    for distro in ${DISTROS:-arch ubuntu-22.04 ubuntu fedora}; do
        echo "━━ $distro"
        tools/container -v "$(realpath "$tarball"):/release.tar.gz:ro" "$distro-user" tools/release-smoke /release.tar.gz "$version"
    done

# The RPM spec built from the checkout, installed and run in a Fedora container
rpm-check:
    tools/container fedora tools/rpm-check

# Copy real games into .dev/ to test the recording player and the journal: just seed [id…]
seed *ids: env
    #!/usr/bin/env bash
    set -euo pipefail
    cfg="{{ dev }}/config/config.toml"
    if grep -E '^\s*recordings_root\s*=' "$cfg" | grep -qv '{{ dev }}/'; then
        echo "recordings_root in $cfg leaves {{ dev }}/: refusing to seed" >&2; exit 1
    fi
    src="${XDG_DATA_HOME:-$HOME/.local/share}/universe/games"
    ids="{{ ids }}"
    [ -n "$ids" ] || ids="super-mario-bros-wonder xenoblade-chronicles-x-definitive-edition assassins-creed-mirage"
    for id in $ids; do
        [ -d "$src/$id" ] || { echo "no such game: $src/$id" >&2; exit 1; }
        dest="{{ dev }}/data/games/$id"
        rm -rf "$dest"
        mkdir -p "$dest"
        for f in game.toml sessions.jsonl media journal; do
            [ -e "$src/$id/$f" ] && cp -r "$src/$id/$f" "$dest/"
        done
        echo "seeded $id ($(grep -c '"recording":"/' "$dest/sessions.jsonl" 2>/dev/null || echo 0) recordings, $(ls "$dest/journal"/*.json 2>/dev/null | wc -l) entries)"
    done

# A stand-in game in the profile (a Vulkan window MangoHud sees), to drive the launch path without a real game: just sample [install|remove]
sample *args: build env
    @{{ nix }} tools/sample {{ args }}

# The app as a new user meets it: a profile wiped on every run, no config.toml, ~/Games ~/Videos ~/Documents under it. just fresh ui [flags] | cli doctor | sample install. FRESH=<name> is another such profile; FRESH=hm gets a home-manager install's read-only `schema = 1` config.toml.
fresh cmd *args: build develop
    #!/usr/bin/env bash
    set -euo pipefail
    root="{{ justfile_directory() }}/.dev-fresh${FRESH:+-$FRESH}"
    case "{{ cmd }}" in
        ui) bin="{{ ui_bin }}" ;;
        cli) bin="{{ UNIVERSE_BIN }}" ;;
        sample) bin="{{ justfile_directory() }}/tools/sample" ;;
        *) echo "fresh: ui | cli | sample" >&2; exit 1 ;;
    esac
    rm -rf "$root"
    mkdir -p "$root"/{data,config,state,cache}
    if [ "${FRESH:-}" = hm ]; then
        printf 'schema = 1\n' > "$root/config/config.toml"
        chmod a-w "$root/config/config.toml"
    fi
    export UNIVERSE_DATA_HOME="$root/data" UNIVERSE_CONFIG_HOME="$root/config" UNIVERSE_STATE_HOME="$root/state" UNIVERSE_CACHE_HOME="$root/cache"
    export XDG_GAMES_DIR="$root/home/Games" XDG_VIDEOS_DIR="$root/home/Videos" XDG_DOCUMENTS_DIR="$root/home/Documents"
    exec {{ nix }} "$bin" {{ args }}

# Trash the profile (config, data, recordings, journal) and .venv
clean:
    trash "{{ dev }}" "{{ VIRTUAL_ENV }}"

env:
    #!/usr/bin/env bash
    set -euo pipefail
    mkdir -p "{{ dev }}"/{data,config,state,cache,recordings}
    cfg="{{ dev }}/config/config.toml"
    [ -e "$cfg" ] && exit 0
    cat > "$cfg" <<EOF
    schema = 1
    [paths]
    games_root = "{{ dev }}/data/games"
    recordings_root = "{{ dev }}/recordings"
    [modules]
    enabled = ["capture", "journal", "screenshot"]
    [modules.capture]
    min_duration_s = 20
    [sources]
    enabled = ["gog"]
    EOF
    echo "wrote $cfg"

# Rerun only the failed jobs of HEAD's latest ci run, for a failure that is not the code's (a throttled cache, a flaky runner); a fix is a new push
ci-retry:
    #!/usr/bin/env bash
    set -euo pipefail
    head="$(git rev-parse HEAD)"
    id="$(gh run list --workflow ci --commit "$head" --limit 1 --json databaseId --jq '.[0].databaseId // empty')"
    [ -n "$id" ] || { echo "ci-retry: ci never ran on ${head::7}" >&2; exit 1; }
    gh run rerun "$id" --failed

# Before a release: HEAD is on GitHub with a green ci run, and the secrets the release workflow publishes with are set
release-ready:
    #!/usr/bin/env bash
    set -euo pipefail
    cd "{{ justfile_directory() }}"
    secrets="$(gh secret list --json name,updatedAt --jq '.[] | "\(.name) \(.updatedAt)"')"
    for s in AUR_SSH_PRIVATE_KEY COPR_CONFIG; do
        grep -q "^$s " <<< "$secrets" || { echo "release-ready: the repo has no $s secret (gh secret set $s)" >&2; exit 1; }
    done
    copr_set="$(sed -n 's/^COPR_CONFIG //p' <<< "$secrets")"
    copr_age=$(( ($(date +%s) - $(date -d "$copr_set" +%s)) / 86400 ))
    # copr.fedorainfracloud.org/api tokens expire after 180 days
    [ "$copr_age" -lt 170 ] || { echo "release-ready: COPR_CONFIG was set $copr_age days ago and its token lasts 180: renew it at copr.fedorainfracloud.org/api" >&2; exit 1; }
    head="$(git rev-parse HEAD)"
    run="$(gh run list --workflow ci --commit "$head" --limit 1 --json status,conclusion,url --jq '.[0] // empty | "\(.status) \(.url) \(.conclusion)"')"
    [ -n "$run" ] || { echo "release-ready: ci never ran on ${head::7}: push main and wait for it" >&2; exit 1; }
    read -r status url conclusion <<< "$run"
    [ "$status" = completed ] || { echo "release-ready: ci is still running on ${head::7}: $url" >&2; exit 1; }
    [ "$conclusion" = success ] || { echo "release-ready: ci ended in $conclusion on ${head::7}: $url" >&2; exit 1; }
    echo "release-ready: ci green on ${head::7}, secrets set"

# Release, after /release wrote CHANGELOG.md's `## [X.Y.Z] - YYYY-MM-DD` and recorded the docs' media at X.Y.Z: rewrite every copy of the version, the metainfo's release notes, commit it with the changelog, README and docs pages as `chore(release): vX.Y.Z`, tag vX.Y.Z (no push). BUMP_SKIP_MEDIA=1 for a hotfix on the last release's media; `tools/bump --dry-run X.Y.Z` runs its checks alone
bump level: release-ready check
    @{{ nix }} tools/bump "{{ level }}"
