"""Every screen of every look held to the layout checker (layout.py), at the sizes a player has.

A finding passes only through layout_allowlist.toml: a section per look, each entry a kind, the screen (any when left out), a piece of an
item's name and the reason it stays. The look briefs empty their sections.
"""

import json
import os
import traceback
from pathlib import Path

import layout
import layout_screens as screens
import pytest
from looks import LOOKS, Look
from test_stats import played_today

OUT = os.environ.get("UNIVERSE_LAYOUT_OUT")
# 16:10 handheld, 16:9 at four heights, and an ultrawide.
SIZES = [(1280, 800), (1280, 720), (1920, 1080), (2560, 1440), (3840, 2160), (2560, 1080)]
# A screen that decodes video, lays out a long changelog or starts a game under an overlay window does not fit a 2 s test: it runs in the matrix.
HEAVY = ("PlayerPage", "ChangelogPage", "window:overlay")


def cases():
    for name in LOOKS:
        for variant in screens.variants(name):
            for screen in screens.catalog(name):
                for size in SIZES:
                    slow = size != SIZES[0] or screen.id.endswith(HEAVY)
                    tag = f"{variant.id}-" if variant.id else ""
                    yield pytest.param(name, variant, screen, size, id=f"{name}-{tag}{size[0]}x{size[1]}-{screen.id}", marks=[pytest.mark.slow] if slow else [])


def look_at(look, name, variant, screen, size):
    if variant.apply:
        variant.apply(look)
    screens.show(look, screen)
    found = layout.watch(
        screens.target(look),
        layout.WEIGHTS.get(name),
        variant.id.endswith(screens.ACCESSIBLE.id),
        lambda f: layout.allowed(name, f.kind, " | ".join(f.items), screen.id),
    )
    if OUT:
        record(look, name, variant, screen, size, found)
    return found


# The fixture's clips are not video: the player says so once it has had the time to try.
@pytest.mark.qt_log_ignore("Could not open media")
@pytest.mark.parametrize(("name", "variant", "screen", "size"), list(cases()))
def test_screen_has_no_layout_finding(api, fake, name, variant, screen, size):
    played_today(fake, ("control", 95), ("the-technomancer", 40))
    look = Look(api, name, *size)
    try:
        found = look_at(look, name, variant, screen, size)
    except screens.Unreachable as why:
        if screen.id not in screens.ABSENT.get(name, {}):
            pytest.fail(f"{name} cannot show {screen.id}: {why}", pytrace=False)
        return
    except Exception:  # noqa: BLE001
        pytest.fail(traceback.format_exc(), pytrace=False)
    finally:
        screens.close(look)
    if screen.id in screens.ABSENT.get(name, {}):
        pytest.fail(f"{name} shows {screen.id}, which ABSENT says it does not: {screens.ABSENT[name][screen.id]}", pytrace=False)
    loose = [f for f in found if not layout.allowed(name, f.kind, " | ".join(f.items), screen.id)]
    assert loose == [], "\n".join(f"{f.kind}: {' | '.join(f.items)} at {f.rect}: {f.detail}" for f in loose)


@pytest.mark.parametrize(("size", "every_row"), [("normal", False), ("large", True), ("larger", True)])
def test_the_ps5_settings_rows_read_their_whole_description_from_large_text_up(api, fake, size, every_row):
    look = Look(api, "ps5", 1280, 800)
    try:
        api.theme.textSize = size
        screens.show(look, screens.Screen("settings:launch"))
        window = screens.target(look)
        found = layout.watch(window, layout.WEIGHTS.get("ps5"), True)
        described = [n for n in layout.Tree(window).texts() if n.item.parentItem() is not None and n.item.parentItem().objectName() == "rowExplanation"]
        cut = [f for f in found if f.kind == "elided" and "Column/Label" not in " ".join(f.items)]
        assert (len(described) > 1) == every_row, "one row reads whole at normal size, every row with a description from large up"
        assert cut == [] or not every_row, [(f.kind, f.items) for f in cut]
    finally:
        screens.close(look)


def test_allowlist_entries_name_a_look_a_kind_and_a_reason():
    assert set(layout.ALLOWED) <= set(LOOKS)
    for entries in layout.ALLOWED.values():
        for e in entries:
            assert e["kind"] in layout.KINDS and e["item"] and e["reason"], e


def record(look, name, variant, screen, size, found):
    out = Path(OUT)
    (out / "shots").mkdir(parents=True, exist_ok=True)
    stem = f"{name}-{variant.id + '-' if variant.id else ''}{size[0]}x{size[1]}-{screen.id.replace(':', '_')}"
    shot = ""
    if found:
        shot = f"{stem}.png"
        layout.highlight(screens.target(look).grabWindow(), found).save(str(out / "shots" / shot))
    rows = [{"kind": f.kind, "items": f.items, "rect": f.rect, "detail": f.detail} for f in found]
    (out / f"{stem}.json").write_text(
        json.dumps({"look": name, "variant": variant.id, "screen": screen.id, "size": list(size), "shot": shot, "findings": rows})
    )


ARTLESS_TILES = {"switch2": ("switch2/ui", "Tile"), "ps5": ("ps5/ui", "TileArt")}


@pytest.mark.parametrize("name", ARTLESS_TILES)
def test_a_tile_without_art_sets_its_long_title_with_room_between_lines(api, fake, name):
    from PySide6.QtQml import QQmlComponent, qmlContext, qmlEngine
    from uitest import pump

    from universe_ui import host

    folder, kind = ARTLESS_TILES[name]
    look = Look(api, name, 1280, 720)
    try:
        engine = qmlEngine(look.root)
        for size in (40, 120, 229, 384):
            component = QQmlComponent(engine)
            source = f'import QtQuick\nimport "{(host.QML_DIR / folder).as_uri()}"\n'
            source += f'{kind} {{ x: 100; y: 100; width: {size}; height: {size}; game: ({{title: "The Witcher 3: Wild Hunt", assets: {{square: "", boxFront: ""}}}}) }}'
            component.setData(source.encode(), host.QML_DIR.as_uri() + "/x.qml")
            tile = component.create(qmlContext(look.root))
            assert tile is not None, component.errorString()
            tile.setParentItem(look.window.contentItem())
            pump(200)
            cramped = [f for f in layout.check(look.window, layout.WEIGHTS.get(name)) if f.kind == "text-cramped" and "tileTitle" in " ".join(f.items)]
            assert cramped == [], f"{name} {size}px: {[f.detail for f in cramped]}"
            tile.setParentItem(None)
    finally:
        look.close()


def test_a_hub_card_with_a_long_body_stops_it_above_its_caption(api, fake):
    from PySide6.QtQml import QQmlComponent, qmlContext, qmlEngine
    from uitest import pump

    from universe_ui import host

    look = Look(api, "ps5", 1280, 720)
    try:
        engine = qmlEngine(look.root)
        for height in (180, 300):
            component = QQmlComponent(engine)
            source = f'import QtQuick\nimport "{(host.QML_DIR / "ps5" / "ui").as_uri()}"\n'
            body = "Zachariah goes down into the sewers under Noctis to find Amelia contact. " * 4
            source += f'Rectangle {{ z: 1000; width: 1280; height: 720; color: "#101010"; HubCard {{ x: 100; y: 100; width: 336; height: {height}; badge: "journal"; caption: "21 days ago"; title: "The Noctis sewers"; body: "{body}" }} }}'
            component.setData(source.encode(), host.QML_DIR.as_uri() + "/x.qml")
            card = component.create(qmlContext(look.root))
            assert card is not None, component.errorString()
            card.setParentItem(look.window.contentItem())
            pump(200)
            found = [f for f in layout.check(look.window, layout.WEIGHTS.get("ps5")) if f.kind in ("text-over-text", "touching", "text-overflow")]
            assert found == [], f"{height}px: {[(f.kind, f.items) for f in found]}"
            card.setParentItem(None)
    finally:
        look.close()


@pytest.mark.parametrize("name", ["ps5"])
def test_a_notice_over_the_top_bar_hides_what_is_under_it(api, fake, name):
    from looks import _notices_probe as probe_of
    from looks import call
    from uitest import pump

    look = Look(api, name, 1280, 720)
    try:
        look.home()
        pump(300)
        probe = probe_of(look.engine)
        call(probe, "show", "Removed The Technomancer from Favourites", "")
        pump(600)
        found = [f for f in layout.check(look.window, layout.WEIGHTS.get(name)) if f.kind == "text-over-text" and any("notice" in i for i in f.items)]
        assert found == [], [f.items for f in found]
    finally:
        look.close()


def test_an_artwork_hit_marked_current_keeps_its_name_clear_of_its_id(api, fake):
    from uitest import pump, until

    look = Look(api, "reprise", 1280, 720)
    try:
        fake.core._game("lego-batman")["title"] = "Batman: Arkham Asylum Game of the Year Edition"
        page = look.open("pages/ArtworkPage.qml", {"game": api.allGames.byId("lego-batman"), "slot": "logo"})
        form = api.screens.artwork
        until(lambda: form.gameId == "lego-batman")
        page.searchFor("Batman")
        until(lambda: len(form.hits) > 1, "the search lists its hits")
        form.pin(form.hits[1]["id"])
        until(lambda: form.hits[1]["current"])
        pump(300)
        crossed = [f for f in layout.check(look.window, layout.WEIGHTS.get("reprise")) if f.kind == "text-over-text"]
        assert crossed == [], [f.items for f in crossed]
    finally:
        look.close()


def named_items(item, name):
    """Every item called `name` under `item`, through the delegates and loaders findChildren does not reach."""
    found = [item] if item.objectName() == name else []
    for child in item.childItems():
        found += named_items(child, name)
    return found


@pytest.mark.parametrize("size", [(1280, 720), (1280, 800), (1920, 1080)], ids=lambda s: f"{s[0]}x{s[1]}")
@pytest.mark.parametrize("larger", [False, True], ids=["normal", "larger"])
def test_the_artwork_table_keeps_its_missing_and_pick_labels_inside_their_tile(api, fake, size, larger):
    from PySide6.QtCore import QPointF
    from uitest import pump, until

    fake.core._game("control")["media"].pop("box_front")
    fake.mediaSetSlot("dead-cells", "box_front", fake.game("dead-cells")["media"]["logo"])
    look = Look(api, "reprise", *size)
    try:
        if larger:
            api.theme.textSize = "larger"
        look.settings("artwork")
        pump(600)
        top = look.window.contentItem()
        frames = until(lambda: [f for f in named_items(top, "artFrame") if f.isVisible()], "the table's tiles")
        marks = 0
        for frame in frames:
            left = frame.mapToScene(QPointF(0, 0)).x()
            for name, width in (("artEmpty", "contentWidth"), ("artBadge", "width")):
                for item in named_items(frame, name):
                    if not item.isVisible():
                        continue
                    marks += 1
                    x = item.mapToScene(QPointF(0, 0)).x() - left
                    w = item.property(width)
                    assert x >= 0 and x + w <= frame.width(), (name, size, larger, x, w, frame.width())
        assert marks >= 2, "a missing and a picked tile were in the table"
    finally:
        look.close()


def test_a_long_folder_path_wraps_on_the_ps5_storage_page_at_any_length(api, fake):
    fake.core._config.setdefault("paths", {})["prefixes_root"] = "/mnt/" + "a-folder-with-a-long-name/" * 12 + "prefixes"
    look = Look(api, "ps5", 1280, 720)
    try:
        look_at(look, "ps5", screens.ACCESSIBLE, screens.Screen("page:StoragePage"), (1280, 720))
        cut = [f for f in layout.watch(look.window, layout.WEIGHTS.get("ps5"), True) if f.kind in ("elided", "text-overflow", "text-cut")]
        assert cut == [], [(f.kind, f.items, f.detail) for f in cut]
    finally:
        look.close()


def test_a_module_page_with_a_long_description_sets_its_lines_apart(api, fake):
    look = Look(api, "switch2", 1280, 720)
    try:
        screens.push(look, "pages/FormPage.qml", {"module": "journal"})
        cramped = [f for f in layout.watch(look.window, layout.WEIGHTS.get("switch2")) if f.kind == "text-cramped"]
        assert cramped == [], [(f.items, f.detail) for f in cramped]
    finally:
        look.close()


def test_a_sign_in_card_sets_its_lines_apart(api, fake):
    from PySide6.QtQml import QQmlComponent, qmlContext, qmlEngine
    from uitest import pump

    from universe_ui import host

    look = Look(api, "switch2", 1280, 720)
    try:
        api.screens.login.begin("gog")
        engine = qmlEngine(look.root)
        component = QQmlComponent(engine)
        source = f'import QtQuick\nimport "{(host.QML_DIR / "switch2" / "ui").as_uri()}"\nLoginCard {{ x: 100; y: 100; width: 1000; source: "gog" }}'
        component.setData(source.encode(), host.QML_DIR.as_uri() + "/x.qml")
        card = component.create(qmlContext(look.root))
        assert card is not None, component.errorString()
        card.setParentItem(look.window.contentItem())
        pump(300)
        cramped = [f for f in layout.check(look.window, layout.WEIGHTS.get("switch2")) if f.kind == "text-cramped"]
        assert cramped == [], [(f.items, f.detail) for f in cramped]
    finally:
        look.close()


def test_a_page_called_calm_while_it_still_lays_itself_out_reports_no_finding(api, fake, monkeypatch):
    played_today(fake, ("control", 95), ("the-technomancer", 40))
    look = Look(api, "reprise", 1280, 800)
    try:
        variant = next(v for v in screens.variants("reprise") if v.id.endswith(screens.ACCESSIBLE.id))
        screen = next(s for s in screens.catalog("reprise") if s.id == "page:ArtworkPage")
        variant.apply(look)
        screens.show(look, screen)
        window = screens.target(look)
        early = layout.check(window, layout.WEIGHTS.get("reprise"), True)
        assert [f for f in early if not layout.allowed("reprise", f.kind, " | ".join(f.items), screen.id)], "the page is not settled when first drawn"
        monkeypatch.setattr(layout, "calm", lambda window, max_ms=0, each=None: True)
        found = layout.watch(window, layout.WEIGHTS.get("reprise"), True, lambda f: layout.allowed("reprise", f.kind, " | ".join(f.items), screen.id))
        assert [f for f in found if not layout.allowed("reprise", f.kind, " | ".join(f.items), screen.id)] == []
    finally:
        screens.close(look)
