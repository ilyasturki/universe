"""What holds the interface up on a library of a thousand games: the real core on a made-up library (thousand.py), each look driven through its pages."""

import itertools
import json
import os
import subprocess
import sys
import time
from pathlib import Path

import pytest
import thousand
from looks import LOOKS, Look, focus_names
from PySide6.QtCore import QCoreApplication, QEvent, Qt, QTimer
from PySide6.QtGui import QKeyEvent
from uitest import pump, scaled, until

universe_core = pytest.importorskip("universe_core")
pytestmark = [pytest.mark.slow, pytest.mark.speed]

ROOT = Path(__file__).resolve().parents[2]
HOST_VARS = ("DISPLAY", "WAYLAND_DISPLAY", "SWAYSOCK", "HYPRLAND_INSTANCE_SIGNATURE", "NIRI_SOCKET", "GAMESCOPE_WAYLAND_DISPLAY", "UNIVERSE_SESSION")
HELD_S = 2.5
FIRST_SCREEN = """
import sys, time
import universe_core
from looks import Look
from PySide6.QtWidgets import QApplication
from universe_ui.api import Api
from universe_ui.screens.network import FAKE as FAKE_NET
from universe_ui.screens.power import FAKE
from universe_ui.universe_client import CoreClient
app = QApplication([])
client = CoreClient(universe_core.Core())
api = Api(client, memory_path=sys.argv[2], power_root=FAKE, net_root=FAKE_NET)
look = Look(api, sys.argv[1])
look.home()
print("home", time.time(), flush=True)
look.close()
api.shutdown()
client.shutdown()
"""


@pytest.fixture(scope="module")
def library(tmp_path_factory, app):
    root = tmp_path_factory.mktemp("thousand")
    thousand.fill(root)
    return root


@pytest.fixture
def profile(library, monkeypatch):
    for name in HOST_VARS:
        monkeypatch.delenv(name, raising=False)
    for kind in ("data", "config", "state", "cache"):
        monkeypatch.setenv(f"UNIVERSE_{kind.upper()}_HOME", str(library / kind))
    monkeypatch.setenv("UNIVERSE_MODULES_PATH", str(ROOT / "modules"))
    monkeypatch.setenv("UNIVERSE_SOURCES_PATH", str(library / "sources"))
    (library / "catalogue.json").write_text('{"schema": 1, "components": {}}')
    monkeypatch.setenv("UNIVERSE_CATALOGUE", (library / "catalogue.json").as_uri())
    (library / "extensions.json").write_text('{"schema": 1, "extensions": []}')
    monkeypatch.setenv("UNIVERSE_EXTENSIONS_INDEX", str(library / "extensions.json"))
    (library / "mounts").write_text("")
    monkeypatch.setenv("UNIVERSE_MOUNTS", str(library / "mounts"))
    home, run = library / "home", library / "run"
    home.mkdir(exist_ok=True)
    run.mkdir(mode=0o700, exist_ok=True)
    monkeypatch.setenv("HOME", str(home))
    monkeypatch.setenv("XDG_CONFIG_HOME", str(home / ".config"))
    monkeypatch.setenv("XDG_DATA_HOME", str(home / ".local" / "share"))
    monkeypatch.setenv("XDG_RUNTIME_DIR", str(run))
    monkeypatch.setenv("PATH", f"{Path(__file__).parent / 'shims'}{os.pathsep}{os.environ['PATH']}")
    monkeypatch.setenv("SHIM_LOG", str(library / "shim.log"))
    for name in ("http_proxy", "https_proxy", "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "all_proxy"):
        monkeypatch.setenv(name, "http://127.0.0.1:9")
    for name in ("DBUS_SYSTEM_BUS_ADDRESS", "DBUS_SESSION_BUS_ADDRESS"):
        monkeypatch.setenv(name, "unix:path=/dev/null/bus")
    core = universe_core.Core()
    core.mark_onboarded()
    assert len(core.library(thousand.STORE, True)) == thousand.STORE_GAMES
    return library


def now():
    """The wall clock and the CPU time of the interface's thread."""
    return time.monotonic(), time.thread_time()


class Blocks:
    """On each clock of `now`, the longest the interface's thread went without running its event loop, less the frames it drew: offscreen draws them on that thread in software, a real window on its own with the GPU."""

    def __init__(self, window):
        self.ticks, self.draws, self.drawing = [], [], None
        window.beforeRendering.connect(self._draws, Qt.ConnectionType.DirectConnection)
        window.afterRendering.connect(self._drew, Qt.ConnectionType.DirectConnection)
        self.timer = QTimer(timerType=Qt.TimerType.PreciseTimer, interval=2)
        self.timer.timeout.connect(lambda: self.ticks.append(now()))
        self.timer.start()

    def _draws(self):
        self.drawing = now()

    def _drew(self):
        if self.drawing is not None:
            self.draws.append((self.drawing, now()))
            self.drawing = None

    def longest(self, act, rest_ms=1500):
        pump(100)
        self.ticks.clear()
        self.draws.clear()
        pump(10)
        act()
        pump(rest_ms)
        return tuple(self._worst([t[clock] for t in self.ticks], [(a[clock], b[clock]) for a, b in self.draws]) for clock in (0, 1))

    @staticmethod
    def _worst(ticks, draws):
        ends = iter([*draws, (float("inf"), float("inf"))])
        draw, worst = next(ends), 0
        for a, b in itertools.pairwise(ticks):
            drawn = 0
            while draw[1] <= b:
                drawn += max(0, draw[1] - max(a, draw[0]))
                draw = next(ends)
            worst = max(worst, b - a - drawn)
        return worst


def hold(look, key):
    """A direction held as a pad's is: a press, then its repeats."""
    ends = time.monotonic() + HELD_S
    first = True
    while time.monotonic() < ends:
        QCoreApplication.sendEvent(look.window, QKeyEvent(QEvent.Type.KeyPress, key, Qt.KeyboardModifier.NoModifier, "", not first))
        pump(350 if first else 90)
        first = False
    QCoreApplication.sendEvent(look.window, QKeyEvent(QEvent.Type.KeyRelease, key, Qt.KeyboardModifier.NoModifier))


def back_home(look):
    if look.stacked:
        while look.root.property("depth"):
            look.send(Qt.Key.Key_Escape)
            pump(20)
    else:
        look.root.goToTab(0)
        look.press(Qt.Key.Key_Escape)
    until(lambda: "homePage" in focus_names(look.window), "the home takes the pad")


def pages_of(look):
    yield "library", look.library
    yield "game page", lambda: look.game_page(thousand.RICHEST)
    yield "install", look.install
    yield "media", look.media
    yield "stats", look.stats


def settings_of(look):
    yield "add a game", lambda: look.push("pages/AddGamePage.qml", {"add": True})
    for section in ("about", "launch", "runners", "modules", "sources"):
        yield f"settings, {section}", lambda section=section: look.settings(section)


# Two runs a look: the suite takes a test past 60 s for a hang.
@pytest.mark.parametrize("opened", [pages_of, settings_of], ids=["pages", "settings"])
@pytest.mark.parametrize("name", LOOKS)
def test_each_page_and_held_direction_blocks_the_interface_within_its_budget(profile, name, opened, speed_limit):
    from universe_ui.api import Api
    from universe_ui.screens.network import FAKE as FAKE_NET
    from universe_ui.screens.power import FAKE
    from universe_ui.universe_client import CoreClient

    client = CoreClient(universe_core.Core())
    api = Api(client, memory_path=str(profile / f"{name}.json"), power_root=FAKE, net_root=FAKE_NET)
    # A quarter of the pixels at the same layout: the software frames, left out of the count, would otherwise starve the clock.
    look = Look(api, name, 640, 360)
    took = {}
    try:
        look.home()
        pump(2500)
        blocks = Blocks(look.window)
        for page, opens in opened(look):
            took[page] = blocks.longest(opens)
            if page == "library":
                took["library, down held"] = blocks.longest(lambda: hold(look, Qt.Key.Key_Down))
            took[f"home from {page}"] = blocks.longest(lambda: back_home(look))
        if opened is pages_of:
            took["home, right held"] = blocks.longest(lambda: hold(look, Qt.Key.Key_Right))
            took["home, down held"] = blocks.longest(lambda: hold(look, Qt.Key.Key_Down))
    finally:
        look.close()
        api.shutdown()
        client.shutdown()
        if out := os.environ.get("UNIVERSE_SPEED_OUT"):
            with open(out, "a") as f:
                f.write(json.dumps({"look": name, **{k: [round(v * 1000) for v in both] for k, both in took.items()}}) + "\n")
    # On a loaded machine the wall clock counts the wait for a core too.
    clock, limit = speed_limit((0, 0.05), (1, 1))
    slow = {k: round(both[clock] * 1000) for k, both in took.items() if both[clock] >= limit}
    assert not slow, f"{name} held the interface up, in ms: {slow}"


@pytest.mark.parametrize("name", LOOKS)
def test_the_first_screen_at_start_shows_within_its_budget(profile, name, speed_limit):
    env = {**os.environ, "QT_QPA_PLATFORM": "offscreen", "PYTHONPATH": os.pathsep.join(sys.path)}
    started = time.time()
    argv = [sys.executable, "-c", FIRST_SCREEN, name, str(profile / f"start-{name}.json")]
    run = subprocess.run(argv, env=env, capture_output=True, text=True, timeout=scaled(50), check=False)
    shown = [line.split()[-1] for line in run.stdout.splitlines() if line.startswith("home ")]
    assert run.returncode == 0 and shown, run.stderr
    took = float(shown[0]) - started
    if out := os.environ.get("UNIVERSE_SPEED_OUT"):
        with open(out, "a") as f:
            f.write(json.dumps({"look": name, "start": round(took * 1000)}) + "\n")
    assert took < speed_limit(5, 15), f"home took {took:.2f} s"
