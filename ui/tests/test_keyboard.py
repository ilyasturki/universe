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
