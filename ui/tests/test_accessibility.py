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
    named = {name for _, name in items}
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
