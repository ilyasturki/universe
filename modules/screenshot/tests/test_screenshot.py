import json
import os
import shutil
import stat
import subprocess
import time
from pathlib import Path

import pytest

SHOT = Path(__file__).resolve().parents[1] / "bin" / "shot"
CLI = os.environ.get("UNIVERSE_BIN", "")


def _write_shim(path, body):
    path.write_text(f"#!{shutil.which('bash')}\n{body}\n")
    path.chmod(path.stat().st_mode | stat.S_IEXEC | stat.S_IXGRP | stat.S_IXOTH)


@pytest.fixture
def fakebin(tmp_path):
    bindir = tmp_path / "fakebin"
    bindir.mkdir()
    logs = tmp_path / "calls"
    logs.mkdir()
    _write_shim(
        bindir / "universe",
        f'''printf "%s\\n" "$@" >> "{logs}/universe.args"
case "$1" in
  nest-shot) [ "${{FAKE_NEST_OK:-true}}" = true ] || {{ echo "gamescope wrote no screenshot" >&2; exit 1; }};;
  desktop-shot) [ "${{FAKE_DESKTOP_OK:-true}}" = true ] || {{ echo "grim not on PATH" >&2; exit 1; }}
    [ "${{FAKE_DESKTOP_LOST:-false}}" = true ] && {{ echo grabbed; echo "encode failed" >&2; exit 1; }};;
esac
echo grabbed; {shutil.which("sleep")} "${{FAKE_SAVE_S:-0}}"
echo fake > "$2"; echo "$2"''',
    )
    _write_shim(
        bindir / "gpu-screen-recorder",
        f'''printf "%s\\n" "$@" >> "{logs}/gsr.args"
for ((i=1; i<=$#; i++)); do [ "${{!i}}" = "-o" ] && {{ j=$((i+1)); echo fake > "${{!j}}"; }}; done
exit 0''',
    )
    return {"bin": bindir, "logs": logs}


def env_for(tmp_path, fakebin, settings, **extra):
    return {
        "PATH": f"{fakebin['bin']}:{os.path.dirname(shutil.which('python3'))}",
        "HOME": str(tmp_path),
        "UNIVERSE_BIN": str(fakebin["bin"] / "universe"),
        "SCREENSHOTS_DIR": str(tmp_path / "screenshots"),
        "SESSION_SCREEN": "DP-1",
        "MODULE_SETTINGS_JSON": json.dumps(settings),
        **extra,
    }


def run(env):
    return subprocess.run([str(SHOT)], env=env, capture_output=True, text=True, timeout=30, check=False)


def path_of(result):
    return result.stdout.splitlines()[-1]


def gsr_flag(fakebin, flag):
    args = (fakebin["logs"] / "gsr.args").read_text().splitlines()
    return [args[i + 1] for i, a in enumerate(args) if a == flag]


def universe_calls(fakebin):
    return (fakebin["logs"] / "universe.args").read_text()


def test_a_shot_lands_under_the_screenshots_dir(tmp_path, fakebin):
    result = run(env_for(tmp_path, fakebin, {}))
    assert result.returncode == 0, result.stderr
    path = Path(path_of(result))
    assert path.parent == tmp_path / "screenshots" and path.suffix == ".png"
    assert path.exists() and path.stat().st_size > 0


def test_the_desktop_grabs_the_window_by_default_and_the_screen_when_asked(tmp_path, fakebin):
    result = run(env_for(tmp_path, fakebin, {"cursor": True}))
    assert result.returncode == 0, result.stderr
    assert universe_calls(fakebin) == f"desktop-shot\n{path_of(result)}\n--screen\nDP-1\n--window\n--cursor\n"
    assert not (fakebin["logs"] / "gsr.args").exists()
    result = run(env_for(tmp_path, fakebin, {"window": False}))
    assert universe_calls(fakebin).endswith(f"desktop-shot\n{path_of(result)}\n--screen\nDP-1\n")


def test_a_refused_desktop_grab_falls_back_to_gsr_on_the_sessions_screen(tmp_path, fakebin):
    result = run(env_for(tmp_path, fakebin, {}, FAKE_DESKTOP_OK="false", SESSION_SCREEN="HDMI-A-1"))
    assert result.returncode == 0, result.stderr
    assert "grim not on PATH" in result.stderr
    assert gsr_flag(fakebin, "-o") == [path_of(result)] and gsr_flag(fakebin, "-w") == ["HDMI-A-1"]
    (fakebin["logs"] / "gsr.args").unlink()
    result = run(env_for(tmp_path, fakebin, {}, FAKE_DESKTOP_LOST="true"))
    assert result.returncode == 1 and result.stdout == "grabbed\n", "a grab already told is not captured again later"
    assert not (fakebin["logs"] / "gsr.args").exists()


def test_inside_gamescope_its_own_shot_is_taken_and_the_desktop_left_alone(tmp_path, fakebin):
    nested = {"GAMESCOPE_WAYLAND_DISPLAY": "gamescope-0"}
    env = env_for(tmp_path, fakebin, {}, FAKE_SAVE_S="0.5", **nested)
    with subprocess.Popen([str(SHOT)], env=env, stdout=subprocess.PIPE, text=True) as proc:
        assert proc.stdout.readline() == "grabbed\n"
        assert not any((tmp_path / "screenshots").iterdir()), "passed on as gamescope says it, before the file is written"
        path = proc.stdout.read().strip()
    assert proc.returncode == 0 and Path(path).exists()
    assert universe_calls(fakebin) == f"nest-shot\n{path}\n"
    result = run(env_for(tmp_path, fakebin, {"window": False}, **nested))
    assert universe_calls(fakebin).endswith(f"nest-shot\n{path_of(result)}\n--overlays\n"), "every layer: the HUD too"


def test_a_failed_gamescope_shot_fails_with_no_later_capture_in_its_place(tmp_path, fakebin):
    result = run(env_for(tmp_path, fakebin, {}, GAMESCOPE_WAYLAND_DISPLAY="gamescope-0", FAKE_NEST_OK="false"))
    assert result.returncode == 1 and result.stdout == ""
    assert "gamescope wrote no screenshot" in result.stderr and not (fakebin["logs"] / "gsr.args").exists()


def test_no_desktop_shot_and_no_gsr_fails_saying_so(tmp_path, fakebin):
    (fakebin["bin"] / "gpu-screen-recorder").unlink()
    result = run(env_for(tmp_path, fakebin, {}, FAKE_DESKTOP_OK="false"))
    assert result.returncode == 1 and result.stdout == ""
    assert "no gpu-screen-recorder" in result.stderr


@pytest.mark.skipif(not os.path.isfile(CLI), reason="UNIVERSE_BIN names no built CLI")
def test_a_pads_shot_is_grabbed_within_its_budget_of_the_press(tmp_path, speed_limit):
    for sub in ("data", "config", "state", "cache", "sources", "run", "bin", "input"):
        (tmp_path / sub).mkdir()
    (tmp_path / "config" / "config.toml").write_text(
        'schema = 1\n[desktop]\nprofile = "sway"\n[controller]\nenabled = false\nmacros = []\n'
        '[modules]\nenabled = ["screenshot"]\n[modules.screenshot]\nwindow = false\n[sources]\nenabled = []\n'
    )
    _write_shim(tmp_path / "bin" / "grim", 'echo png > "${@: -1}"')
    env = {
        **{k: v for k, v in os.environ.items() if k not in ("GAMESCOPE_WAYLAND_DISPLAY", "UNIVERSE_SESSION", "SteamGameId", "RUST_LOG")},
        "PATH": f"{tmp_path / 'bin'}:{os.environ['PATH']}",
        "HOME": str(tmp_path),
        "UNIVERSE_BIN": CLI,
        "UNIVERSE_MODULES_PATH": str(SHOT.parents[2]),
        "UNIVERSE_SOURCES_PATH": str(tmp_path / "sources"),
        "XDG_RUNTIME_DIR": str(tmp_path / "run"),
        "DBUS_SESSION_BUS_ADDRESS": "unix:path=/dev/null/bus",
        "DBUS_SYSTEM_BUS_ADDRESS": "unix:path=/dev/null/bus",
        # The machine's own input devices take the watcher a moment to open once it is ready, which the budget is not about.
        "UNIVERSE_INPUT_DIR": str(tmp_path / "input"),
        **{f"UNIVERSE_{kind.upper()}_HOME": str(tmp_path / kind) for kind in ("data", "config", "state", "cache")},
    }
    with subprocess.Popen(
        [CLI, "controller", "watch", "--json"], env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True
    ) as watch:
        assert watch.stdin and watch.stdout

        def next_screenshot():
            for line in watch.stdout:
                event = json.loads(line)
                if event["event"] == "screenshot":
                    return event
            raise AssertionError("the watch ended")

        assert json.loads(watch.stdout.readline())["event"] == "ready"
        pressed = time.perf_counter()
        watch.stdin.write('{"cmd": "run", "action": "screenshot"}\n')
        watch.stdin.flush()
        assert next_screenshot() == {"event": "screenshot", "phase": "grabbed"}
        grabbed = time.perf_counter() - pressed
        assert Path(next_screenshot()["path"]).read_text() == "png\n", "the shot is grim's"
        watch.stdin.close()
    assert grabbed < speed_limit(0.25, 1.5), f"grabbed {grabbed * 1000:.0f} ms after the press"
