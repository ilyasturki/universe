import layout
import layout_screens as screens
import pytest
from looks import LOOKS, Look, adapter, focus_names, read, settle
from PySide6.QtCore import QObject, QPointF, Qt
from PySide6.QtQml import QQmlComponent
from PySide6.QtTest import QTest
from test_layout import SIZES
from test_onboarding import empty, empty_api, focused, loaded, opened  # noqa: F401
from toylook import placeholders, row
from uitest import descendant, until

from universe_ui import gamepad, themes
from universe_ui.errors import UniverseError


@pytest.fixture
def six(tmp_path, monkeypatch):
    """Asked for before the Api: three rows more than the looks shipped."""
    more = placeholders(tmp_path / "looks")
    monkeypatch.setattr(themes, "THEMES", [*themes.THEMES, *more])
    return [t["id"] for t in themes.THEMES]


@pytest.fixture
def six_rows(tmp_path, monkeypatch, name):
    """Six in all, asked for before the Api: five shipped, `name` among them, then one to come."""
    wanted = (themes.THEMES[0]["id"], name)
    kept = sorted(themes.THEMES, key=lambda t: t["id"] not in wanted)[:5]
    rows = [t for t in themes.THEMES if t in kept]
    monkeypatch.setattr(themes, "THEMES", [*rows, placeholders(tmp_path / "looks")[-1]])
    return [t["id"] for t in themes.THEMES]


def setup_on(api, name):
    look = Look(api, name, 1280, 800)
    until(lambda: opened(look))
    loaded(api.screens.onboarding)
    until(lambda: focused(look, "setupLooks"), "the pictures come first")
    settle(look.window)
    return look


def press_on(look, key, source):
    for pressed in (True, False):
        gamepad.post_key(key, pressed, window=look.window, source=source)
    settle(look.window)


def click(look, at):
    QTest.mouseClick(look.window, Qt.MouseButton.LeftButton, Qt.KeyboardModifier.NoModifier, at.toPoint())


def centre_of(look, item):
    """The middle of `item` once what scrolls it has settled."""
    seen = []

    def at_rest():
        at = item.mapToScene(QPointF(item.width() / 2, item.height() / 2))
        seen.append(at)
        return item.isVisible() and len(seen) > 5 and seen[-5:] == [at] * 5 and at.y() < look.window.height() and at

    return until(at_rest, "the row comes to rest in the window")


def to_picture(look, picker, ident, source):
    """The picker's cursor on `ident`, by the arrows its rows call for."""
    want = [t["id"] for t in read(picker, "rows")].index(ident)
    for _ in range(8):
        at, columns = picker.property("index"), picker.property("columns")
        if at == want:
            return
        if at // columns != want // columns:
            press_on(look, Qt.Key.Key_Down if want > at else Qt.Key.Key_Up, source)
        else:
            press_on(look, Qt.Key.Key_Right if want > at else Qt.Key.Key_Left, source)
    raise AssertionError(f"no arrow reaches {ident}")


@pytest.mark.parametrize("by", ["pad", "keyboard", "mouse", "touch"])
@pytest.mark.parametrize("name", LOOKS)
def test_the_last_of_six_looks_is_picked_in_the_setup(six_rows, name, by, empty_api, empty):  # noqa: F811
    picks = []
    look = setup_on(empty_api, name)
    try:
        page = look.page("onboardingPage")
        picker = page.findChild(QObject, "setupLooks")
        assert [t["id"] for t in read(picker, "rows")] == six_rows
        picker.picked.connect(picks.append)
        if by in ("pad", "keyboard"):
            to_picture(look, picker, six_rows[-1], by)
            press_on(look, Qt.Key.Key_Down, by)
            until(lambda: focused(look, "setupNav"), "Down from the last line is Continue")
            press_on(look, Qt.Key.Key_Up, by)
            until(lambda: focused(look, "setupLooks"), "and Up comes back to the pictures")
            assert picker.property("index") == len(six_rows) - 1
            press_on(look, Qt.Key.Key_Return, by)
        else:
            cell = descendant(picker, f"look-{six_rows[-1]}")
            at = centre_of(look, cell)
            if by == "touch":
                gamepad.touch(look.window, [(at.x(), at.y())])
            else:
                click(look, at)
        until(lambda: empty_api.theme.current == six_rows[-1], f"{by} picks the last look")
        assert picks == [six_rows[-1]]
    finally:
        look.close()


@pytest.mark.parametrize("by", ["pad", "keyboard", "mouse", "touch"])
@pytest.mark.parametrize("name", LOOKS)
def test_the_last_of_six_looks_is_picked_in_settings(six_rows, name, by, api, fake):
    look = Look(api, name, 1280, 800)
    try:
        page = look.settings("themes")
        settle(look.window)
        for key in look.keys_to_look(page, six_rows[-1]):
            press_on(look, key, by if by == "keyboard" else "pad")
        if by in ("pad", "keyboard"):
            press_on(look, Qt.Key.Key_Return, by)
        else:
            at = centre_of(look, look.row_here(page))
            gamepad.touch(look.window, [(at.x(), at.y())]) if by == "touch" else click(look, at)
        until(lambda: api.theme.current == six_rows[-1], f"{by} picks the last look")
    finally:
        look.close()


@pytest.mark.slow
@pytest.mark.parametrize("name", LOOKS)
def test_a_look_compiles_its_pages_ahead_of_their_first_opening(name, api):
    look = Look(api, name)
    try:
        look.home()
        ahead = look.root.findChild(QObject, "ahead")
        ahead.setProperty("interval", 1)
        pages = until(lambda: read(ahead, "compiled"))
        assert len(pages) > 5
        until(lambda: all(p.status() != QQmlComponent.Status.Loading for p in pages))
        assert [p.errorString() for p in pages if p.status() != QQmlComponent.Status.Ready] == []
    finally:
        look.close()


def six_look_cases():
    for name in LOOKS:
        for scheme in screens.schemes(name):
            for text in themes.TEXT_SIZES:
                for size in SIZES:
                    marks = [] if size == SIZES[0] else [pytest.mark.slow, pytest.mark.layout_matrix]
                    yield pytest.param(name, scheme, text, size, id=f"{name}-{scheme}-{text}-{size[0]}x{size[1]}", marks=marks)


@pytest.mark.parametrize(("name", "scheme", "text", "size"), list(six_look_cases()))
@pytest.mark.parametrize("screen", ["setup:look", "settings:themes"])
def test_six_looks_fit(six, api, fake, name, scheme, text, size, screen):
    look = Look(api, name, *size)
    try:
        api.theme.colorMode = scheme
        api.theme.textSize = text
        screens.show(look, screens.Screen(screen))
        found = layout.watch(look.window, look.WEIGHTS, text != "normal")
        if screen == "setup:look":
            page = look.page("onboardingPage")
            picker = page.findChild(QObject, "setupLooks")
            cells = [descendant(picker, f"look-{ident}") for ident in six]
            assert len({round(c.width()) for c in cells}) == 1 and all(c.width() > 0 for c in cells)
        loose = [f for f in found if not layout.allowed(name, f.kind, " | ".join(f.items), screen)]
        assert loose == [], "\n".join(f"{f.kind}: {' | '.join(f.items)} at {f.rect}: {f.detail}" for f in loose)
    finally:
        screens.close(look)


def test_a_look_is_its_folder_and_one_row(tmp_path, monkeypatch, request):
    toy = row("toy", "Toy", "#c0ffee", tmp_path / "toy")
    monkeypatch.setattr(themes, "THEMES", [*themes.THEMES, toy])
    api, fake = request.getfixturevalue("empty_api"), request.getfixturevalue("empty")
    look = setup_on(api, "reprise")
    try:
        page = look.page("onboardingPage")
        picker = page.findChild(QObject, "setupLooks")
        to_picture(look, picker, "toy", "pad")
        press_on(look, Qt.Key.Key_Return, "pad")
        until(lambda: api.theme.current == "toy" and look.window.findChild(QObject, "homePage") is not None, "the toy's own shell is the look")
    finally:
        look.close()
    with pytest.raises(UniverseError):
        fake.core.extension_remove("toy")
    assert type(look).__name__ == "Adapter" and adapter("toy") is Look, "without a driver of its own it is driven as a console look"
    driven = Look(api, "toy")
    try:
        driven.home()
        assert "homePage" in focus_names(driven.window)
        until(lambda: driven.window.findChild(QObject, "ask") is not None, "the assistant's panel comes with no skin of its own")
        found = layout.watch(driven.window, driven.WEIGHTS)
        assert [f for f in found if not layout.allowed("toy", f.kind, " | ".join(f.items), "home")] == []
    finally:
        driven.close()
    assert [v.id for v in screens.variants("toy")] == ["", "larger-contrast"]
