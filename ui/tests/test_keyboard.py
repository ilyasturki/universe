import pytest
from looks import LOOKS, activate, invoke, items, read
from PySide6.QtCore import QCoreApplication, QPoint, Qt
from PySide6.QtGui import QKeyEvent
from PySide6.QtTest import QTest
from uitest import pump, until

from universe_ui.api import GLYPH_ACTIONS, KEYS
from universe_ui.gamepad import post_key

stacked = pytest.mark.parametrize("look", ["ps5", "steam", "switch2", "wiiu", "ps3"], indirect=True)


def type_keys(look, text):
    for ch in text:
        QTest.keyClick(look.window, ch)


def offered(look, page=None, keyed=True):
    """The glyphs the hints and the on-screen keys wear: under a keyboard or a mouse a key's name each, under a pad its buttons."""
    drawn = [
        i for i in items(page or look.window.contentItem()) if i.property("glyph") and i.property("keyed") is not None and i.isVisible() and i.opacity() > 0
    ]
    assert {i.property("keyed") for i in drawn} == {keyed}
    return [i.property("glyph") for i in drawn]


def values(layout, row):
    return "".join(k["value"] for k in layout["rows"][row])


def shifts(layout, row):
    return "".join(k["shift"] for k in layout["rows"][row])


def test_the_rows_are_the_physical_keyboards():
    from universe_ui import keyboard

    fr = keyboard.rows("fr")
    assert fr["name"] == "fr"
    assert values(fr, "AD") == "azertyuiop$" and shifts(fr, "AD") == "AZERTYUIOP£", "the dead ^ is left out"
    assert values(fr, "AC") == "qsdfghjklmù*" and shifts(fr, "AC") == "QSDFGHJKLM%µ"
    assert values(fr, "AB") == "wxcvbn,;:!" and shifts(fr, "AB") == "WXCVBN?./§"
    assert values(fr, "AE") == "1234567890)=" and shifts(fr, "AE") == "&é\"'(-è_çà°+", "the digits lead the number row, the layout's own level on shift"
    us = keyboard.rows("us")
    assert values(us, "AD") == "qwertyuiop[]" and values(us, "AE") == "1234567890-=" and shifts(us, "AE") == "!@#$%^&*()_+"
    bepo = keyboard.rows("fr", "bepo")
    assert bepo["name"] == "fr:bepo" and values(bepo, "AD") == "bépoèvdljzw"
    unknown = keyboard.rows("nope")
    assert unknown["name"] == "nope" and values(unknown, "AD") == "qwertyuiop[]" and shifts(unknown, "AB") == "ZXCVBNM<>?", "an unknown layout shows qwerty"


def test_the_keys_carry_the_sessions_layout(fake, tmp_path, monkeypatch):
    from universe_ui.api import Api
    from universe_ui.screens.power import FAKE

    monkeypatch.setenv("XKB_DEFAULT_LAYOUT", "fr,us")
    monkeypatch.setenv("XKB_DEFAULT_VARIANT", ",")
    api = Api(fake, memory_path=str(tmp_path / "memory.json"), power_root=FAKE)
    try:
        layout = api.keys.layout
        assert layout["name"] == "fr" and layout["rows"]["AD"][0] == {"value": "a", "shift": "A"}
    finally:
        api.shutdown()


def test_kdes_layout_is_the_users_over_the_systems_and_the_environments(tmp_path, monkeypatch):
    import universe_core

    for name in ("HYPRLAND_INSTANCE_SIGNATURE", "SWAYSOCK", "NIRI_SOCKET"):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv("XKB_DEFAULT_LAYOUT", "us")
    monkeypatch.setenv("XDG_CURRENT_DESKTOP", "KDE")
    for scope, name in (("user", "XDG_CONFIG_HOME"), ("system", "XDG_CONFIG_DIRS")):
        (tmp_path / scope).mkdir()
        monkeypatch.setenv(name, str(tmp_path / scope))
    core = universe_core.Core()
    (tmp_path / "system" / "kxkbrc").write_text("[Layout]\nLayoutList=fr\n")
    assert core.keyboard_layout() == {"layout": "fr", "variant": ""}
    (tmp_path / "user" / "kxkbrc").write_text("[Layout]\nLayoutList=ch,us\nVariantList=fr,\n")
    assert core.keyboard_layout() == {"layout": "ch", "variant": "fr"}


@stacked
def test_a_text_sheet_takes_what_a_keyboard_types(look):
    invoke(look.root, "prompt", {"title": "Name", "value": "a"}, None)
    sheet = look.find("textSheet")
    until(lambda: sheet.property("open") is True)
    type_keys(look, "i fqe")
    assert sheet.property("text") == "ai fqe", "the letters that are buttons elsewhere are typed"
    look.press(Qt.Key.Key_Backspace)
    assert sheet.property("text") == "ai fq"
    look.press(Qt.Key.Key_Return)
    until(lambda: sheet.property("open") is False, "Enter is done")
    invoke(look.root, "prompt", {"title": "Port", "value": "1", "numeric": True}, None)
    until(lambda: sheet.property("open") is True)
    type_keys(look, "i2")
    assert sheet.property("text") == "12", "a number takes its digits alone"
    look.press(Qt.Key.Key_Escape)
    until(lambda: sheet.property("open") is False, "Esc leaves it at once")


@stacked
def test_the_searches_take_what_a_keyboard_types(look, api):
    pages = ["SettingsSearchPage", *(["SearchPage"] if look.name in ("ps5", "steam") else [])]
    for name in pages:
        page = look.open(f"pages/{name}.qml")
        until(lambda: api.screens.search.ready)
        api.screens.search.query = ""
        type_keys(look, "theme q")
        look.press(Qt.Key.Key_Backspace, 2)
        assert api.screens.search.query == "theme"
        until(lambda: api.screens.search.count > 0)
        shown = ["A", "B", "Tab"] if name == "SearchPage" else ["A", "B"]
        until(lambda shown=shown: sorted(offered(look)) == shown, "a key for the hits and one to leave, none on the letters")
        if name == "SearchPage":
            look.press(Qt.Key.Key_Tab)
            until(lambda page=page: read(page, "tab") == 1, "Tab goes to the other tab while the letters type")
        if name == "SettingsSearchPage":
            look.press(Qt.Key.Key_Return)
            until(lambda page=page: read(page, "typing") is False, "Enter goes to the hits")
            look.press(Qt.Key.Key_Escape)
            until(lambda page=page: read(page, "typing") is True)
        look.press(Qt.Key.Key_Escape)
        until(lambda name=name: (top := look.root.property("topPage")) is None or top.objectName() != name[0].lower() + name[1:], "Esc leaves")


@pytest.mark.slow
@pytest.mark.parametrize("look", LOOKS, indirect=True)
def test_each_key_a_text_editor_shows_does_what_it_says(look, api, fake):
    fake.core.enable_module("assistant", True)
    page = look.open("pages/FormPage.qml", {"module": "assistant"})
    form = api.screens.module
    until(lambda: any(r["key"] == "api_key" for r in form.rows))
    drawn_on = None if look.stacked else page

    def value(key):
        return next(r["value"] for r in form.rows if r["key"] == key)

    for key, wanted in (("api_key", ["A", "B", "Start"]), ("base_url", ["A", "B"])):
        for seen in (*wanted, "mouse"):
            before = value(key)
            activate(page, form.rows, key=key)
            sheet = look.find("textSheet")
            until(lambda sheet=sheet: sheet.property("open") is True)
            type_keys(look, "fie x")
            if seen == "mouse":
                QTest.mouseMove(look.window, QPoint(3, 3))
                QTest.mouseMove(look.window, QPoint(5, 5))
                until(lambda: api.keys.mode == "mouse")
            until(
                lambda wanted=wanted: sorted(offered(look, drawn_on)) == wanted,
                f"{key}: one glyph for each key that does something, not {offered(look, drawn_on)}",
            )
            typed = sheet.property("text")
            assert typed == before + "fie x"
            QTest.keyClick(look.window, KEYS[GLYPH_ACTIONS["B" if seen == "mouse" else seen]][0])
            if seen == "Start":
                assert sheet.property("open") is True and sheet.property("revealed") is True and sheet.property("masked") == typed
                look.press(Qt.Key.Key_Escape)
            until(lambda sheet=sheet: sheet.property("open") is False)
            pump(50)
            assert value(key) == (typed if seen == "A" else before)
    assert next(r["display"] for r in form.rows if r["key"] == "api_key") == "Set"

    activate(page, form.rows, key="api_key")
    until(lambda: sheet.property("open") is True)
    reveals = "RB" if look.stacked else "Start"
    post_key(KEYS[GLYPH_ACTIONS[reveals]][0], True, window=look.window)
    until(lambda: sheet.property("revealed") is True)
    until(lambda: {reveals, "X"} <= set(offered(look, drawn_on, keyed=False)), "a pad has its own buttons back")


@pytest.mark.parametrize("look", ["reprise"], indirect=True)
def test_each_key_the_universe_looks_search_shows_does_what_it_says(look):
    look.root.openSearch()
    overlay = look.find("searchOverlay")
    type_keys(look, "theme fx")
    look.press(Qt.Key.Key_Backspace, 3)
    until(lambda: overlay.property("hasSettings") is True)
    until(lambda: sorted(offered(look)) == ["A", "B"])
    look.press(Qt.Key.Key_Return)
    assert overlay.property("typing") is False, "Enter goes to the hits"
    look.press(Qt.Key.Key_Escape)
    assert look.root.property("searchOpen") is False


ACCENTED = [
    ((Qt.Key.Key_Dead_Circumflex, "e"), "ê"),
    ((Qt.Key.Key_Dead_Diaeresis, Qt.Key.Key_Shift, "I"), "Ï"),
    ((Qt.Key.Key_Dead_Circumflex, " "), "^"),
    ((Qt.Key.Key_Dead_Circumflex, "x"), "^x"),
    ((Qt.Key.Key_Dead_Diaeresis, Qt.Key.Key_Dead_Diaeresis), "¨"),
    ((Qt.Key.Key_Dead_Circumflex, Qt.Key.Key_Backspace, "o"), "o"),
]


def type_accents(look, read_text):
    for keys, wanted in ACCENTED:
        before = read_text()
        for key in keys:
            if isinstance(key, str):
                QTest.keyClick(look.window, key)
            else:
                QCoreApplication.sendEvent(look.window, QKeyEvent(QKeyEvent.Type.KeyPress, key, Qt.KeyboardModifier.NoModifier))
        assert read_text() == before + wanted


@pytest.mark.parametrize("look", LOOKS, indirect=True)
def test_an_accent_typed_before_its_letter_joins_it(look, api, fake):
    if look.name == "reprise":
        look.root.openSearch()
        type_accents(look, lambda: look.find("searchOverlay").property("query"))
        look.press(Qt.Key.Key_Escape)
    else:
        look.open("pages/SettingsSearchPage.qml")
        api.screens.search.query = ""
        type_accents(look, lambda: api.screens.search.query)
    fake.core.enable_module("assistant", True)
    page = look.open("pages/FormPage.qml", {"module": "assistant"})
    form = api.screens.module
    until(lambda: any(r["key"] == "system_prompt" for r in form.rows))
    activate(page, form.rows, key="system_prompt")
    sheet = look.find("textSheet")
    until(lambda: sheet.property("open") is True)
    type_accents(look, lambda: sheet.property("text"))


@pytest.mark.parametrize("look", ["steam", "switch2", "wiiu"], indirect=True)
def test_a_long_text_keeps_its_size_and_scrolls(look):
    invoke(look.root, "prompt", {"title": "Name", "value": "short", "max": 4000}, None)
    sheet, text = look.find("textSheet"), look.find("longText")
    until(lambda: sheet.property("open") is True)
    line = text.property("line")
    look.press(Qt.Key.Key_Escape)
    until(lambda: sheet.property("open") is False)
    invoke(look.root, "prompt", {"title": "Name", "value": "Name the place first. " * 100, "max": 4000}, None)
    until(lambda: sheet.property("open") is True and text.property("contentHeight") > 2 * text.property("height"))
    assert text.property("line") == pytest.approx(line) and text.property("shownLines") >= 3

    def left():
        return text.property("contentHeight") - text.property("height") - text.property("contentY")

    until(lambda: abs(left()) < 1, "it opens where one types")
    bar = look.find("fieldScrollbar")
    assert bar.width() > 2 * text.property("caretWidth") and bar.property("track").alpha() > 0, "its scrollbar never reads as a second caret"
    pump(50)
    look.press(Qt.Key.Key_PageUp)
    assert left() > line
    type_keys(look, "x")
    until(lambda: abs(left()) < 1, "typing comes back to the end")
