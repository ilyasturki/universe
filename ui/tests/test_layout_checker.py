import gc
from types import SimpleNamespace

import explorer
import layout
import pytest
import shiboken6
from looks import adapter
from PySide6.QtCore import QCoreApplication, QEvent, QMetaObject, Qt, QUrl
from PySide6.QtGui import QImage, QPainter
from PySide6.QtQuick import QQuickView
from uitest import pump, until

BROKEN = """
import QtQuick

Item {
    width: 400
    height: 300

    Text { objectName: "wide"; x: 10; y: 10; width: 60; text: "A label far longer than its box" }
    Text { objectName: "covered"; x: 10; y: 50; font.pixelSize: 20; text: "Covered" }
    Rectangle { objectName: "lid"; x: 10; y: 50; width: 40; height: 30; color: "#202020" }
    Text { objectName: "first"; x: 10; y: 100; font.pixelSize: 20; text: "First line" }
    Text { objectName: "second"; x: 14; y: 104; font.pixelSize: 20; text: "Another one" }
    Item {
        x: 200; y: 200; width: 100; height: 20
        Rectangle { objectName: "bar"; anchors.bottom: parent.bottom; width: 100; height: 60; color: "#3070ff" }
    }
    Text { objectName: "edge"; x: 360; y: 250; font.pixelSize: 20; text: "Past the edge" }
    Rectangle { x: 10; y: 4; width: 300; height: 1; color: "#808080" }
    Text { objectName: "late"; x: 290; y: 20; font.pixelSize: 14; text: "Past the rule" }
    Text { objectName: "squeezed"; x: 120; y: 100; width: 80; font.pixelSize: 20; lineHeight: 0.6; wrapMode: Text.WordWrap; text: "Two lines that touch" }
    Text { objectName: "fitless"; x: 10; y: 200; width: 60; height: 20; font.pixelSize: 24; fontSizeMode: Text.Fit; minimumPixelSize: 18; wrapMode: Text.WordWrap; text: "Too long to fit" }
}
"""

SOUND = """
import QtQuick

Item {
    width: 400
    height: 300

    Text { x: 10; y: 10; width: 60; elide: Text.ElideRight; text: "A label far longer than its box" }
    Text { x: 10; y: 40; width: 60; wrapMode: Text.WordWrap; text: "A label that wraps in its box" }
    Rectangle { x: 20; y: 100; width: 80; height: 50; color: "#303030" }
    Rectangle { x: 20; y: 100; width: 80; height: 50; scale: 1.1; color: "transparent"; border.color: "white"; border.width: 3 }
    Rectangle { x: 20; y: 100; width: 30; height: 14; color: "#ff4060"; Text { anchors.centerIn: parent; text: "NEW"; font.pixelSize: 10 } }
    Rectangle { x: 150; y: 100; width: 200; height: 10; radius: 5; color: "#404040"; Rectangle { x: -4; y: -4; width: 18; height: 18; radius: 9; color: "white" } }
    Rectangle { x: 150; y: 140; width: 100; height: 40; color: "#202020"; Rectangle { x: -3; y: -3; width: 106; height: 46; z: -1; color: "#10000000" } }
    Item { x: 20; y: 290; width: 76; height: 41; Rectangle { anchors.fill: parent; anchors.rightMargin: -4; color: "#303030" } }
    Rectangle { anchors.fill: parent; color: "#aa000000"; opacity: 0 }
    Item {
        y: 200; width: 400; height: 100
        Rectangle { anchors.fill: parent; color: "#cc000000" }
        Rectangle { x: 100; y: 20; width: 200; height: 60; color: "#303030"; Text { anchors.centerIn: parent; text: "Popup"; font.pixelSize: 20 } }
    }
    Text { x: 10; y: 200; font.pixelSize: 20; color: "white"; text: "Under the scrim" }
    Text { x: 200; y: 20; font.pixelSize: 16; color: "white"; text: "Under a menu" }
    ActionMenu { Rectangle { x: 190; y: 15; width: 60; height: 30; color: "#303030" } }
    Text { x: 200; y: 60; font.pixelSize: 16; color: "white"; text: "Under a panel" }
    Item { objectName: "statsRecords"; Rectangle { x: 190; y: 55; width: 60; height: 30; color: "#303030" } }
    Text { x: 200; y: 130; font.pixelSize: 16; color: "white"; text: "Under a lightbox" }
    Lightbox { Rectangle { x: 190; y: 125; width: 150; height: 30; color: "#303030" } }
    Text { x: 20; y: 265; width: 60; height: 30; text: "Two words here"; font.pixelSize: 40; fontSizeMode: Text.Fit; minimumPixelSize: 8; wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight }
    Text { x: 306; y: 225; width: 90; height: 32; color: "white"; text: "Fitted on one"; font.pixelSize: 24; fontSizeMode: Text.Fit; minimumPixelSize: 8; wrapMode: Text.WordWrap }
    Item { x: 20; y: 240; width: 60; height: 20; clip: true; Rectangle { x: 80; width: 40; height: 20; color: "#3070ff" } }
    Rectangle { x: 10; y: 4; width: 380; height: 1; color: "#808080" }
    Flickable { x: 10; y: 6; width: 380; height: 8; contentHeight: 40; clip: true; Rectangle { y: 2; width: 80; height: 1; color: "#808080" } }
    Text { x: 100; y: 10; font.pixelSize: 10; text: "Past a scrolled rule" }
    Item { objectName: "hintGlyph"; Text { x: 372; y: 280; font.pixelSize: 12; text: "Esc" } }
    Flickable {
        x: 250; y: 100; width: 130; height: 80; contentHeight: 200; clip: true
        Text { y: 60; font.pixelSize: 20; text: "Scrolled line" }
    }
    Text { x: 250; y: 150; font.pixelSize: 20; text: "Fixed" }
    Item {
        x: 20; y: 160; width: 80; height: 30; clip: true
        Item { width: parent.width; height: parent.height; Rectangle { x: 60; width: 80; height: 30; color: "#306090" } Rectangle { x: -90; width: 80; height: 30; color: "#306090" } }
    }
}
"""


CROWDED = """
import QtQuick

Item {
    width: 400
    height: 300

    Text { x: 20; y: 100; font.pixelSize: 20; color: "white"; text: "Behind" }
    Rectangle { objectName: "scrim"; anchors.fill: parent; color: "#aa000000"; visible: SCRIM }
    Rectangle { x: 10; y: 126; width: 380; height: 150; color: "#202020" }
}
"""


def touching(scene, scrim):
    return [f for f in layout.check(scene(CROWDED.replace("SCRIM", scrim))) if f.kind == "touching"]


def test_a_line_crowding_a_tile_is_touching_unless_a_scrim_dims_it_behind_the_sheet(scene):
    assert touching(scene, "false") != []
    assert touching(scene, "true") == []


PADDED = """
import QtQuick

Item {
    width: 400
    height: 300

    Text { x: 20; y: 100; width: 100; height: 30; verticalAlignment: Text.AlignBottom; bottomPadding: PAD; font.pixelSize: 20; color: "white"; text: "Heading" }
    Rectangle { x: 10; y: 130; width: 380; height: 100; color: "#202020" }
}
"""


def test_a_line_set_up_from_the_bottom_of_its_box_is_judged_where_its_padding_puts_it(scene):
    found = lambda pad: [f for f in layout.check(scene(PADDED.replace("PAD", pad))) if f.kind == "touching"]
    assert found("0") != []
    assert found("8") == []


CURSORS = """
import QtQuick

Item {
    width: 400
    height: 300
    property int cursor: 2

    Item { property bool open: true; Text { text: "Row" } }
    component Inline: Item { property int step: 1 }
    Inline {}
}
"""


def metaobject_wrappers():
    return {id(o) for o in gc.get_objects() if type(o) is QMetaObject}


@pytest.fixture
def scene(api, tmp_path):
    views = []

    def load(source):
        for name in ("ActionMenu", "Lightbox", "HintBar"):
            (tmp_path / f"{name}.qml").write_text("import QtQuick\nItem {}\n")
        path = tmp_path / f"scene{len(views)}.qml"
        path.write_text(source)
        view = QQuickView()
        view.setSource(QUrl.fromLocalFile(str(path)))
        assert view.status() == QQuickView.Status.Ready, view.errors()
        view.show()
        until(view.isExposed)
        pump(50)
        views.append(view)
        return view

    yield load
    for view in views:
        view.close()
        view.deleteLater()
    QCoreApplication.sendPostedEvents(None, QEvent.Type.DeferredDelete)


def test_each_kind_of_broken_layout_is_found_and_names_its_items(scene):
    found = {
        (f.kind, name)
        for f in layout.check(scene(BROKEN))
        for name in ("wide", "covered", "second", "bar", "edge", "squeezed", "late", "fitless")
        if name in " ".join(f.items)
    }
    assert found >= {
        ("text-overflow", "wide"),
        ("occluded", "covered"),
        ("text-over-text", "second"),
        ("overshoot", "bar"),
        ("off-screen", "edge"),
        ("text-cramped", "squeezed"),
        ("past-the-rule", "late"),
        ("text-overflow", "fitless"),
    }


def test_a_focus_ring_a_badge_a_knob_a_shadow_a_scrim_elided_text_a_scrolled_rule_and_a_hint_glyph_are_not_findings(scene):
    assert layout.check(scene(SOUND)) == []


def test_naming_the_types_of_a_screen_leaves_no_wrapper_for_a_metaobject_that_dies_with_its_component(scene):
    view = scene(CURSORS)
    before = metaobject_wrappers()
    layout.check(view)
    root = view.rootObject()
    assert explorer._cursor_props(root) == {"cursor": 2}
    held = root.childItems()
    assert [explorer._qml_type(c) for c in held] == ["", ""]
    gc.collect()
    kept = [o for o in gc.get_objects() if type(o) is QMetaObject and id(o) not in before and shiboken6.isValid(o)]
    assert [n for n in (o.className() for o in kept) if "_QML" in n or n == "Inline"] == []


def test_a_text_in_a_weight_the_look_does_not_use_is_found(scene):
    view = scene("""
import QtQuick

Item {
    width: 400
    height: 100

    Text { objectName: "light"; x: 10; y: 10; font.weight: Font.Light; text: "Light" }
    Text { objectName: "bold"; x: 10; y: 40; font.weight: Font.Bold; text: "Bold" }
    Text { objectName: "regular"; x: 10; y: 70; text: "Regular" }
}
""")
    found = layout.check(view, adapter("ps5").WEIGHTS)
    assert [f.kind for f in found] == ["weight"]
    assert "regular" in found[0].items[0]
    assert layout.check(view) == []


def test_a_text_past_the_rule_is_skipped_when_a_clip_hides_it_whole_and_found_when_it_cuts_it_half(scene):
    view = scene("""
import QtQuick

Item {
    width: 400
    height: 300

    Rectangle { x: 10; y: 4; width: 300; height: 1; color: "#808080" }
    Item {
        x: 0; y: 40; width: 400; height: 50; clip: true
        Text { objectName: "hidden"; x: 290; y: 120; font.pixelSize: 14; text: "Past the rule" }
        Text { objectName: "halfcut"; x: 290; y: 40; font.pixelSize: 14; text: "Past the rule" }
    }
}
""")
    found = [f for f in layout.check(view) if f.kind == "past-the-rule"]
    assert len(found) == 1 and "halfcut" in found[0].items[0]


def test_a_text_past_the_rule_that_a_scrim_covers_is_not_a_finding(scene):
    view = scene("""
import QtQuick

Item {
    width: 400
    height: 300

    Text { objectName: "clock"; x: 260; y: 150; font.pixelSize: 14; text: "Thursday 20:25" }
    Rectangle { anchors.fill: parent; color: "#101010" }
    Rectangle { x: 10; y: 4; width: 300; height: 1; color: "#808080" }
}
""")
    assert [f for f in layout.check(view) if f.kind == "past-the-rule"] == []


def test_a_text_on_the_rule_of_a_bar_a_page_hides_is_found_only_where_the_bar_shows(scene):
    def page(backdrop):
        return f"""
import QtQuick

Item {{
    width: 400
    height: 300

    Rectangle {{ objectName: "tabRule"; x: 53; y: label.y + label.contentHeight + 1; width: 92; height: 2; color: "#ffffff" }}
    {'Rectangle { anchors.fill: parent; color: "#101010" }' if backdrop else ""}
    Text {{ id: label; objectName: "caps"; x: 60; y: 24; font.pixelSize: 20; text: "SESSIONS" }}
}}
"""

    assert [f.kind for f in layout.check(scene(page(False))) if f.kind == "on-the-rule"] == ["on-the-rule"]
    assert [f for f in layout.check(scene(page(True))) if f.kind == "on-the-rule"] == []


def test_a_divider_a_list_has_scrolled_under_the_row_above_it_is_not_met_and_one_still_drawn_is(scene):
    def page(top):
        return f"""
import QtQuick

Item {{
    width: 400
    height: 300

    Flickable {{
        width: 400; height: 60; contentWidth: 800
        Text {{ id: chip; x: 60; y: 20; font.pixelSize: 20; text: "Games" }}
    }}
    Flickable {{
        y: {top}; width: 400; height: 200; contentHeight: 800; contentY: 100; clip: true
        Rectangle {{ y: 100 - {top} + chip.y + chip.contentHeight + 1; width: 400; height: 1; color: "#808080" }}
    }}
}}
"""

    assert [f.kind for f in layout.check(scene(page(0))) if f.kind == "on-the-rule"] == ["on-the-rule"]
    assert [f for f in layout.check(scene(page(60))) if f.kind == "on-the-rule"] == []


def test_a_name_cut_on_a_thumbnail_is_not_told_by_the_walk_and_one_cut_on_a_tile_is(scene):
    view = scene("""
import QtQuick

Item {
    width: 400
    height: 300

    Text { objectName: "tileTitle"; width: 18; elide: Text.ElideRight; text: "On a thumbnail" }
    Text { objectName: "tileTitle"; y: 60; width: 60; elide: Text.ElideRight; text: "On a whole tile" }
    Text { y: 120; width: 18; elide: Text.ElideRight; text: "A narrow label" }
}
""")
    walk = object.__new__(explorer.Explorer)
    walk.look = SimpleNamespace(engine=view.engine(), window=view)
    assert walk.truncated() == ["On a whole tile", "A narrow label"]


def test_markdown_paragraphs_a_gap_apart_are_not_crowded_by_the_line_height_that_stretches_their_content(scene):
    view = scene("""
import QtQuick

Item {
    width: 400
    height: 400

    Column {
        objectName: "article"
        width: 300
        spacing: 17
        Text { objectName: "first"; width: parent.width; wrapMode: Text.WordWrap; textFormat: Text.MarkdownText; lineHeight: 1.5; font.pixelSize: 28; text: "The first paragraph runs over a few lines of the page" }
        Text { objectName: "second"; width: parent.width; wrapMode: Text.WordWrap; textFormat: Text.MarkdownText; lineHeight: 1.5; font.pixelSize: 28; text: "- **A quest:** and the second one" }
    }
}
""")
    first = next(n for n in layout.Tree(view).texts() if "first" in n.name)
    assert first.ink.height() <= first.item.height() + layout.SLACK
    assert [f for f in layout.check(view, larger=True) if f.kind == "crowded"] == []


def test_a_clear_rectangle_with_no_border_is_not_a_frame_a_text_runs_under(scene):
    view = scene("""
import QtQuick

Item {
    width: 400
    height: 300

    Rectangle { objectName: "scrim"; width: 400; height: 100; color: "transparent" }
    Rectangle { objectName: "ring"; x: 5; y: 150; width: 60; height: 40; color: "transparent"; border.width: 3; border.color: "#ffffff" }
    Text { objectName: "label"; x: 20; y: 90; font.pixelSize: 20; text: "Across the scrim's edge" }
    Rectangle { objectName: "halo"; x: 100; y: 150; width: 60; height: 40; color: "transparent"; border.width: 10; border.color: Qt.rgba(1, 1, 1, 0.1) }
    Text { objectName: "caption"; x: 110; y: 180; font.pixelSize: 20; text: "Under a ring's halo" }
}
""")
    crossed = [f for f in layout.check(view) if f.kind == "cut-by-frame"]
    assert crossed == [], [f.items for f in crossed]
    assert [n.name for n in layout.Tree(view).nodes if n.kind == "frame"] == ["ring"]


def test_a_rule_inside_an_overlay_is_not_the_margin_of_the_page_under_it(scene):
    view = scene("""
import QtQuick

Item {
    width: 400
    height: 300

    Text { objectName: "clock"; x: 260; y: 150; font.pixelSize: 14; text: "Thursday 20:25" }
    Item {
        objectName: "textSheet"
        anchors.fill: parent
        Rectangle { x: 10; y: 4; width: 300; height: 1; color: "#808080" }
    }
}
""")
    assert [f for f in layout.check(view) if f.kind == "past-the-rule"] == []


def test_a_hero_logo_whose_ink_starts_off_the_left_edge_of_the_lines_under_it_is_found(scene, tmp_path):
    logo = QImage(100, 40, QImage.Format.Format_ARGB32)
    logo.fill(Qt.GlobalColor.transparent)
    painter = QPainter(logo)
    painter.fillRect(20, 5, 80, 30, Qt.GlobalColor.white)
    painter.end()
    path = tmp_path / "logo.png"
    logo.save(str(path))

    def page(shift):
        return f"""
import QtQuick

Item {{
    width: 400
    height: 200

    Image {{ objectName: "heroLogo"; x: {shift}; y: 20; width: 100; height: 40; source: "{QUrl.fromLocalFile(str(path)).toString()}"; fillMode: Image.PreserveAspectFit; horizontalAlignment: Image.AlignLeft }}
    Text {{ objectName: "line"; x: 10; y: 80; font.pixelSize: 20; text: "Under the logo" }}
}}
"""

    found = [f for f in layout.check(scene(page(10))) if f.kind == "misaligned"]
    assert len(found) == 1 and "line" in found[0].items[1]
    assert [f for f in layout.check(scene(page(-10))) if f.kind == "misaligned"] == []


def test_a_label_that_ends_on_the_edge_of_a_tile_under_it_is_found_unless_a_scrim_holds_it(scene):
    def page(gap, scrim=""):
        return f"""
import QtQuick

Item {{
    width: 400
    height: 200

    Rectangle {{ objectName: "tile"; x: 20; y: 100; width: 120; height: 80; color: "#555555" }}
    {scrim}
    Text {{ objectName: "label"; x: 30; y: {100 - gap - 24}; font.pixelSize: 20; text: "Settings" }}
}}
"""

    scrim = 'Rectangle { objectName: "scrim"; x: 0; y: 60; width: 400; height: 60; gradient: Gradient { GradientStop { position: 0; color: "#00000000" } GradientStop { position: 1; color: "#aa000000" } } }'
    for gap in (-6, 1):
        found = [f for f in layout.check(scene(page(gap))) if f.kind == "touching"]
        assert len(found) == 1 and "label" in found[0].items[0]
    assert [f for f in layout.check(scene(page(12))) if f.kind == "touching"] == []
    assert [f for f in layout.check(scene(page(-6, scrim))) if f.kind == "touching"] == []

    padded = """
import QtQuick

Item {
    width: 400
    height: 200

    Rectangle { objectName: "tile"; x: 20; y: 100; width: 120; height: 80; color: "#555555" }
    Text { objectName: "label"; x: 30; y: 60; width: 100; height: 40; font.pixelSize: 20; verticalAlignment: Text.AlignBottom; bottomPadding: 8; text: "Settings" }
}
"""
    assert [f for f in layout.check(scene(padded)) if f.kind == "touching"] == [], "a text's own bottom padding keeps it off the tile"

    covered = """
import QtQuick

Item {
    width: 400
    height: 200

    Text { objectName: "label"; x: 30; y: 76; font.pixelSize: 20; text: "Settings" }
    Rectangle { objectName: "page"; width: 400; height: 200; color: "#111111" }
    Rectangle { objectName: "tile"; x: 20; y: 100; width: 120; height: 80; color: "#555555" }
}
"""
    assert [f for f in layout.check(scene(covered)) if f.kind == "touching"] == [], "a text a page covers is not judged against the tile on that page"


def test_a_text_cut_short_by_an_ellipsis_is_found_at_larger_text_unless_it_wraps_or_shrinks_to_fit(scene):
    view = scene("""
import QtQuick

Item {
    width: 400
    height: 200

    Text { objectName: "cut"; x: 10; y: 10; width: 80; font.pixelSize: 20; elide: Text.ElideRight; text: "A label far longer than its box" }
    Text { objectName: "fitted"; x: 10; y: 50; width: 80; font.pixelSize: 20; elide: Text.ElideRight; fontSizeMode: Text.HorizontalFit; minimumPixelSize: 8; text: "A label far longer" }
    Text { objectName: "short"; x: 10; y: 90; width: 300; font.pixelSize: 20; elide: Text.ElideRight; text: "Fits" }
}
""")
    assert [f for f in layout.check(view) if f.kind == "elided"] == []
    found = [f for f in layout.check(view, larger=True) if f.kind == "elided"]
    assert len(found) == 1 and "cut" in found[0].items[0]


def test_a_label_cut_by_a_frame_or_a_bar_two_lines_crowded_and_a_label_shrunk_below_its_siblings_are_found(scene):
    view = scene("""
import QtQuick

Item {
    width: 400
    height: 300

    Text { objectName: "cutByFrame"; x: 8; y: 30; font.pixelSize: 20; text: "Cut" }
    Rectangle { x: 14; y: 22; width: 70; height: 44; color: "transparent"; border.width: 4; border.color: "#3070ff" }
    Text { objectName: "insideFrame"; x: 130; y: 30; font.pixelSize: 20; text: "Inside" }
    Rectangle { x: 106; y: 22; width: 110; height: 44; color: "transparent"; border.width: 4; border.color: "#3070ff" }
    Item {
        x: 250; y: 22; width: 50; height: 44; clip: true
        Rectangle { width: 100; height: 44; color: "transparent"; border.width: 4; border.color: "#3070ff" }
    }
    Text { objectName: "pastTheClippedFrame"; x: 340; y: 30; font.pixelSize: 20; text: "Out" }
    HintBar { x: 0; y: 260; width: 400; height: 40 }
    Text { objectName: "inTheBar"; x: 20; y: 250; font.pixelSize: 20; text: "Runs into the bar" }
    Rectangle { x: 20; y: 120; width: 200; height: 1; color: "#808080" }
    Text { objectName: "onTheRule"; x: 20; y: 98; font.pixelSize: 20; text: "Sits on a divider" }
    Text { objectName: "clearOfTheRule"; x: 20; y: 130; font.pixelSize: 20; text: "Clear of it" }
    Column {
        x: 240; y: 100; spacing: 0
        Text { objectName: "crowdedTitle"; font.pixelSize: 24; text: "Title" }
        Text { objectName: "crowdedNote"; font.pixelSize: 24; text: "Note" }
    }
    Column {
        x: 240; y: 190; spacing: 12
        Text { objectName: "roomyTitle"; font.pixelSize: 24; text: "Title" }
        Text { objectName: "roomyNote"; font.pixelSize: 24; text: "Note" }
    }
    Text { objectName: "shrunkLabel"; x: 20; y: 180; width: 60; font.pixelSize: 24; elide: Text.ElideRight; fontSizeMode: Text.HorizontalFit; minimumPixelSize: 6; text: "A label far too long for its box" }
}
""")
    kinds = ("cut-by-frame", "in-the-bar", "on-the-rule", "crowded", "shrunk")
    larger = {
        (f.kind, name)
        for f in layout.check(view, larger=True)
        if f.kind in kinds
        for name in ("cutByFrame", "insideFrame", "pastTheClippedFrame", "inTheBar", "onTheRule", "clearOfTheRule", "crowdedTitle", "roomyTitle", "shrunkLabel")
        if name in " ".join(f.items)
    }
    assert larger == {
        ("cut-by-frame", "cutByFrame"),
        ("in-the-bar", "inTheBar"),
        ("on-the-rule", "onTheRule"),
        ("crowded", "crowdedTitle"),
        ("shrunk", "shrunkLabel"),
    }
    plain = {f.kind for f in layout.check(view) if f.kind in kinds}
    assert not plain & {"crowded", "shrunk"}, "the size checks hold the largest text size only"
