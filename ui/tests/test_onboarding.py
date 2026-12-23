import json
import threading
import time
from itertools import pairwise

import pytest
from looks import LOOKS, FocusTrace, Look, activate, focus_names, invoke, lit_fraction, looks_with, page_name, read, settle
from PySide6.QtCore import QCoreApplication, QObject, QPointF, Qt
from PySide6.QtGui import QAccessible, QColor
from PySide6.QtQml import QQmlEngine, QQmlExpression
from PySide6.QtTest import QTest
from uitest import descendant, index_of, record, until

from universe_ui.errors import UniverseError
from universe_ui.fake_radios import PASSWORD
from universe_ui.screens.onboarding import TITLES
from universe_ui.themes import THEMES

WELCOME = "Welcome to Universe"


@pytest.fixture
def empty(app, xdg, tmp_path):
    from universe_ui.fake_core import FIXTURE, FakeCore
    from universe_ui.universe_client import CoreClient

    data = json.loads(FIXTURE.read_text())
    data["games"] = []
    fixture = tmp_path / "empty.json"
    fixture.write_text(json.dumps(data))
    client = CoreClient(FakeCore(fixture, tmp_path / "core"))
    yield client
    client.shutdown()


@pytest.fixture
def empty_api(request, empty, tmp_path):
    """The Api on the empty library; `parametrize("empty_api", [True], indirect=True)` starts it on the startup animation."""
    from universe_ui.api import Api
    from universe_ui.screens.power import FAKE

    api = Api(empty, memory_path=str(tmp_path / "memory.json"), power_root=FAKE, boot=getattr(request, "param", False))
    yield api
    api.shutdown()


def signed_out(client):
    for source in client.core._data["sources"]:
        source["logged_in"] = False


def loaded(form):
    form.load()
    until(lambda: not form.busy)
    return form


def test_needed_once_on_an_empty_library(empty_api, empty):
    assert empty_api.screens.onboarding.needed is True
    empty_api.screens.onboarding.finish()
    assert empty.onboarded() is True and empty_api.screens.onboarding.needed is False, "the core keeps the flag"


def test_a_library_with_games_is_marked_so_an_emptied_one_never_asks(api, fake):
    assert api.screens.onboarding.needed is False
    assert fake.onboarded() is True


def test_the_ui_memory_flag_of_an_earlier_version_carries_over(empty_api, empty):
    empty_api.memory.set("onboarded", True)
    assert empty_api.screens.onboarding.needed is False and empty.onboarded() is True


def steps_of(form):
    return [s["id"] for s in form.steps]


def pick_index(form, ident):
    return next(i for i, r in enumerate(form.rows) if r.get("pick") == ident)


DISK = {"kind": "sd", "label": "SD", "dir": "/run/media/player/SD", "free": 400 << 30, "total": 512 << 30}


def test_the_steps_are_the_ones_this_machine_needs(empty_api, empty):
    form = loaded(empty_api.screens.onboarding)
    assert steps_of(form) == ["look", "games", "stores"], "Epic is found through Heroic and off: the setup offers it, since it promises its games"
    empty.core._source("epic")["logged_in"] = True
    assert steps_of(loaded(form)) == ["look", "games"], "every store found is signed in: only the games found"
    signed_out(empty)
    assert steps_of(loaded(form)) == ["look", "games", "stores"]
    empty.core._data["disks"] = [DISK]
    assert steps_of(loaded(form)) == ["look", "games", "stores", "folders"], "an SD card or a second disk is the one thing asked about folders"
    empty.core._data["discover"]["launchers"] = []
    empty.core._data["sources"] = []
    empty.core._data["disks"] = []
    assert steps_of(loaded(form)) == ["look", "empty"], "nothing found, nothing signed in"
    empty.markOnboarded()
    assert steps_of(loaded(form)) == ["empty"], "the look is chosen once"


def test_only_the_stores_this_machine_holds_show(empty_api, empty):
    signed_out(empty)
    empty.core._source("steam")["enabled"] = True
    form = loaded(empty_api.screens.onboarding)
    form.next()
    form.next()
    assert form.stepId == "stores"
    assert {r["module"] for r in form.rows} == {"gog", "epic", "steam"}, "itch is found nowhere: it is left for Add a store"
    assert {(r["module"], r["key"]) for r in form.rows} == {("gog", "link"), ("epic", "link"), ("steam", "link")}, "one row a store"
    assert {r["module"]: r["login"] for r in form.rows} == {"gog": "code", "epic": "code", "steam": "key"}, "worded from the store's own login table"
    form.signIn("steam")
    login = empty_api.screens.login
    assert login.status == empty.core._source("steam")["login"]["hint"]


def test_one_sign_in_row_leads_through_the_link_then_the_code(empty_api, empty):
    signed_out(empty)
    form = loaded(empty_api.screens.onboarding)
    form.next()
    form.next()
    assert form.stepId == "stores"
    assert empty.core._source("epic")["enabled"] is False
    assert [r["key"] for r in form.rows if r["module"] == "epic"] == ["link"]
    form.signIn("epic")
    assert empty.core._source("epic")["enabled"] is True, "the store the setup promised comes on with its sign-in"
    until(lambda: empty_api.screens.login.url)
    until(lambda: [r["key"] for r in form.rows if r["module"] == "epic"] == ["code"], "the same row asks for the code once the link is out")
    assert "optional" in form.steps[form.step]["subtitle"].lower()


def test_the_column_beside_the_sign_in_code_cuts_none_of_its_rows_words(empty_api, empty):
    signed_out(empty)
    empty.core._source("steam")["enabled"] = True
    look = Look(empty_api, "switch2", 1280, 720)
    try:
        form = loaded(empty_api.screens.onboarding)
        form.next()
        form.next()
        until(lambda: not form.busy and form.stepId == "stores")
        rows = until(lambda: descendant(look.page("onboardingPage"), "setupRows"))
        until(lambda: rows.property("activeFocus"))
        for _ in form.rows:
            if read(rows, "currentRow")["module"] != "steam":
                look.press(Qt.Key.Key_Down)
        look.press(Qt.Key.Key_Return)
        until(lambda: [r["key"] for r in form.rows if r["module"] == "steam"] == ["code"])
        settle(look.window)

        def texts(item):
            for child in item.childItems():
                if child.inherits("QQuickText") and child.isVisible() and child.property("text"):
                    yield child
                yield from texts(child)

        until(lambda: len(list(texts(rows))) >= 2)
        assert [t.property("text") for t in texts(rows) if t.property("truncated")] == []
    finally:
        look.close()


def test_the_games_found_are_ticked_and_come_in_on_the_last_step(empty_api, empty):
    empty.core._source("epic")["logged_in"] = True
    form = loaded(empty_api.screens.onboarding)
    form.next()
    assert form.stepId == "games" and form.nextLabel == "Add games"
    rows = {r["pick"]: r for r in form.rows}
    assert list(rows) == ["lutris", "steam", "heroic-gog", "heroic-epic", "roms"], "Heroic's Amazon games, with nothing to bring over, stay out"
    assert all(r["type"] == "bool" and r["value"] is True for r in rows.values())
    form.toggle(pick_index(form, "steam"))
    assert form.rows[1]["value"] is False
    messages = record(form.message)
    finished = record(form.finished)
    form.next()
    until(lambda: finished, "the setup closes once everything ticked is in")
    assert empty.onboarded() is True
    until(lambda: empty_api.allGames.count >= 3, "Lutris's two and the emulator folders' one")
    assert messages and "games added." in messages[-1][0], "Home says what came in"


def test_what_waits_for_a_sign_in_is_said_when_the_setup_closes(empty_api, empty):
    signed_out(empty)
    form = loaded(empty_api.screens.onboarding)
    form.next()
    messages = record(form.message)
    finished = record(form.finished)
    form.next()
    form.next()
    until(lambda: finished)
    assert "Add a store" in messages[-1][0], "what waits for a sign-in is told with the route Home has"


def test_nothing_found_offers_three_choices(empty_api, empty):
    empty.core._data["discover"]["launchers"] = []
    empty.core._data["sources"] = []
    form = loaded(empty_api.screens.onboarding)
    form.next()
    assert form.stepId == "empty"
    assert [(r["choice"], r["type"]) for r in form.rows] == [("file", "action"), ("roms", "path"), ("store", "action")]
    assert [r["key"] for r in form.rows] == ["choice", "add_roms", "choice"]
    assert all(r["display"] == "" for r in form.rows), "no dash standing for an answer"
    assert not any(r.get("verb") for r in form.rows), "each choice opens another page, so each carries the arrow to it"
    assert form.nextLabel == "Finish"


def test_a_rom_folder_pointed_at_joins_the_library(empty_api, empty, tmp_path):
    (tmp_path / "Roms").mkdir()
    (tmp_path / "Roms" / "Pokemon Black.nds").write_bytes(b"x")
    empty.core._data["discover"]["launchers"] = []
    empty.core._data["sources"] = []
    form = loaded(empty_api.screens.onboarding)
    form.next()
    messages = record(form.message)
    assert form.setValue(index_of(form, "add_roms"), str(tmp_path / "Roms")) is True
    until(lambda: empty_api.allGames.count > 0, "what the emulators play in that folder")
    until(lambda: messages and messages[-1][0].endswith("added."))
    until(lambda: empty.onboarded() is True)


def test_a_deck_without_universe_in_steam_is_offered_it_once(empty_api, empty, monkeypatch):
    form = loaded(empty_api.screens.onboarding)
    assert "steam" not in steps_of(form), "a machine with no Steam to add to is not asked"
    empty.core._data["steam"] = {"running": True}
    form = loaded(form)
    assert steps_of(form)[:3] == ["look", "steam", "games"]
    while form.stepId != "steam":
        form.next()
    assert [(r["type"], r["via"]) for r in form.rows] == [("action", "steam")]
    messages = []
    form.message.connect(messages.append)
    real = empty.core.steam_add

    def refused():
        raise UniverseError("Unavailable", "Steam is still open a minute after being asked to close")

    monkeypatch.setattr(empty.core, "steam_add", refused)
    assert form.runImport(0) is True
    until(lambda: messages, "a refusal is told")
    signed_out = UniverseError("Unavailable", "Steam has no user here yet: open Steam and sign in once, then try again")
    monkeypatch.setattr(empty.core, "steam_add", lambda: (_ for _ in ()).throw(signed_out))
    messages.clear()
    assert form.runImport(0) is True
    until(lambda: messages and "sign in once" in messages[-1], "a Steam never signed in says what to do")
    assert form.stepId == "steam" and [r["type"] for r in form.rows] == ["action"], "the step is still there to retry"
    monkeypatch.setattr(empty.core, "steam_add", refused)
    assert [r["type"] for r in form.rows] == ["action"], "and the button is there to try again"
    monkeypatch.setattr(empty.core, "steam_add", real)
    assert form.runImport(0) is True
    until(lambda: [r["type"] for r in form.rows] == ["static"], "the library has it")
    assert empty.core._data["steam"] is None and form.runImport(0) is False, "once added, the button does nothing"
    assert "steam" not in steps_of(loaded(form)), "and the next run does not offer it"


def test_folders_are_asked_only_with_a_second_disk(empty_api, empty):
    form = loaded(empty_api.screens.onboarding)
    assert "folders" not in steps_of(form), "the default folder applies and shows in Settings"
    empty.core._data["disks"] = [DISK]
    form = loaded(form)
    while form.stepId != "folders":
        form.next()
    assert [(r["key"], r["type"]) for r in form.rows] == [("install_dir", "static"), ("install_dir", "action")]
    assert form.runImport(1) is True
    assert empty.core.settings()["paths"]["games_root"] == "/run/media/player/SD/Games"
    assert [r["type"] for r in form.rows] == ["action", "static"], "the one picked is the one in use"
    assert form.rows[0]["detail"].startswith("/mnt/games"), "the way back is the folder it was, shown as its path under a name"
    assert form.rows[0]["label"] == "Default folder"


def test_an_import_still_running_leaves_the_rest_of_the_setup_usable(empty_api, empty):
    gate, real = threading.Event(), empty.core.import_lutris
    empty.core.import_lutris = lambda apply: (gate.wait(10), real(apply))[1]
    empty.core._data["disks"] = [DISK]
    form = loaded(empty_api.screens.onboarding)
    while form.stepId != "folders":
        form.next()
    form.next()
    assert form.finishing is True and form.stepId == "adding"
    states = {r["key"]: r["state"] for r in form.rows}
    assert states["lutris"] == "importing" and states["roms"] == "queued", "one importer at a time, the summary says so"
    gate.set()
    until(lambda: empty.onboarded() is True, "and the setup closes behind them")


def test_the_load_asks_the_core_off_the_ui_thread(empty_api, empty):
    calls = []

    def spied(name, real):
        def spy(*args):
            calls.append((name, threading.current_thread() is threading.main_thread()))
            return real(*args)

        return spy

    for name in ("first_run", "sources", "settings"):
        setattr(empty.core, name, spied(name, getattr(empty.core, name)))
    errors = record(empty.error)
    loaded(empty_api.screens.onboarding)
    assert errors == []
    assert {"first_run", "sources", "settings"} <= {name for name, _ in calls}
    assert [name for name, main in calls if main] == [], "the first sources() asks every store over the network"


def test_the_look_picked_is_the_look_the_setup_goes_on_in(empty_api, empty):
    form = loaded(empty_api.screens.onboarding)
    assert form.looks == LOOKS and empty_api.theme.current == "reprise", "Universe is preselected"
    form.next()
    form.pickLook("ps5")
    assert empty_api.theme.pick("ps5") is True and empty_api.theme.current == "ps5"
    assert empty_api.theme.takeLanding() == "", "the setup carries on, not Settings' Themes"
    form.load()
    assert form.stepId == "games" and not form.loading, "the rebuilt look opens the setup on the step it was on"


def shown(item):
    """How opaque `item` is on screen: its own opacity times every ancestor's."""
    seen = 1.0
    while item is not None:
        seen *= item.property("opacity") if item.property("opacity") is not None else 1.0
        item = item.parentItem()
    return seen


def thumb(image):
    small = image.scaled(32, 18)
    return [c for y in range(18) for x in range(32) for c in QColor(small.pixel(x, y)).getRgb()[:3]]


def blend_of(frame, old, new):
    """How much of `old` a frame holds and how far it is from any mix of `old` and `new`: a crossfade has none, a blink or a ghost has some."""
    span = [o - n for o, n in zip(old, new, strict=True)]
    weight = sum((f - n) * d for f, n, d in zip(frame, new, span, strict=True)) / sum(d * d for d in span)
    weight = min(1.0, max(0.0, weight))
    miss = sum((f - n - weight * d) ** 2 for f, n, d in zip(frame, new, span, strict=True)) / len(frame)
    return weight, miss**0.5


def whole(window):
    """How opaque the setup card is on screen, 0 while there is none; a card the switch deletes under the call counts as none."""
    try:
        root = window.findChild(QObject, "look").property("item")
        top = root.property("topPage") if root is not None else None
        card = window.findChild(QObject, "onboardingPage") or (top if top is not None and top.objectName() == "onboardingPage" else None)
        return shown(card) if card is not None else 0.0
    except RuntimeError:
        return 0.0


def point_at(look, page, pick):
    page.findChild(QObject, "setupLooks").setProperty("index", LOOKS.index(pick))
    settle(look.window)


# Each look to the next one, and to the one before.
TO_THE_NEXT = list(pairwise([*LOOKS, LOOKS[0]]))
TO_THE_LAST = [(b, a) for a, b in TO_THE_NEXT]


@pytest.mark.slow
@pytest.mark.parametrize(("start", "pick"), TO_THE_NEXT + TO_THE_LAST)
def test_a_look_picked_in_the_setup_changes_the_whole_screen_once(start, pick, empty_api, empty):
    look = Look(empty_api, start, 1280, 800)
    until(lambda: opened(look))
    loaded(empty_api.screens.onboarding)
    page = look.page("onboardingPage")
    until(
        lambda: whole(look.window) == 1.0 and focused(look, "setupLooks") and look.window.findChild(QObject, "setupCover").property("opacity") == 0,
        "the card is fully up",
    )
    settle(look.window)
    point_at(look, page, pick)
    old = thumb(look.window.grabWindow())
    look.send(Qt.Key.Key_Return)
    at_lift = []
    empty_api.screens.onboarding.resumingChanged.connect(lambda: at_lift.append((empty_api.screens.onboarding.resuming, focus_names(look.window))))
    frames = []
    deadline = time.monotonic() + 3
    while time.monotonic() < deadline:
        cover = look.window.findChild(QObject, "setupCover")
        card = whole(look.window)
        frames.append((thumb(look.window.grabWindow()), cover.property("opacity"), card, focus_names(look.window)))
        if cover.property("opacity") == 0 and card and len(frames) > 8:
            break
        QCoreApplication.processEvents()
    QTest.qWait(100)
    new = thumb(look.window.grabWindow())
    look.close()
    assert sum(abs(o - n) for o, n in zip(old, new, strict=True)) / len(old) > 8, "the look changed"
    seen = [(*blend_of(f, old, new), cover, card) for f, cover, card, _ in frames]
    assert [round(miss) for _, miss, _, _ in seen if miss > 12] == [], (
        "every frame is the old screen, the new one, or a mix of the two whole screens: no blank, no ghost"
    )
    weights = [w for w, _, _, _ in seen]
    assert weights[0] > 0.95, "the old screen stays up until the new look has its card"
    assert all(later <= earlier + 0.05 for earlier, later in pairwise(weights)), "one change, not a flicker back"
    assert [(cover, card) for _, _, cover, card in seen if cover < 0.99 and card < 0.99] == [], "the card is whole whenever the old screen lets go"
    assert [names for held, names in at_lift if not held and "onboardingPage" not in names] == [], (
        "the card holds the focus the moment the old screen is let go"
    )
    assert [names for (_, _, cover, _), (_, _, _, names) in zip(seen, frames, strict=True) if cover < 0.99 and "onboardingPage" not in names] == [], (
        "the card holds the focus from the first frame the old screen lets go"
    )


@pytest.mark.parametrize(("start", "pick"), TO_THE_LAST)
def test_keys_pressed_while_a_look_changes_reach_the_new_card_in_order(start, pick, empty_api, empty):
    look = Look(empty_api, start, 1280, 800)
    until(lambda: opened(look))
    loaded(empty_api.screens.onboarding)
    page = look.page("onboardingPage")
    until(lambda: focused(look, "setupLooks"))
    point_at(look, page, pick)
    look.send(Qt.Key.Key_Return)
    look._root = None
    look.name = pick
    # Down past every row of the picker, then Left on Back and Continue: any other order ends on Continue.
    for _ in range(3):
        look.send(Qt.Key.Key_Down)
    look.send(Qt.Key.Key_Left)

    def on_nav():
        look._root = None
        try:
            if not (opened(look) and focused(look, "setupNav")):
                return False
            # Bound to a name: PySide drops what findChild returned once the wrapper it searched is freed.
            page = look.root.property("topPage") if look.stacked else look.root
            nav = page.findChild(QObject, "setupNav")
            return nav.property("index") == 0
        except RuntimeError:
            return False

    until(on_nav, "Down, Down, Down, Left, pressed during the change, end on Back")
    look.close()


@pytest.mark.parametrize("name", LOOKS)
def test_the_home_behind_the_setup_draws_nothing_but_its_ground(name, empty_api, empty):
    look = Look(empty_api, name, 1280, 800)
    until(lambda: opened(look))
    loaded(empty_api.screens.onboarding)
    until(lambda: whole(look.window) == 1.0 and look.window.findChild(QObject, "setupCover").property("opacity") == 0, "the card is fully up")
    settle(look.window)
    shot = look.window.grabWindow()
    look.close()
    for left, top, right, bottom in look.BESIDE_THE_CARD:
        lights = [[QColor(shot.pixel(x, y)).lightness() for x in range(left, right, 3)] for y in range(top, bottom, 3)]
        steps = [abs(a - b) for row in lights for a, b in pairwise(row)]
        steps += [abs(a - b) for above, below in pairwise(lights) for a, b in zip(above, below, strict=True)]
        assert max(steps) <= 6, f"nothing is drawn beside the card at {(left, top, right, bottom)}: a text or a tile has an edge"


@pytest.fixture
def patience(monkeypatch):
    """Asked for before `empty_api`: the card waits on the core for as long as the test says."""
    from universe_ui.screens import onboarding

    monkeypatch.setattr(onboarding, "PATIENCE_MS", 60_000, raising=False)


def sampled(window, api, frames):
    """Per frame drawn: how opaque the old screen's cover is, how whole the setup card is, and what the card says."""
    form = api.screens.onboarding

    def sample():
        cover = window.findChild(QObject, "setupCover")
        frames.append((cover.property("opacity") if cover is not None else 1.0, whole(window), form.title, form.loading, read(form, "ready")))

    window.frameSwapped.connect(sample)


def first_run_start_is_clean(frames, first_title):
    """Whenever the ground lets go, the card is whole and says the waiting title or the first step's, and it comes up once."""
    shown = [(card, title, loading) for cover, card, title, loading, _ in frames if cover < 0.99]
    assert [card for card, _, _ in shown if card < 0.99] == [], "the card is whole whenever the ground lets go: never the Home, never half a card"
    assert [t for _, t, loading in shown if t != (WELCOME if loading else first_title)] == [], "never a card with another step's title"
    up = [cover < 0.99 for cover, *_ in frames]
    assert [a for a, b in pairwise(up) if a and not b] == [], "the card comes up once"
    assert up[-1], "the card ends up shown"


@pytest.mark.parametrize("held", [False, True], ids=["fast core", "held core"])
@pytest.mark.parametrize("name", LOOKS)
def test_the_first_run_opens_on_the_ground_alone_then_on_its_first_step(name, held, patience, held_sources, empty_api, empty):
    gate, entered = held_sources
    QAccessible.setActive(True)
    form = empty_api.screens.onboarding
    frames = []
    if not held:
        gate.set()
    look = Look(empty_api, name, 1280, 800, watch=lambda window: sampled(window, empty_api, frames))
    if held:
        until(lambda: entered.is_set() and form.loading, "the core is asked and holds its answer")
        settle(look.window)
        assert not read(form, "ready")
        assert look.window.findChild(QObject, "setupCover").property("opacity") == 1.0
        assert lit_fraction(look.window.grabWindow(), look.window.color()) == 0, "the ground alone while the machine is looked at"
        form._wait.start(0)
        until(lambda: whole(look.window) == 1.0 and "onboardingPage" in focus_names(look.window), "the waiting card")
        page = look.page("onboardingPage")
        waiting = page.findChild(QObject, "setupTitle")
        before = (waiting.mapToScene(QPointF(0, 0)), waiting.property("text"))
        assert before[1] == WELCOME
        buttons = [n[1] for n in accessible_nodes(QAccessible.queryAccessibleInterface(look.window)) if not n[2] and n[0] == QAccessible.Role.Button]
        assert buttons and all(buttons), "every button of the waiting card says what it does"
        gate.set()
    until(lambda: not form.loading and focused(look) and look.window.findChild(QObject, "setupCover").property("opacity") == 0, "the first step is up")
    settle(look.window)
    if held:
        title = page.findChild(QObject, "setupTitle")
        assert title.mapToScene(QPointF(0, 0)) == before[0], "the card turns into the first step without moving"
    look.close()
    first_run_start_is_clean(frames, TITLES["look"])
    assert frames[0][0] == 1.0, "the very first frame is the ground"
    assert [ready for cover, _, _, _, ready in frames if cover < 0.99 and not ready] == [], "the ground holds until the card may show"


@pytest.mark.parametrize("name", looks_with(lambda look: look.EMPTY_HOME_ADDS))
def test_the_empty_home_has_one_way_to_add_a_game_and_one_to_add_a_store(name, empty_api, empty):
    QAccessible.setActive(True)
    empty_api.screens.onboarding.finish()
    look = Look(empty_api, name)
    settle(look.window)
    until(lambda: {"Add a game", "Add a store"} <= {n[1] for n in accessible_nodes(QAccessible.queryAccessibleInterface(look.window)) if not n[2]})
    shown = [n[1] for n in accessible_nodes(QAccessible.queryAccessibleInterface(look.window)) if not n[2] and n[0] == QAccessible.Role.Button]
    assert (shown.count("Add a game"), shown.count("Add a store")) == (1, 1)
    if not look.stacked:
        look.press(Qt.Key.Key_Up)
        look.press(Qt.Key.Key_Return)
        until(lambda: read(look.root, "subArgs").get("start") == "store", "Add a store opens the stores")
    if name == "ps5":
        tile = next(t for t in look.window.findChildren(QObject) if t.property("kind") is not None and t.property("icons") is not None)
        icons = read(tile, "icons")
        assert icons["store"] != icons["addstore"], "browsing the catalogue and signing in do not wear the same icon"
    look.close()


DEEP = "/run/media/player/Games-Disk/Universe/Installed/Windows/Prefixes/Games/Second-Library/Large-Games/Strategy/Turn-Based/Collection"


def drawn(item):
    """Every item under `item`, delegates of a Repeater or a list included."""
    return [item] + [below for child in item.childItems() for below in drawn(child)]


@pytest.fixture
def a_deep_default_folder(empty):
    empty.core._data["disks"] = [DISK]
    empty.core._config["paths"]["games_root"] = DEEP


def test_a_long_folder_loses_its_middle_not_its_end(a_deep_default_folder, look, empty_api, empty):
    form = empty_api.screens.onboarding
    until(lambda: opened(look) and steps_of(form) and not form.loading)
    for _ in range(6):
        if form.stepId == "folders":
            break
        form.next()
    assert form.stepId == "folders", steps_of(form)
    until(lambda: any(r["detail"] == DEEP for r in form.rows))
    settle(look.window)
    shown = until(lambda: [t for t in drawn(look.window.contentItem()) if t.property("text") == DEEP and t.property("visible")], "the path is drawn")
    middle = {t: QQmlExpression(QQmlEngine.contextForObject(t), t, "elide === Text.ElideMiddle").evaluate()[0] for t in shown}
    assert [t for t in shown if t.property("truncated") and not middle[t]] == [], "a path too long for its row is cut in the middle, or shown whole"


def button_named(iface, name):
    if iface.role() == QAccessible.Role.Button and iface.text(QAccessible.Text.Name) == name and not iface.state().invisible:
        return iface
    for i in range(iface.childCount()):
        if (child := iface.child(i)) is not None and (found := button_named(child, name)) is not None:
            return found
    return None


def click_button(look, name):
    """A left click in the middle of the button a screen reader finds under `name`."""
    iface = until(lambda: button_named(QAccessible.queryAccessibleInterface(look.window), name), f"no button {name}")
    QTest.mouseClick(look.window, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, look.window.mapFromGlobal(iface.rect().center()))


def test_the_mouse_moves_through_the_setup_by_its_buttons(look, empty_api, empty):
    QAccessible.setActive(True)
    form = empty_api.screens.onboarding
    until(lambda: opened(look) and steps_of(form) and not form.loading and form.stepId == "look")
    settle(look.window)
    click_button(look, "Continue")
    until(lambda: form.stepId == "games", "a click on Continue moves on")
    settle(look.window)
    click_button(look, "Back")
    until(lambda: form.stepId == "look", "a click on Back goes back")
    iface = button_named(QAccessible.queryAccessibleInterface(look.window), "Continue")
    QTest.mouseMove(look.window, look.window.mapFromGlobal(iface.rect().center()))
    until(lambda: empty_api.keys.mode == "mouse", "a hover is the mouse's")
    if look.name == "switch2":
        until(
            lambda: any(w.property("objectName") == "setupNavHover" and w.property("opacity") > 0 for w in drawn(look.window.contentItem())),
            "hover shows on the button under the mouse",
        )


def test_without_a_pad_the_hints_are_keys(empty_api, empty):
    assert empty_api.screens.controller.seen is False
    assert empty_api.keys.mode == "keyboard"
    assert empty_api.keys.labels["A"] and empty_api.keys.labels["B"]


@pytest.fixture
def offline(monkeypatch):
    """The fake machine starting off every network: asked for before the fake core, which reads it once."""
    monkeypatch.setenv("UNIVERSE_FAKE_NETWORK", "offline")


def test_an_offline_start_joins_a_network_first(offline, empty_api, empty):
    form = loaded(empty_api.screens.onboarding)
    assert [s["id"] for s in form.steps][:3] == ["look", "network", "games"], "the stores and the art need the internet: it comes first"
    form.next()
    until(lambda: [r for r in form.rows if r["key"] == "network"])
    rows = {r["ssid"]: r for r in form.rows if r["key"] == "network"}
    assert (rows["Home"]["saved"], rows["Home"]["active"], rows["Atelier"]["secured"], rows["Campus"]["joinable"]) == (True, False, True, False)
    assert {"cmd": "scan", "on": True} in empty.core.wifi.commands, "the card scans while the step is up"
    empty_api.screens.network.join("Home", "")
    until(lambda: next(r for r in form.rows if r.get("ssid") == "Home")["active"])
    form.next()
    assert form.stepId == "games"
    until(lambda: empty.core.wifi.commands[-1] == {"cmd": "scan", "on": False})


def test_wifi_switched_off_offers_its_switch(offline, empty_api, empty):
    empty.core.wifi.enabled = False
    form = loaded(empty_api.screens.onboarding)
    assert form.stepId == "look"
    form.next()
    assert form.stepId == "network"
    until(lambda: any(r["key"] == "wifi" for r in form.rows), "the switch shows once the card has read the radio")
    form.toggle(index_of(form, "wifi"))
    until(lambda: empty_api.screens.network.enabled)


@pytest.mark.parametrize("mode", ["", "none"])
def test_online_or_without_networkmanager_the_setup_starts_at_the_machine(monkeypatch, mode, app, xdg, tmp_path):
    from universe_ui.api import Api
    from universe_ui.fake_core import FIXTURE, FakeCore
    from universe_ui.screens.power import FAKE
    from universe_ui.universe_client import CoreClient

    monkeypatch.setenv("UNIVERSE_FAKE_NETWORK", mode)
    client = CoreClient(FakeCore(FIXTURE, tmp_path / "core"))
    api = Api(client, memory_path=str(tmp_path / "memory.json"), power_root=FAKE)
    try:
        assert loaded(api.screens.onboarding).steps[1]["id"] == "games"
    finally:
        api.shutdown()
        client.shutdown()


@pytest.fixture
def held_sources(empty, monkeypatch):
    gate, entered = threading.Event(), threading.Event()
    real = empty.core.sources

    def sources():
        entered.set()
        assert gate.wait(10), "sources was never released"
        return real()

    monkeypatch.setattr(empty.core, "sources", sources)
    yield gate, entered
    gate.set()


@pytest.fixture
def look(request, empty_api):
    """A look started on the empty library: the setup comes up over it."""
    shown = Look(empty_api, request.param)
    yield shown
    shown.close()


@pytest.fixture
def stores_signed_out(empty):
    """Asked for before `look`, so the setup reads the stores signed out."""
    signed_out(empty)


HELD = ("setupRows", "setupNav", "setupLooks")


def opened(look):
    root = look.root
    if look.stacked:
        return (top := root.property("topPage")) is not None and top.objectName() == "onboardingPage"
    return root.property("subOpen") is True and page_name(root.property("subSource")) == "onboardingPage"


def focused(look, *names):
    """Whether one of `setupLooks`, `setupNav` (Back and Continue) or `setupRows` has the focus."""
    page = look.root.property("topPage") if look.stacked else look.root
    # A closed page's items linger until deleted; only the live one can hold the focus.
    return page is not None and any(item.property("activeFocus") is True for name in names or HELD for item in page.findChildren(QObject, name))


def left(look):
    """The closed setup page is gone, with what it queued: a new one, or the window's end, comes after."""
    if look.stacked:
        until(lambda: not look.window.findChildren(QObject, "onboardingPage"), "the page has left")
    else:
        until(lambda: look.find("subLoader").property("active") is False, "the page has left")
    settle(look.window)


def reopen(look):
    left(look)
    look.open("pages/OnboardingPage.qml", {"setup": True})


def test_the_setup_in_each_look(stores_signed_out, held_sources, look, empty_api, empty, monkeypatch):
    form = empty_api.screens.onboarding
    gate, entered = held_sources
    until(lambda: entered.is_set() and opened(look) and form.loading)
    look.page("onboardingPage")
    marked, real_mark = [], empty.core.mark_onboarded

    def mark():
        marked.append(True)
        real_mark()

    monkeypatch.setattr(empty.core, "mark_onboarded", mark)
    for key in (Qt.Key.Key_Return, Qt.Key.Key_I):
        look.press(key)
        assert opened(look) and not empty.onboarded() and marked == []
    settle(look.window)
    assert form.loading and not form.rows, "nothing is said found before Universe has looked"
    look.press(Qt.Key.Key_Escape)
    question = look.setup_question()
    until(lambda: question.property("open"))
    look.press(Qt.Key.Key_Return)
    until(lambda: not question.property("open"))
    assert opened(look) and not empty.onboarded() and marked == []
    trace = FocusTrace(look.window)
    gate.set()
    until(lambda: not form.loading and focused(look))
    settle(look.window)
    assert trace.stop().foreign(*HELD) == []
    assert form.stepId == "look" and steps_of(form) == ["look", "games", "stores"]
    look.press(Qt.Key.Key_I)
    until(lambda: form.stepId == "games", "X moves on")
    look.press(Qt.Key.Key_Escape)
    until(lambda: form.stepId == "look" and opened(look), "B goes back a step, the setup stays")
    look.press(Qt.Key.Key_Escape)
    question = look.setup_question()
    until(lambda: question.property("open"), "B on the first step asks first")
    look.press(Qt.Key.Key_Return)
    until(lambda: not question.property("open") and opened(look) and not empty.onboarded(), "Keep going stays")
    look.press(Qt.Key.Key_Escape)
    look.press(look.SECOND)
    look.press(Qt.Key.Key_Return)
    until(lambda: empty.onboarded() is True and not opened(look), "Skip skips it")
    reopen(look)
    until(lambda: opened(look) and form.again and form.stepId == "games", "it runs again, without the look")
    look.press(Qt.Key.Key_Escape)
    until(lambda: not opened(look) and "onboardingPage" not in focus_names(look.window), "run again, B on its first step closes it without asking")
    left(look)


@pytest.mark.parametrize("look", ["reprise"], indirect=True)
def test_a_started_sign_in_cuts_no_line_beside_its_card(stores_signed_out, look, empty_api, empty):
    form = empty_api.screens.onboarding
    until(lambda: opened(look) and not form.loading and focused(look))
    for step in ("games", "stores"):
        look.press(Qt.Key.Key_I)
        until(lambda step=step: form.stepId == step)
    rows = look.find("setupRows")
    until(lambda: rows.property("activeFocus"))
    look.press(Qt.Key.Key_Return)
    until(lambda: form.rows[0]["key"] == "code")
    settle(look.window)
    assert look.find("loginCard").property("visible")

    def cut(item):
        own = [item.property("text")] if item.property("truncated") is True and item.property("text") and item.isVisible() else []
        return own + [text for child in item.childItems() for text in cut(child)]

    assert cut(rows) == []


def test_the_picture_picked_sets_the_look(look, empty_api, empty):
    form = empty_api.screens.onboarding
    until(lambda: opened(look) and not form.loading and form.stepId == "look")
    until(lambda: focused(look, "setupLooks"), "the pictures come first")
    order = list(form.looks)
    picked = next(name for name in order if name != look.name)
    assert empty_api.theme.current == look.name, "the look in use is the one lit"
    step = order.index(picked) - order.index(look.name)
    look.press(Qt.Key.Key_Right if step > 0 else Qt.Key.Key_Left, abs(step))
    look.press(Qt.Key.Key_Return)
    until(lambda: empty_api.theme.current == picked)
    look._root = None
    look.name = picked
    until(lambda: opened(look) and form.stepId == "look" and not form.loading, "the setup carries on in the look picked")
    assert empty_api.theme.takeLanding() == "", "not on Settings' Themes page"


def accessible_nodes(iface):
    nodes = [(iface.role(), iface.text(QAccessible.Text.Name), iface.state().invisible)]
    for i in range(iface.childCount()):
        if (child := iface.child(i)) is not None:
            nodes += accessible_nodes(child)
    return nodes


def the_setup_as_read(window):
    """What a screen reader finds under the setup page: the nodes of its subtree that are shown."""
    root = QAccessible.queryAccessibleInterface(window)
    for i in range(root.childCount()):
        child = root.child(i)
        if child is not None and child.text(QAccessible.Text.Name) == "First-run setup":
            return [n for n in accessible_nodes(child) if not n[2]]
    return []


def test_every_setup_control_is_named_for_a_screen_reader(look, empty_api, empty):
    QAccessible.setActive(True)
    form = empty_api.screens.onboarding
    until(lambda: opened(look) and not form.loading and form.stepId == "look")
    named = {QAccessible.Role.Button, QAccessible.Role.CheckBox, QAccessible.Role.RadioButton, QAccessible.Role.Heading}
    for step in ("look", "games"):
        until(lambda step=step: form.stepId == step)
        settle(look.window)
        first = "Universe" if step == "look" else form.rows[0]["label"]
        until(lambda first=first: first in {n[1] for n in the_setup_as_read(look.window)}, "the tree reads the step")
        nodes = the_setup_as_read(look.window)
        assert [n for n in nodes if n[0] in named and not n[1]] == [], "every control and the title says what it is"
        shown = {n[1] for n in nodes}
        if step == "look":
            assert {t["name"] for t in THEMES} <= shown
        else:
            assert {r["label"] for r in form.rows} <= shown, "a row is read by its label"
        assert {"Continue", "Add games"} & shown and {"Back", "Skip setup", "Skip Setup"} & shown
        look.press(Qt.Key.Key_I)


def test_the_setup_ends_on_the_home_with_the_first_game_found(look, empty_api, empty):
    form = empty_api.screens.onboarding
    until(lambda: opened(look) and not form.loading and form.stepId == "look")
    empty.core._source("epic")["logged_in"] = True
    form.load()
    until(lambda: not form.loading and steps_of(form) == ["look", "games"])
    look.press(Qt.Key.Key_I)
    until(lambda: form.stepId == "games" and focused(look, "setupNav"), "the games are ticked: Enter, on Continue, takes them")
    look.press(Qt.Key.Key_Return)
    until(lambda: not opened(look) and empty.onboarded() is True, "Add games ends the setup")
    page = look.home()
    until(
        lambda: not page.property("tileSelected") and (page.property("onAll") or page.property("currentGame") is not None),
        "Home, with a game selected, not a tile or an empty hero",
    )
    assert empty_api.allGames.count > 0
    games = [empty_api.allGames.get(i) for i in range(empty_api.allGames.count)]
    first = min(games, key=lambda g: (-g.property("releaseYear"), g.property("sortTitle").casefold()))
    until(
        lambda: page.property("currentGame") is not None and page.property("currentGame").property("id") == first.property("id"),
        "every look selects the same first game: the newest release, then A to Z",
    )


def test_the_hints_name_one_key_for_each_action(look, empty_api, empty):
    empty.core._source("epic")["logged_in"] = True
    form = empty_api.screens.onboarding
    until(lambda: opened(look) and not form.loading and form.stepId == "look")
    form.load()
    until(lambda: not form.loading and steps_of(form) == ["look", "games"])
    look.press(Qt.Key.Key_I)
    until(lambda: form.stepId == "games" and focused(look, "setupNav"))
    page = look.page("onboardingPage")

    def shown():
        return [(h["glyph"], h["label"]) for h in read(page, "hints") if h["glyph"]]

    until(shown)
    hints = shown()
    assert len({label for _, label in hints}) == len(hints), "the same action is never offered on two keys"
    assert ("A", form.nextLabel) in hints and not [g for g, _ in hints if g == "X"], "Enter is Continue, and a keyboard has no X to say"
    look.press(Qt.Key.Key_Left)
    until(lambda: ("A", "Back") in shown() or any(g == "A" and label.startswith(("Back", "Skip")) for g, label in shown()))
    assert not [g for g, _ in shown() if g == "X"]


def test_nothing_found_gives_three_choices_in_each_look(look, empty_api, empty):
    empty.core._data["discover"]["launchers"] = []
    empty.core._data["sources"] = []
    form = empty_api.screens.onboarding
    until(lambda: opened(look) and not form.loading)
    form.load()
    until(lambda: not form.loading)
    look.press(Qt.Key.Key_I)
    until(lambda: form.stepId == "empty" and focused(look, "setupRows"))
    assert [r["choice"] for r in form.rows] == ["file", "roms", "store"]
    activate(look.page("onboardingPage"), form.rows, choice="file")
    until(lambda: empty.onboarded() is True and not opened(look), "the setup gives way to the Add page")
    assert look.page("addGamePage")


@pytest.mark.parametrize("answer", ["b", "keep going", "skip"])
def test_the_skip_question_keeps_the_focus_when_the_machine_is_read(held_sources, look, empty_api, empty, answer):
    form = empty_api.screens.onboarding
    gate, entered = held_sources
    until(lambda: entered.is_set() and opened(look) and form.loading)
    look.press(Qt.Key.Key_Escape)
    question = look.setup_question()
    until(lambda: question.property("open"))
    trace = FocusTrace(look.window)
    gate.set()
    until(lambda: not form.loading and form.stepId == "look")
    settle(look.window)
    settle(look.window)
    assert question.property("open")
    assert trace.stop().foreign(question.objectName()) == [], "the focus stays on the question while the steps come in"
    if answer == "skip":
        look.press(look.SECOND)
        look.press(Qt.Key.Key_Return)
        until(lambda: empty.onboarded() is True and not opened(look), "Skip skips it")
        return
    look.press(Qt.Key.Key_Escape if answer == "b" else Qt.Key.Key_Return)
    until(lambda: not question.property("open"))
    until(lambda: focused(look), "back on the setup")
    assert opened(look) and not empty.onboarded()


@pytest.mark.parametrize("look", ["reprise"], indirect=True)
def test_the_power_question_over_the_reprise_setup_keeps_the_focus_when_the_machine_is_read(held_sources, look, empty_api):
    form = empty_api.screens.onboarding
    gate, entered = held_sources
    until(lambda: entered.is_set() and form.loading)
    look.page("onboardingPage")
    invoke(look.root, "askPower")
    question = look.dialog()
    until(lambda: question.property("open"))
    trace = FocusTrace(look.window)
    gate.set()
    until(lambda: not form.loading and form.stepId == "look")
    settle(look.window)
    settle(look.window)
    assert trace.stop().foreign("confirm") == [], "the steps land under the question, as they do while the page still loads"
    look.press(Qt.Key.Key_Escape)
    until(lambda: not question.property("open"))
    until(lambda: focused(look), "and take the focus back once it closes")


def test_the_offline_setup_joins_a_network_in_each_look(offline, look, empty_api, empty):
    form = empty_api.screens.onboarding
    until(lambda: opened(look) and not form.loading and form.stepId == "look")
    look.press(Qt.Key.Key_I)
    until(lambda: form.stepId == "network")
    until(lambda: any(r.get("ssid") == "Atelier" for r in form.rows))
    activate(look.page("onboardingPage"), form.rows, key="network", ssid="Atelier")
    sheet = look.find("textSheet")
    until(lambda: sheet.property("open") is True and sheet.property("secret") is True)
    sheet.setProperty("text", PASSWORD)
    look.press(look.SUBMIT)
    until(lambda: empty_api.screens.network.ssid == "Atelier")
    until(lambda: next(r for r in form.rows if r.get("ssid") == "Atelier")["active"], "the step shows it joined")


def test_a_pad_alone_types_into_the_setups_text_sheet(offline, look, empty_api, empty):
    from universe_ui.gamepad import post_key

    def pad(key):
        for pressed in (True, False):
            post_key(key, pressed, window=look.window, source="pad")
        settle(look.window)

    form = empty_api.screens.onboarding
    until(lambda: opened(look) and not form.loading and form.stepId == "look")
    look.press(Qt.Key.Key_I)
    until(lambda: form.stepId == "network")
    until(lambda: any(r.get("ssid") == "Atelier" for r in form.rows))
    activate(look.page("onboardingPage"), form.rows, key="network", ssid="Atelier")
    sheet = look.find("textSheet")
    until(lambda: sheet.property("open") is True)
    settle(look.window)
    for key in (Qt.Key.Key_Return, Qt.Key.Key_Right, Qt.Key.Key_Return):
        pad(key)
    assert len(sheet.property("text")) == 2, "A on the on-screen keys types, the d-pad moves between them"


@pytest.mark.parametrize(
    ("empty_api", "connected"),
    [(True, "intro"), (False, "load"), (False, "loaded"), (False, "imported")],
    ids=["intro", "load", "loaded", "imported"],
    indirect=["empty_api"],
)
def test_a_new_controller_waits_until_the_setup_closes(held_sources, look, empty_api, empty, connected):
    from universe_ui.screens.controller import FakeWatcher

    form = empty_api.screens.onboarding
    gate, entered = held_sources
    controller = empty_api.screens.controller
    offers = record(controller.walkOffered)
    watcher = FakeWatcher("8bitdo-pro-3")
    if connected == "intro":
        assert empty_api.boot.running
        controller.start(watcher)
        settle(look.window)
        look.press(Qt.Key.Key_Return)
        until(lambda: not empty_api.boot.running, "a press skips the intro")
    until(lambda: opened(look) and entered.is_set() and form.loading)
    if connected in ("loaded", "imported"):
        gate.set()
        until(lambda: not form.loading)
    if connected == "imported":
        empty.core.add_game({"runner": "native", "exe": "/bin/true", "title": "Imported"})
        empty.libraryChanged.emit([])
        until(lambda: empty_api.allGames.count > 0, "a game comes in on the open setup: it is no longer due")
    if connected != "intro":
        controller.start(watcher)
    settle(look.window)
    assert not look.dialog().property("open"), "the controller offer must not cover setup"
    assert offers == [] and not controller.walking and controller.learning == ""
    empty_api.home.guide(True)
    empty_api.home.guide(False)
    look.press(Qt.Key.Key_F1)
    settle(look.window)
    assert opened(look) and offers == [], "HOME and Start leave the setup up"
    assert connected == "imported" or not empty.onboarded()
    watcher.emit(watcher.device())
    look.press(Qt.Key.Key_Escape)
    look.press(look.SECOND)
    look.press(Qt.Key.Key_Return)
    until(lambda: not opened(look) and look.dialog().property("open"))
    assert [family for family, _ in offers] == ["8bitdo-pro-3"]
    gate.set()
    look.press(Qt.Key.Key_Escape)
    until(lambda: not look.dialog().property("open"))
    assert not controller.walking
    watcher.emit(watcher.device())
    settle(look.window)
    assert len(offers) == 1 and not look.dialog().property("open")


@pytest.mark.parametrize("empty_api", [True], indirect=True)
def test_a_controller_held_through_the_intro_is_offered_when_games_came_instead(look, empty_api, empty):
    from universe_ui.screens.controller import FakeWatcher

    controller = empty_api.screens.controller
    offers = record(controller.walkOffered)
    assert empty_api.boot.running
    controller.start(FakeWatcher("8bitdo-pro-3"))
    settle(look.window)
    assert offers == []
    empty.core.add_game({"runner": "native", "exe": "/bin/true", "title": "Late"})
    empty.libraryChanged.emit([])
    until(lambda: empty_api.allGames.count > 0)
    look.press(Qt.Key.Key_Return)
    until(lambda: not empty_api.boot.running, "a press skips the intro")
    until(lambda: offers and look.dialog().property("open"), "no setup to wait for: the offer comes")
    assert not opened(look) and empty.onboarded() is True
    assert [family for family, _ in offers] == ["8bitdo-pro-3"]
