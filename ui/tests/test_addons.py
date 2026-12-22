import threading

import pytest
from looks import current_row, held_notices, invoke, read, theme_rows
from PySide6.QtCore import Qt
from uitest import until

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
    """The confirmation `ask` is shown, then accepted."""
    dialog = look.question(look.page("formPage"))
    until(lambda: dialog.property("open") is True, "a confirmation first")
    assert read(dialog, look.DIALOG_TEXT) == ask["message"]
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
    assert listed(api, ident)["trust"] in ask["detail"], "who wrote it and what it may do, before installing"
    assert name in ask["message"]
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
    fake.core.extension_install("now-playing", True)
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
    fake.core.extension_install("https://example.org/dl/lights.tar.gz", True)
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
    fake.core.extension_install("now-playing", True)
    fake.core.withdrawn["now-playing"] = "it posted games you hid"
    held, _ = held_notices(look.engine)
    api.screens.addons.sweep()
    until(lambda: "Now Playing" in str(held()), "a notice says so")
    get_more(look, "module")
    until(lambda: any(r.get("addon") == "now-playing" and r["display"] == "Withdrawn" for r in api.screens.store.rows), "it stays, turned off, never deleted")
    opened(look, "now-playing")
    assert offered(api) == ["remove"]
    assert "it posted games you hid" in api.screens.addon.info["warning"]


def test_an_add_on_for_another_universe_is_listed_and_offers_nothing(api, fake):
    addons = api.screens.addons
    addons.load()
    until(lambda: addons.listing is not None)
    assert listed(api, "arcade-vault")["incompatible"]
    assert addons.actions("arcade-vault") == [], "it cannot be installed"
