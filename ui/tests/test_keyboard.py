import pytest
from looks import invoke, read
from PySide6.QtCore import Qt
from PySide6.QtTest import QTest
from uitest import until

stacked = pytest.mark.parametrize("look", ["ps5", "steam", "switch2", "wiiu"], indirect=True)


def type_keys(look, text):
    for ch in text:
        QTest.keyClick(look.window, ch)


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
