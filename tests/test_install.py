import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).parent.parent


def script(path: Path, body: str):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(f"#!/bin/sh\n{body}\n")
    path.chmod(0o755)


def release_tree(dist: Path):
    script(dist / "bin/universe", "exit 0")
    for kind in ("modules", "sources"):
        (dist / "share/universe" / kind).mkdir(parents=True)
    (dist / "share/applications").mkdir()
    (dist / "share/applications/universe-ui.desktop").write_text("[Desktop Entry]\nExec=universe-ui\n")
    (dist / "wheels").mkdir()
    shutil.copy(ROOT / "install.sh", dist)


def test_install_stops_on_a_host_without_a_library_the_ui_loads(tmp_path):
    dist, prefix, site, shims, lacking = (tmp_path / name for name in ("dist", "prefix", "site", "shims", "lacking"))
    release_tree(dist)
    for wheel_file in (
        "__init__.py",
        "QtQuick.abi3.so",
        "Qt/plugins/platforms/libqxcb.so",
        "Qt/qml/QtMultimedia/deep/libquickmultimediaplugin.so",
        "Qt/plugins/sqldrivers/libqsqlpsql.so",
    ):
        path = site / "PySide6" / wheel_file
        path.parent.mkdir(parents=True, exist_ok=True)
        path.touch()
    # pip has nothing to fetch; the rest is a real Python seeing the stand-in wheels
    nolib = tmp_path / "nolib"
    script(
        prefix / "lib/universe/venv/bin/python",
        f'[ "$1" != -m ] || exit 0\ncase "$2" in *libgomp*) [ ! -e "{nolib}" ] || exit 1 ;; esac\nPYTHONPATH="{site}" exec "{sys.executable}" "$@"',
    )
    # `lacking` holds the host's missing libraries, one "file library" a line
    script(
        shims / "ldd",
        f"""for file; do
    echo "$file:"
    while read -r name lib; do [ "${{file##*/}}" != "$name" ] || printf '\\t%s => not found\\n' "$lib"; done < "{lacking}"
done""",
    )
    script(shims / "sudo", "exit 1")
    script(shims / "systemctl", "echo 'systemd 249 (249.11-0ubuntu3)'")
    env = {**os.environ, "HOME": str(tmp_path), "PATH": f"{shims}:{os.environ['PATH']}"}

    def install():
        return subprocess.run([dist / "install.sh", "--prefix", prefix], check=False, env=env, capture_output=True, text=True)

    unused = "libqsqlpsql.so libpq.so.5\n"
    lacking.write_text(f"libquickmultimediaplugin.so libva.so.2\nQtQuick.abi3.so libva-drm.so.2\nlibqxcb.so libnewer.so.9\n{unused}")
    run = install()

    assert run.returncode != 0, run.stdout
    for said in ("libva.so.2", "libva-drm.so.2", "libnewer.so.9", "apt install libva-drm2 libva2\n", "dnf install libva\n", "pacman -S libva\n"):
        assert said in run.stderr
    assert "libpq" not in run.stderr, "a plugin the UI never loads asks nothing of the host"
    assert not (prefix / "bin/universe-ui").exists()

    lacking.write_text(unused)
    nolib.touch()
    run = install()

    assert run.returncode == 0, run.stderr
    assert all(name in run.stdout + run.stderr for name in ("pw-record", "pipewire-bin libgomp1", "pipewire-utils", "pipewire-audio"))
    assert "systemd 250" in run.stdout and "this one is 249" in run.stdout
    assert (prefix / "bin/universe-ui").exists()


def test_uninstall_takes_universe_out_of_steam_before_its_binary_goes(tmp_path):
    dist, prefix = tmp_path / "dist", tmp_path / "prefix"
    release_tree(dist)
    log = tmp_path / "universe.log"
    script(prefix / "lib/universe/bin/universe", "exit 0")
    script(prefix / "bin/universe", f'[ -x "{prefix}/lib/universe/bin/universe" ] || exit 1\necho "$@" >> "{log}"')
    env = {**os.environ, "HOME": str(tmp_path)}

    run = subprocess.run([dist / "install.sh", "--prefix", prefix, "--uninstall"], check=False, env=env, capture_output=True, text=True)

    assert run.returncode == 0, run.stderr
    assert log.read_text() == "steam remove\n"
    assert not (prefix / "lib/universe").exists()


def test_the_arch_packages_offer_what_voice_questions_ask_for_there():
    asked = set(re.findall(r'arch: "([^"]+)"', (ROOT / "crates/universe/src/voice.rs").read_text()))
    pkgbuilds = list(ROOT.glob("packaging/aur/*/PKGBUILD"))
    assert asked and len(pkgbuilds) == 3
    for pkgbuild in pkgbuilds:
        offered = set(re.findall(r"^\s*['\"]([\w+-]+):", pkgbuild.read_text(), re.MULTILINE))
        # pipewire-audio depends on pipewire.
        assert asked - {"pipewire"} <= offered, pkgbuild.parent.name
