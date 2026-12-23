import http.server
import os
import threading

import layout
import pytest
from looks import Look, current_row, held_notices, invoke, items, read, settle, theme_rows
from PySide6.QtCore import Qt
from PySide6.QtGui import QImage
from PySide6.QtQml import QQmlEngine, QQmlExpression
from PySide6.QtTest import QTest
from uitest import record, until

from universe_ui.api import Api, Memory

# QML's Text.PlainText and Text.StyledText.
PLAIN, STYLED = 0, 4
KINDS = {"module": "modules", "source": "sources", "theme": "themes"}


def listed(api, ident):
    return next((r for r in api.screens.addons.listing["extensions"] if r["id"] == ident), None)


def get_more(look, kind):
    """Settings › `kind`'s "Get more…" row picked: the add-ons page."""
    api, page = look.api, look.settings(KINDS[kind])
    if kind == "theme":
        at, row = until(lambda: next(((i, r) for i, r in enumerate(theme_rows(page)) if r.get("key") == "more"), None), "Themes ends its look on Get more…")
    else:
        form = api.screens.modules if kind == "module" else api.screens.sourceList
        until(lambda: form.rows and form.rows[-1]["key"] == "more", "the list ends on Get more…")
        at, row = len(form.rows) - 1, form.rows[-1]
    assert row["addons"] == kind
    invoke(page, "activate", at, {"key": "more", "addons": kind})
    return look.page("formPage")


def pick(look, **want):
    """The cursor walked down the shown page to the row holding `want`, then A."""
    page = until(lambda: (p := look.page("formPage")) is not None and current_row(p) and p, "no row under the cursor")
    for _ in range(30):
        if all(current_row(page).get(k) == v for k, v in want.items()):
            look.press(Qt.Key.Key_Return)
            return
        look.press(Qt.Key.Key_Down)
    raise AssertionError(f"no row holds {want}: {[r.get('addon') or r.get('do') for r in read(look.page('formPage'), 'form').property('rows')]}")


def offered(api):
    return [r["do"] for r in api.screens.addon.rows if "do" in r]


def answered(look, ask):
    """The confirmation `ask` is shown on its no, then accepted."""
    dialog = look.question(look.page("formPage"))
    until(lambda: dialog.property("open") is True, "a confirmation first")
    assert read(dialog, look.DIALOG_TEXT) == ask["message"]
    assert dialog.property("index") == 0, "opened on Cancel"
    look.press(Qt.Key.Key_Right if look.stacked else Qt.Key.Key_Down)
    until(lambda: dialog.property("index") == 1)
    look.press(Qt.Key.Key_Return)
    until(lambda: dialog.property("open") is False)


def opened(look, ident):
    """The add-on `ident`'s own page, from the list shown."""
    pick(look, addon=ident)
    until(lambda: current_row(look.page("formPage")).get("addon") == ident and "do" in current_row(look.page("formPage")), f"{ident}'s page")


@pytest.mark.slow
@pytest.mark.parametrize("kind", ["module", "source", "theme"])
def test_get_more_opens_the_list_then_the_page_of_one_which_installs_after_a_confirmation(look, api, fake, kind):
    addons = api.screens.addons
    store = get_more(look, kind)
    until(lambda: current_row(store).get("key") == "addon", "the list lands, on the kind's section")
    ident, name = {"module": ("now-playing", "Now Playing"), "source": ("jam-games", "Jam Games"), "theme": ("midnight", "Midnight")}[kind]
    assert current_row(store)["addon"] in [r["id"] for r in addons.listing["extensions"] if r["kind"] == kind]
    opened(look, ident)
    assert offered(api) == ["install"]
    ask = addons.confirm(ident, "install")
    assert (ask["kind"], ask["origin"], ask["runsAsYou"]) == (kind, "registry", True)
    trust, *who = ask["detail"].split("\n")
    assert trust == listed(api, ident)["trust"] and listed(api, ident)["by"] in who, "what it may do on its own line, then who wrote it"
    assert name in ask["message"]
    pick(look, do="install")
    until(lambda: look.question(look.page("formPage")).property("open") is True)
    look.press(Qt.Key.Key_Return)
    until(lambda: look.question(look.page("formPage")).property("open") is False)
    assert offered(api) == ["install"], "A pressed once more by habit installs nothing"
    pick(look, do="install")
    answered(look, ask)
    until(lambda: offered(api) == ["remove"], "the page says it is installed")
    assert all(r["wraps"] for r in api.screens.addon.rows if r["type"] == "info"), "a plain fact is not drawn as a failed check"
    if kind == "theme":
        until(lambda: any(t["id"] == ident and not t["unavailable"] for t in api.theme.themes), "the installed theme joins the looks")
    look.press(Qt.Key.Key_Escape)
    until(lambda: current_row(look.page("formPage")).get("addon") == ident and "do" not in current_row(look.page("formPage")), "back on the list, on its row")
    assert current_row(look.page("formPage"))["display"].startswith("Installed")


@pytest.mark.slow
def test_an_open_list_takes_the_index_when_it_lands_and_says_when_it_is_the_last_seen_one(look, api, fake, monkeypatch):
    gate, listing = threading.Event(), fake.core.extensions

    def held():
        gate.wait(5)
        return listing()

    monkeypatch.setattr(fake.core, "extensions", held)
    store = get_more(look, "module")
    until(lambda: current_row(store).get("key") == "loading")
    gate.set()
    until(lambda: current_row(look.page("formPage")).get("key") == "addon", "the open list takes it")
    assert api.screens.store.info["meta"] == ""

    fake.core.index_offline = True
    api.screens.addons._fetch()
    until(lambda: api.screens.store.info["meta"] != "", "offline, it says the list is the last seen one")
    assert current_row(look.page("formPage")).get("key") == "addon", "and still shows it"

    monkeypatch.setattr(fake.core, "extensions", lambda: {"index": {"url": "", "error": "offline", "stale": False}, "extensions": []})
    api.screens.addons._fetch()
    until(lambda: current_row(look.page("formPage")).get("key") == "retry", "never seen, only trying again is offered")
    monkeypatch.setattr(fake.core, "extensions", listing)
    fake.core.index_offline = False
    look.press(Qt.Key.Key_Return)
    until(lambda: current_row(look.page("formPage")).get("key") == "addon")


@pytest.mark.slow
def test_an_update_waits_on_its_row_and_runs_from_its_page(look, api, fake):
    fake.core.extension_install("now-playing", "*")
    fake.core._extensions["now-playing"]["version"] = "1.0.0"
    store = get_more(look, "module")
    until(lambda: any(r.get("addon") == "now-playing" and r["display"] == "Update 1.2.0" for r in api.screens.store.rows), "the list shows the update")
    assert store is not None
    opened(look, "now-playing")
    assert offered(api) == ["update", "remove"]
    ask = api.screens.addons.confirm("now-playing", "update")
    pick(look, do="update")
    answered(look, ask)
    until(lambda: offered(api) == ["remove"] and listed(api, "now-playing")["installed_version"] == "1.2.0")


@pytest.mark.slow
def test_a_link_whose_file_changed_asks_before_replacing_it_and_removes_from_its_page(look, api, fake):
    addons = api.screens.addons
    fake.core.extension_install("https://example.org/dl/lights.tar.gz", "*")
    fake.core.changed_links["lights.tar.gz"] = "2.0.0"
    store = get_more(look, "module")
    until(lambda: any(r.get("addon") == "lights.tar.gz" for r in api.screens.store.rows))
    assert store is not None
    opened(look, "lights.tar.gz")
    assert offered(api) == ["check", "remove"]
    pick(look, do="check")
    until(lambda: offered(api) == ["replace", "remove"], "the change found, replacing is offered")
    assert listed(api, "lights.tar.gz")["installed_version"] == "1.0.0", "nothing replaced yet"
    ask = addons.confirm("lights.tar.gz", "replace")
    pick(look, do="replace")
    answered(look, ask)
    until(lambda: listed(api, "lights.tar.gz")["installed_version"] == "2.0.0")
    until(lambda: offered(api) == ["check", "remove"])
    ask = addons.confirm("lights.tar.gz", "remove")
    pick(look, do="remove")
    answered(look, ask)
    until(lambda: listed(api, "lights.tar.gz") is None, "removed, it is gone")


@pytest.mark.slow
def test_a_withdrawn_add_on_is_turned_off_with_a_notice(look, api, fake):
    fake.core.extension_install("now-playing", "*")
    fake.core.withdrawn["now-playing"] = "it posted games you hid"
    held, _ = held_notices(look.engine)
    fake.core.enable_module("now-playing", True)
    api.screens.addons._fetch()
    until(lambda: "it posted games you hid" in str(held()), "a notice says so, and why")
    get_more(look, "module")
    until(lambda: any(r.get("addon") == "now-playing" and r["display"] == "Withdrawn" for r in api.screens.store.rows), "it stays, turned off, never deleted")
    opened(look, "now-playing")
    assert offered(api) == ["remove"]
    assert "it posted games you hid" in api.screens.addon.info["warning"]
    fake.enableModule("now-playing", True)
    assert not next(m for m in fake.core.modules() if m["id"] == "now-playing")["enabled"], "it cannot be turned on again"


@pytest.mark.slow
def test_a_look_withdrawn_with_a_feature_and_a_store_is_one_message_that_outlives_the_look(fake, rendered_looks, tmp_path):
    gone = {"midnight", "now-playing", "jam-games"}
    for ident in gone:
        fake.core.extension_install(ident, "*")
    api = started_on(fake, "midnight", tmp_path)
    shown = Look(api, "reprise")
    try:
        api.theme.set("midnight")
        settle(shown.window)
        fake.core.withdrawn.update(dict.fromkeys(gone, "it read your keys"))
        api.home._shown = "game"
        api.home.changed.emit()
        api.screens.addons.sweep()
        until(lambda: api.theme.current == "reprise", "back on the built-in look")
        held, _ = held_notices(shown.engine)
        settle(shown.window)
        assert not [m for m in held() if m["error"]], "nothing is said behind a game"
        assert {r["id"] for r in fake.core.extension_sweep()} == gone, "so nothing is told"
        api.home._shown = "launcher"
        api.home.changed.emit()
        until(lambda: [m["key"] for m in held() if m["error"]] == ["withdrawn"], "one message")
        if shots := os.environ.get("UNIVERSE_TEST_SHOTS"):
            settle(shown.window)
            QTest.qWait(500)
            shown.window.grabWindow().save(f"{shots}/after-withdrawn-notice.png")
        assert all(fake.core._extensions[i]["name"] in held()[0]["text"] for i in gone), "it names them all"
        until(lambda: not fake.core.extension_sweep(), "shown, it is told")
        assert held(), "and stays its time"
    finally:
        shown.close()
        api.shutdown()


def started_on(fake, theme, tmp_path):
    memory = Memory(str(tmp_path / "memory.json"))
    memory.set("theme", theme)
    return Api(fake, memory_path=str(tmp_path / "memory.json"))


def test_a_theme_known_withdrawn_is_never_loaded_even_offline(fake, rendered_looks, tmp_path):
    fake.core.extension_install("midnight", "*")
    fake.core.withdrawn["midnight"] = "it read your keys"
    fake.core.extension_sweep()
    fake.core.index_offline = True
    api = started_on(fake, "midnight", tmp_path)
    try:
        assert api.theme.current == "reprise"
        assert "it read your keys" in api.theme.takeNotice()
    finally:
        api.shutdown()


@pytest.mark.parametrize("told", [False, True], ids=["learned here", "learned by another app"])
def test_a_theme_found_withdrawn_while_on_screen_gives_way_to_the_built_in_look(fake, rendered_looks, tmp_path, monkeypatch, told):
    fake.core.extension_install("midnight", "*")
    gate, sweep = threading.Event(), fake.core.extension_sweep

    def held(launched=False):
        gate.wait(5)
        return sweep(launched)

    monkeypatch.setattr(fake.core, "extension_sweep", held)
    api = started_on(fake, "midnight", tmp_path)
    try:
        assert api.theme.current == "midnight", "the start waits on no network"
        fake.core.withdrawn["midnight"] = "it read your keys"
        if told:
            sweep()
            fake.core.extension_told(["midnight"])
        gate.set()
        until(lambda: api.theme.current == "reprise", "back on the built-in look")
        said = api.theme.takeNotice(), api.screens.addons.withdrawal
        assert ["it read your keys" in text for text in said] == [told, not told], "said once, whoever learned it"
    finally:
        gate.set()
        api.shutdown()


def test_a_launch_reads_a_list_of_withdrawals_hours_old_again(api, fake):
    fake.core.extension_install("now-playing", "*")
    fake.core.enable_module("now-playing", True)
    fake.core.extension_sweep()
    fake.core.withdrawn["now-playing"] = "it posted games you hid"

    def on():
        return next(m for m in fake.core.modules() if m["id"] == "now-playing")["enabled"]

    def played(ident):
        ended = record(fake.sessionEnded)
        fake.launch(ident, "DP-1")
        until(fake.core.current)
        fake.stop(fake.core.current()["session_id"])
        until(lambda: ended)

    game = "control"
    played(game)
    assert on(), "a list read just now is not read again"
    fake.core.index_read_at = 0
    played(game)
    until(lambda: "it posted games you hid" in api.screens.addons.withdrawal, "the player is told")
    assert not on()


@pytest.mark.slow
def test_an_entry_that_changed_since_the_question_is_not_installed(look, api, fake):
    get_more(look, "module")
    opened(look, "now-playing")
    ask = api.screens.addons.confirm("now-playing", "install")
    pick(look, do="install")
    entry = next(e for e in fake.core._index if e["id"] == "now-playing")
    entry.update(version="6.6.6", author="Somebody Else")
    answered(look, ask)
    until(lambda: listed(api, "now-playing")["version"] == "6.6.6", "the page shows what it is now")
    assert offered(api) == ["install"] and not listed(api, "now-playing")["installed"]
    ask = api.screens.addons.confirm("now-playing", "install")
    assert "Somebody Else" in ask["detail"]
    pick(look, do="install")
    answered(look, ask)
    until(lambda: listed(api, "now-playing")["installed_version"] == "6.6.6")


@pytest.mark.slow
def test_an_update_whose_author_is_no_longer_named_asks_one_question_about_it(look, api, fake):
    fake.core.extension_install("now-playing", "*")
    fake.core._extensions["now-playing"]["version"] = "1.0.0"
    entry = next(e for e in fake.core._index if e["id"] == "now-playing")
    was, entry["author"] = entry["author"], ""
    get_more(look, "module")
    opened(look, "now-playing")
    ask = api.screens.addons.confirm("now-playing", "update")
    assert was in ask["detail"], "it says who it was by"
    pick(look, do="update")
    answered(look, ask)
    until(lambda: offered(api) == ["remove"] and listed(api, "now-playing")["installed_version"] == "1.2.0", "one yes is enough")


@pytest.mark.slow
def test_an_authors_words_stay_plain_text_and_fetch_nothing(look, api, fake):
    """Straight into the look, past the core that already cleans them: a look holds on its own."""
    asked = []

    class Counts(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            asked.append(self.path)
            self.send_error(404)

        def log_message(self, *args):
            pass

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Counts)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    evil = f"<b>Ada</b><img src='http://127.0.0.1:{server.server_port}/x.png'><!--"
    entry = {**next(e for e in fake.core._index if e["id"] == "now-playing"), "id": "evil", "name": evil, "author": evil, "description": evil, "license": evil}
    fake.core._index.insert(0, entry)
    seen = set()

    def plain():
        for item in items(look.window.contentItem()):
            if not item.inherits("QQuickText") or "Ada" not in item.property("text") or not item.isVisible():
                continue
            text, drawn = item.property("text"), QQmlExpression(QQmlEngine.contextForObject(item), item, "textFormat + 0").evaluate()[0]
            escaped = drawn == STYLED and "<b>Ada" not in text and "<img" not in text
            assert drawn == PLAIN or escaped, f"{item.objectName() or item} reads {text!r} as {drawn}"
            seen.add(text)

    try:
        get_more(look, "module")
        until(lambda: any(r.get("addon") == "evil" for r in api.screens.store.rows))
        settle(look.window)
        plain()
        opened(look, "evil")
        settle(look.window)
        plain()
        pick(look, do="install")
        dialog = look.question(look.page("formPage"))
        until(lambda: dialog.property("open") is True)
        trust = listed(api, "evil")["trust"]
        until(lambda: plain() or any(trust in t.split("\n") for t in seen), "the trust line stands whole on its own")
        look.press(Qt.Key.Key_Escape)
        until(lambda: dialog.property("open") is False)
        fake.core.extension_install("evil", "*")
        fake.core.withdrawn["evil"] = evil
        api.screens.addons._fetch()
        until(lambda: api.screens.addon.info.get("warning"))
        settle(look.window)
        plain()
        assert asked == [], "nothing is fetched by looking"
    finally:
        server.shutdown()


def test_an_add_on_for_another_universe_is_listed_and_offers_nothing(api, fake):
    addons = api.screens.addons
    addons.load()
    until(lambda: addons.listing is not None)
    assert listed(api, "arcade-vault")["incompatible"]
    assert addons.actions("arcade-vault") == [], "it cannot be installed"


@pytest.mark.slow
@pytest.mark.parametrize("lacks", ["homepage", "screenshot"])
def test_a_page_asks_to_scan_only_beside_a_code_and_keeps_a_tall_picture_in_its_card(look, api, fake, tmp_path, monkeypatch, lacks):
    tall = QImage(300, 2400, QImage.Format.Format_RGB32)
    tall.fill(0xA03050)
    assert tall.save(str(tmp_path / "tall.png"))
    monkeypatch.setattr(fake.core, "extension_picture", lambda url: str(tmp_path / "tall.png"))
    next(e for e in fake.core._index if e["id"] == "midnight").update({"homepage": "https://example.org/midnight", lacks: ""})
    get_more(look, "theme")
    opened(look, "midnight")
    card = until(lambda: next((i for i in items(look.window.contentItem()) if i.objectName() == "loginCard" and i.isVisible()), None))
    picture, scan = (next(i for i in items(card) if i.objectName() == name) for name in ("addonPicture", "scanLine"))
    if lacks == "screenshot":
        assert scan.isVisible() and not picture.isVisible()
        return
    until(lambda: picture.property("paintedHeight") > 0)
    assert not scan.isVisible(), "no code to scan"
    settle(look.window)
    inside = card.mapRectToScene(card.boundingRect())
    assert inside.contains(picture.mapRectToScene(picture.boundingRect())), "the picture stays in its card"
    assert look.window.contentItem().boundingRect().contains(inside), "and the card on the screen"


@pytest.mark.slow
def test_a_long_name_with_no_space_stays_inside_the_page_and_the_install_question(look, api, fake):
    entry = {**next(e for e in fake.core._index if e["id"] == "now-playing"), "id": "long", "name": "Wunderbar" * 6 + "Module"}
    assert len(entry["name"]) == 60, "as long as the core lets one through"
    fake.core._index.insert(0, entry)
    get_more(look, "module")
    opened(look, "long")
    pick(look, do="install")
    until(lambda: look.question(look.page("formPage")).property("open") is True)
    layout.calm(look.window)
    loose = [f for f in layout.check(look.window, look.WEIGHTS) if "Wunderbar" in " ".join(f.items) and f.kind != "elided"]
    assert not loose, loose
