import json

from looks import activate, content_rows, settle, theme_of
from PySide6.QtCore import QObject, Qt
from PySide6.QtGui import QAccessible
from uitest import until

from universe_ui.fake_core import FIXTURE


def accessible_items(window):
    QAccessible.setActive(True)
    settle(window)
    out = []

    def walk(item):
        out.append((item.role(), item.text(QAccessible.Text.Name)))
        for i in range(item.childCount()):
            if child := item.child(i):
                walk(child)

    walk(QAccessible.queryAccessibleInterface(window))
    return out


def test_home_names_its_tabs_tiles_and_buttons_for_a_screen_reader(look, api):
    titles = {g["title"] for g in json.loads(FIXTURE.read_text())["games"] if g.get("title")}
    until(lambda: len(titles & {name for _, name in accessible_items(look.window)}) >= 3, "the game tiles carry the games' titles")
    items = accessible_items(look.window)
    roles = {role for role, _ in items}
    assert QAccessible.Role.Button in roles
    assert {QAccessible.Role.PageTab, QAccessible.Role.ToolBar} & roles, "the tabs, or the bar of shortcuts, are exposed"
    assert not [role for role, name in items if role in (QAccessible.Role.Button, QAccessible.Role.PageTab) and not name], "every button and tab has a name"


def choose_text_size(look, page, label):
    if look.name == "switch2":
        activate(page, content_rows(page), size=label.lower())
        return
    sizes = ["Normal", "Large", "Larger"]
    at = sizes.index(label) - sizes.index(look.api.theme.textSize.capitalize())
    activate(page, content_rows(page), key="text_size")
    menu = look.menu() if look.stacked else page.findChild(QObject, "valueEditor")
    until(lambda: menu.property("open") is True, "the size choices open")
    for _ in range(abs(at)):
        look.press(Qt.Key.Key_Down if at > 0 else Qt.Key.Key_Up)
    look.press(Qt.Key.Key_Return)


def test_text_size_and_high_contrast_from_settings_retheme_the_look_live(look, api):
    page = look.settings("accessibility")
    until(lambda: content_rows(page))
    theme = theme_of(look.engine, look.name)
    plain = theme.sp(100)
    dim = theme("textSecondary")
    choose_text_size(look, page, "Larger")
    until(lambda: api.theme.textSize == "larger" and theme.sp(100) == round(plain * 1.5), "the Theme scales its text by half")
    choose_text_size(look, page, "Normal")
    until(lambda: api.theme.textSize == "normal" and theme.sp(100) == plain)
    activate(page, content_rows(page), key="high_contrast")
    until(lambda: api.theme.highContrast is True and theme("textSecondary") != dim, "high contrast redraws the palette")
    activate(page, content_rows(page), key="high_contrast")
    until(lambda: api.theme.highContrast is False and theme("textSecondary") == dim, "and turning it off gives the palette back")


def _ratio(ink, ground):
    def parts(hex_):
        h = hex_.lstrip("#")
        a, h = (int(h[:2], 16) / 255, h[2:]) if len(h) == 8 else (1.0, h)
        return a, [int(h[i : i + 2], 16) / 255 for i in (0, 2, 4)]

    ga, gc = parts(ground)
    ia, ic = parts(ink)
    seen = [ia * i + (1 - ia) * g for i, g in zip(ic, gc, strict=True)]

    def lum(rgb):
        r, g, b = (c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4 for c in rgb)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b

    hi, lo = sorted((lum(seen), lum(gc)), reverse=True)
    return (hi + 0.05) / (lo + 0.05)


STRENGTHENED = {
    "reprise": ["textSecondary", "textMuted"],
    "ps5": ["textSecondary", "textDisabled", "hairline"],
    "switch2": ["textSecondary", "textMuted", "textDisabled", "hairline"],
}


def test_high_contrast_makes_secondary_text_dividers_and_disabled_text_clearly_stronger(look, api):
    modes = ["light", "dark"] if look.name == "switch2" else [None]
    theme = theme_of(look.engine, look.name)
    for mode in modes:
        if mode:
            api.theme.colorMode = mode
        api.theme.highContrast = False
        until(lambda: api.theme.highContrast is False)
        plain = {name: _ratio(theme(name), theme("ground")) for name in STRENGTHENED[look.name]}
        band = float(theme("ringLine")) if look.name == "switch2" else 0
        api.theme.highContrast = True
        until(lambda: api.theme.highContrast is True)
        for name, before in plain.items():
            after = _ratio(theme(name), theme("ground"))
            assert after >= before + 1.5 and after >= 4.5, f"{look.name} {mode} {name}: {before:.2f} -> {after:.2f}"
        if band:
            assert float(theme("ringLine")) > band, "the focus band is thicker"
