"""The layout checker: walks a window's live QML item tree and reports what a player would call a broken screen.

Kinds: off-screen, text-overflow, text-cut, text-cramped, past-the-rule, misaligned, elided, shrunk, crowded (the last two at larger text), touching, occluded, text-over-text, overshoot, weight, cut-by-frame, in-the-bar, on-the-rule. Geometry only: the items' own rectangles in scene
coordinates, in paint order, so it needs no pixels and judges the same on the software scenegraph as on the GPU.
"""

import re
import tomllib
from dataclasses import dataclass, field
from pathlib import Path

from PySide6.QtCore import QElapsedTimer, QPointF, QRectF, Qt
from PySide6.QtGui import QColor, QFont, QImage, QPainter, QPen
from PySide6.QtQml import QQmlEngine, QQmlExpression
from PySide6.QtQuick import QQuickItem
from uitest import pump, type_name

from universe_ui.models import _blank_left

# Items fainter than this are not on screen.
SEEN = 0.05
# Rectangles may differ by a pixel or two of rounding and sub-pixel layout.
SLACK = 1.5
# The share of a text a later opaque item must cover to count as hiding it.
HIDDEN = 0.12
# The share of the window an item covers to be a layer of its own: a scrim, a page background.
LAYER = 0.85
OPAQUE = 0.92
# How long after a screen opens its arrival is judged: an animation that starts wrong shows in the first frames.
ARRIVAL_MS = 400
SETTLE_MS = 350
MIN_FRAMES = 10
MAX_WAIT_MS = 6000
# A fill fainter than this, drawn past an edge, is a shadow.
SHADOW = 0.2
# A fill this dense, drawn over a text, muddles it though it does not hide it.
MUDDLES = 0.5
# The overlays a look raises over a page: what they cover is not theirs to answer for.
OVERLAYS = {"popup", "picker", "gameMenu", "confirm", "dialog", "textSheet", "folder", "prompts", "whatsNew", "searchOverlay", "modalCard", "statsRecords"}
# A scrim dimmer than this leaves what is under it readable, and so judged with what is over it.
SCRIM = 0.35
# A page's header rule is a thin line across most of the window: its ends are the margins the page's text keeps to.
RULE_HEIGHT = 2.5
RULE_SPAN = 0.7
# A wrapped text whose lines sit closer than this share of its pixel size touches itself.
CRAMPED = 1.1
# A hero's logo draws its ink within this many pixels of the left edge of the texts and buttons under it, or it reads as misplaced.
ALIGNED = 4.0
# A text that ends less than this above the top edge of a tile or picture that is not its own, or whose last lines dip under it by up to this share of its height, touches it.
TOUCH = 4.0
DIP = 0.4
# How far below a hero logo the lines it heads run, and how far from its ink one may start and still be taken as a line of the same column.
COLUMN_DEPTH = 300
COLUMN_REACH = 60
# Two lines within this share of their pixel size of each other, or a text within this many pixels of a rule, is crowded.
CROWD = 0.04
# A text drawn at less than this share of the size it asks for is set small, whatever its siblings do.
SHRUNK = 0.7
RULE_GAP = 2.0
# The thickest a divider is, and the shortest.
RICH_TEXT, MARKDOWN_TEXT = 1, 3
DIVIDER = 3.0
DIVIDER_LENGTH = 24
BARS = ("HintBar", "BottomBar")
KINDS = (
    "off-screen",
    "text-overflow",
    "text-cut",
    "text-cramped",
    "past-the-rule",
    "misaligned",
    "elided",
    "touching",
    "occluded",
    "text-over-text",
    "overshoot",
    "weight",
    "shrunk",
    "cut-by-frame",
    "in-the-bar",
    "crowded",
    "on-the-rule",
)
# The weights a look draws its text in, by look: the PS5 is Light, with DemiBold or Bold for emphasis; the others are not held to one.
WEIGHTS = {"ps5": {QFont.Weight.Light.value, QFont.Weight.DemiBold.value, QFont.Weight.Bold.value}}


@dataclass
class Node:
    item: QQuickItem
    kind: str
    rect: QRectF
    ink: QRectF
    hard: QRectF
    view: QRectF
    opacity: float
    order: int = 0
    parent: object = None
    scrolled: bool = False
    name: str = ""
    faded: object = None
    overlay: object = None
    toast: bool = False

    def seen(self):
        return self.ink.intersected(self.hard).intersected(self.view)


@dataclass
class Finding:
    kind: str
    items: list
    rect: tuple
    detail: str = ""
    extra: dict = field(default_factory=dict)

    def key(self):
        return (self.kind, tuple(self.items))


# Kinds added after the other looks were cleared: held only to the looks whose briefs have cleared them.
HELD_TO = {"text-cramped": {"reprise", "switch2", "ps5"}, "past-the-rule": {"reprise", "switch2", "ps5"}, "touching": {"ps5"}}
ALLOWED = tomllib.loads(Path(__file__).with_name("layout_allowlist.toml").read_text())


def allowed(look, kind, names, screen=None):
    """Whether layout_allowlist.toml keeps this finding: its kind, the screen when the entry names one, a piece of an item's name."""
    if look not in HELD_TO.get(kind, {look}):
        return True
    return any(e["kind"] == kind and e.get("screen", screen) == screen and e["item"] in names for e in ALLOWED.get(look, []))


def _type(item):
    return re.sub(r"(_QML(TYPE)?_\d+)+$", "", type_name(item)).removeprefix("QQuick")


def _named(item, depth=4):
    parts, at = [], item
    for _ in range(depth):
        if at is None:
            break
        parts.append(at.objectName() or _type(at))
        if at.objectName():
            break
        at = at.parentItem()
    return "/".join(reversed(parts))


# Text.ElideNone: the enum's value, as the binding reads it.
ELIDE_NONE = 3
FACTS = "[horizontalAlignment, verticalAlignment, elide, wrapMode, contentWidth, contentHeight, implicitHeight, lineCount, fontInfo.pixelSize, leftPadding, topPadding, rightPadding, bottomPadding, textFormat]"


def _facts(item):
    """A Text's alignment, elide and wrap enums and its content size: enums have no Python converter, so a binding reads them."""
    value = QQmlExpression(QQmlEngine.contextForObject(item), item, FACTS).evaluate()[0]
    return [float(v) for v in (value.toVariant() if hasattr(value, "toVariant") else value)]


def _alpha(item, name="color"):
    colour = item.property(name)
    return colour.alphaF() if isinstance(colour, QColor) else 0.0


def _text_ink(item):
    facts = _facts(item)
    left, top, right, bottom = facts[9:13]
    box = item.mapRectToScene(QRectF(left, top, item.width() - left - right, item.height() - top - bottom))
    h, v, _, _, cw, ch = facts[:6]
    h, v = int(h), int(v)
    if abs(item.height() - facts[6]) <= SLACK:
        ch = min(ch, facts[6])  # a box as tall as its text asks is the text: a line height over 1 makes contentHeight overshoot it
    left, right, top, bottom = (item.property(f"{side}Padding") or 0 for side in ("left", "right", "top", "bottom"))
    box = box.adjusted(left, top, -right, -bottom)
    x = box.x() if h in (1, 8) or h == 0 else box.right() - cw if h == 2 else box.x() + (box.width() - cw) / 2
    y = box.y() if v == 32 else box.bottom() - ch if v == 64 else box.y() + (box.height() - ch) / 2
    return QRectF(x, y, cw, ch)


def _stroke(item):
    """The width of a Rectangle's visible border, 0 when it has none: a focus frame is a transparent fill with a stroke. A border never set reads
    as the pen's default, one opaque black pixel, which no frame of the looks is drawn in."""
    value = QQmlExpression(
        QQmlEngine.contextForObject(item), item, "[border.width, border.color.r, border.color.g, border.color.b, border.color.a]"
    ).evaluate()[0]
    width, *colour = value.toVariant() if hasattr(value, "toVariant") else value
    if width == 1 and colour == [0, 0, 0, 1]:
        return 0.0
    return float(width) if colour[3] > SEEN else 0.0


def _is_text(item):
    return item.inherits("QQuickText") and item.property("text") not in (None, "")


def _kind(item):
    if _is_text(item) and str(item.property("text")).strip():
        return "text"
    if item.inherits("QQuickRectangle"):
        if _alpha(item) > SEEN:
            return "rect"
        if _stroke(item) > 0:
            return "frame"
    if item.inherits("QQuickImage") and (item.property("paintedWidth") or 0) > 0:
        return "image"
    return ""


def _alive(item):
    """PySide wraps an item a Loader is deleting as something that is no item."""
    return hasattr(item, "z")


class Tree:
    """The visible items of `window`, in the order they paint."""

    def __init__(self, window):
        self.window = window
        self.screen = QRectF(0, 0, window.width(), window.height())
        self.nodes = []
        self.by_item = {}
        self._walk(window.contentItem(), self.screen, self.screen, 1.0, False, None, (None, False))
        for i, n in enumerate(self.nodes):
            n.order = i

    def _walk(self, item, hard, view, opacity, scrolled, parent, within):
        if not item.isVisible():
            return
        opacity *= item.opacity()
        if opacity < SEEN:
            return
        rect = item.mapRectToScene(QRectF(0, 0, item.width(), item.height()))
        within = (
            within[0] or (item if item.objectName() in OVERLAYS or _type(item) in ("ActionMenu", "Lightbox") else None),
            within[1] or _type(item) == "Toast",
        )
        kind = _kind(item)
        flick = item.inherits("QQuickFlickable")
        content = item.property("contentItem") if flick else None
        children = sorted((c for c in item.childItems() if _alive(c)), key=lambda c: c.z())
        node = None
        if kind:
            node = Node(item, kind, rect, _text_ink(item) if kind == "text" else rect, hard, view, opacity, parent=parent, scrolled=scrolled)
            node.name = _named(item) + (f' "{str(item.property("text"))[:24]}"' if kind == "text" else "")
        elif item.width() > 0 and item.height() > 0:
            node = Node(item, "", rect, rect, hard, view, opacity, parent=parent, scrolled=scrolled)
        if node is not None:
            node.overlay, node.toast = within
            self.by_item[id(item)] = node
        for c in (c for c in children if c.z() < 0):
            self._child(c, item, rect, hard, view, opacity, scrolled, flick, content, node, within)
        if node is not None and kind:
            self.nodes.append(node)
        for c in (c for c in children if c.z() >= 0):
            self._child(c, item, rect, hard, view, opacity, scrolled, flick, content, node, within)

    def _child(self, child, parent, rect, hard, view, opacity, scrolled, flick, content, node, within):
        if flick and child == content:
            self._walk(child, hard, view.intersected(rect), opacity, True, node, within)
        else:
            clipped = hard.intersected(rect) if parent.clip() and not flick else hard
            self._walk(child, clipped, view, opacity, scrolled, node, within)

    def texts(self):
        return [n for n in self.nodes if n.kind == "text"]


def _area(r):
    return max(0.0, r.width()) * max(0.0, r.height()) if not r.isEmpty() else 0.0


def _meets(a, b):
    return _area(a.intersected(b))


def watch(window, weights=None, larger=False, allowed=None):
    """The findings of the screen once it settles, and of an overshoot as it arrives: a bar that animates in from a stale height is wrong
    for a few frames only, while a page sliding in overlaps the one it replaces by design."""
    found = {}

    def arriving():
        for f in _overshoot(Tree(window)):
            found.setdefault(f.key(), f)

    arriving()
    calm(window, each=arriving)
    settled = check(window, weights, larger)
    # A slow machine can call a page calm while it is still laying itself out: the findings `allowed` does not pass count once two checks 150 ms apart agree.
    for _ in range(20):
        if all(allowed and allowed(f) for f in settled):
            break
        pump(150)
        again = check(window, weights, larger)
        agreed = {f.key() for f in again} == {f.key() for f in settled}
        settled = again
        if agreed:
            break
    for f in settled:
        found.setdefault(f.key(), f)
    return list(found.values())


def check(window, weights=None, larger=False):
    """Every finding on the screen the window shows now; `weights` is the set a text may be drawn in, when the look keeps to one; `larger`
    holds the screen to the largest text size, where a label that elides has not been made to fit."""
    tree = Tree(window)
    found = []
    found += _off_screen(tree)
    found += _text_boxes(tree)
    if larger:
        found += _elided(tree)
        found += _shrunk(tree)
        found += _crowded(tree)
    found += _on_the_rule(tree)
    found += _cut_by_frame(tree)
    found += _in_the_bar(tree)
    found += _past_the_rule(tree)
    found += _misaligned(tree)
    found += _touching(tree)
    found += _occlusion(tree)
    found += _text_over_text(tree)
    found += _overshoot(tree)
    if weights:
        found += _weights(tree, weights)
    seen, unique = set(), []
    for f in found:
        if f.key() not in seen:
            seen.add(f.key())
            unique.append(f)
    return unique


def _off_screen(tree):
    out = []
    for n in tree.nodes:
        if n.kind != "text" or n.scrolled:
            continue
        r = n.ink
        inside = tree.screen.adjusted(-SLACK, -SLACK, SLACK, SLACK)
        if _area(r.intersected(tree.screen)) > 0 and not inside.contains(r):
            out.append(Finding("off-screen", [n.name], _tuple(r), "the text reaches beyond the window"))
    return out


def _weights(tree, allowed):
    out = []
    for n in tree.texts():
        weight = n.item.property("font").weight()
        weight = getattr(weight, "value", weight)
        if weight not in allowed:
            out.append(Finding("weight", [n.name], _tuple(n.ink), f"drawn in weight {weight}, which the look does not use"))
    return out


def _text_boxes(tree):
    out = []
    for n in tree.texts():
        item = n.item
        _, _, elide, wrap, cw, ch, need, lines, size = _facts(item)[:9]
        w, h = item.width(), item.height()
        if elide == ELIDE_NONE and wrap == 0 and cw > w + SLACK and w > 0:
            out.append(Finding("text-overflow", [n.name], _tuple(n.ink), f"content {cw:.0f} px wide in a box {w:.0f} px wide"))
        elif elide == ELIDE_NONE and wrap != 0 and need > h + SLACK and h > 0:
            out.append(Finding("text-overflow", [n.name], _tuple(n.ink), f"content {need:.0f} px tall in a box {h:.0f} px tall"))
        if wrap != 0 and lines > 1 and ch / lines < CRAMPED * size:
            out.append(Finding("text-cramped", [n.name], _tuple(n.ink), f"{lines} lines {ch / lines:.0f} px apart in a {size:.0f} px font"))
        shown = n.ink.intersected(n.hard)
        scrolling = n.parent is not None and _type(n.parent.item) == "Marquee"
        if not n.scrolled and not scrolling and _area(shown) > 0 and _area(n.ink) - _area(shown) > 4 + SLACK * n.ink.height():
            out.append(Finding("text-cut", [n.name], _tuple(n.ink), "an ancestor's clip cuts the text"))
    return out


def _elided(tree):
    """A text that cuts itself short with an ellipsis: at the largest text size a label wraps or fits, it is not cut."""
    return [
        Finding("elided", [n.name], _tuple(n.ink), f"shows {n.item.property('text')!r} cut short by an ellipsis")
        for n in tree.texts()
        if n.item.property("truncated")
    ]


def _shrunk(tree):
    """A text drawn smaller than the size it asks for, to fit its box: at the largest text size a label wraps or its row grows, so it is not
    set small beside siblings of the same make (another row's label drawn at the size asked), nor to a fraction of what it asked."""
    drawn = []
    for n in tree.texts():
        asked = n.item.property("font").pixelSize()
        rich = _facts(n.item)[13] in (RICH_TEXT, MARKDOWN_TEXT)  # fontInfo names the default font for a formatted text
        if asked > 0 and not rich and not _covered(tree, n):
            drawn.append((n, asked, _facts(n.item)[8]))
    kin = {}
    for n, asked, size in drawn:
        kin.setdefault((_role(n), asked), []).append(size)
    out = []
    for n, asked, size in drawn:
        if size >= asked - 0.5:
            continue
        beside = max(kin[(_role(n), asked)])
        if beside >= asked - 0.5 or size < SHRUNK * asked:
            out.append(Finding("shrunk", [n.name], _tuple(n.ink), f"drawn at {size:.0f} px where {asked:.0f} px was asked"))
    return out


def _role(n):
    """The kind of text a node is: its name without the words it shows."""
    return re.sub(r' "[^"]*"$', "", n.name)


def _crowded(tree):
    """Two lines of one block, set one under the other so close that their ink touches."""
    out = []
    texts = [t for t in tree.texts() if t.parent is not None and not t.seen().isEmpty() and not _covered(tree, t)]
    for i, a in enumerate(texts):
        for b in texts[i + 1 :]:
            if a.parent is not b.parent or a.scrolled != b.scrolled:
                continue
            upper, lower = (a, b) if a.ink.top() <= b.ink.top() else (b, a)
            across = min(upper.ink.right(), lower.ink.right()) - max(upper.ink.left(), lower.ink.left())
            gap = lower.ink.top() - upper.ink.bottom()
            size = min(_facts(upper.item)[8], _facts(lower.item)[8])
            if across > 0.5 * min(upper.ink.width(), lower.ink.width()) and -SLACK < gap < CROWD * size:
                out.append(
                    Finding("crowded", [upper.name, lower.name], _tuple(upper.ink.united(lower.ink)), f"{gap:.0f} px between two lines of a {size:.0f} px font")
                )
    return out


def _on_the_rule(tree):
    """A text that ends on a divider under it, or starts on the one over it, or is crossed by one; a divider a page covers is not there to meet."""
    out = []
    rules = [
        n for n in tree.nodes if n.kind == "rect" and min(n.rect.width(), n.rect.height()) <= DIVIDER and max(n.rect.width(), n.rect.height()) >= DIVIDER_LENGTH
    ]
    for t in tree.texts():
        seen = t.seen()
        if t.toast or seen.isEmpty() or _covered(tree, t):
            continue
        for r in rules:
            if (
                _covered(tree, r)
                or r.rect.height() > r.rect.width()
                or r.scrolled != t.scrolled
                or _ancestor(r, t)
                or (t.overlay is None) != (r.overlay is None)
            ):
                continue
            across = min(t.ink.right(), r.rect.right()) - max(t.ink.left(), r.rect.left())
            if across < 0.5 * t.ink.width():
                continue
            below, above = r.rect.top() - t.ink.bottom(), t.ink.top() - r.rect.bottom()
            if (-DIP * t.ink.height() < below < RULE_GAP) or (-DIP * t.ink.height() < above < RULE_GAP):
                out.append(Finding("on-the-rule", [t.name, r.name], _tuple(t.ink), f"the text sits within {min(below, above):.0f} px of a divider"))
                break
    return out


def _cut_by_frame(tree):
    """A text a focus frame's stroke runs through: the frame is drawn around the row the text belongs to, so a text half in and half out has outgrown it."""
    out = []
    for f in (n for n in tree.nodes if n.kind == "frame" and not n.toast):
        width = _stroke(f.item)
        inner = f.rect.adjusted(width, width, -width, -width)
        for t in tree.texts():
            seen = t.seen()
            if seen.isEmpty() or _ancestor(f, t) or (t.overlay is None) != (f.overlay is None) or t.toast or _in_a_bar(t) or _covered(tree, t):
                continue
            if _area(seen.intersected(f.seen())) > 4 and not inner.adjusted(-SLACK, -SLACK, SLACK, SLACK).contains(seen):
                out.append(Finding("cut-by-frame", [t.name, f.name], _tuple(seen), "the text runs under the stroke of a frame"))
    return out


def _covered(tree, t):
    """A text a layer of its screen mostly covers: the page under a page, a scrim, is not judged."""
    return _under_a_layer(t, _later(tree, t), _area(tree.screen))


def _in_a_bar(n):
    at = n.parent
    while at is not None:
        if _type(at.item) in BARS:
            return True
        at = at.parent
    return False


def _in_the_bar(tree):
    """A text of the page that runs into the hint bar or the bottom bar, under the glyphs the bar keeps."""
    out = []
    for bar in (n for n in tree.by_item.values() if _type(n.item) in BARS and n.rect.height() > 0 and n.opacity >= OPAQUE):
        if any(_opaque(x, MUDDLES) and _meets(bar.seen(), x.seen()) >= _area(bar.seen()) * 0.5 for x in _later(tree, bar)):
            continue
        for t in tree.texts():
            if _in_a_bar(t) or t.toast or t.overlay is not None or _area(t.seen().intersected(bar.rect)) <= 4 or _covered(tree, t):
                continue
            out.append(Finding("in-the-bar", [t.name, bar.name or _named(bar.item)], _tuple(t.seen()), "the text runs into the bar"))
    return out


def _past_the_rule(tree):
    """A text that runs past the end of the rule under the page's header, the margin the rest of the page keeps; an overlay's own rules are not the page's."""
    rules = [
        n.rect
        for n in tree.nodes
        if n.kind == "rect"
        and n.overlay is None
        and not n.scrolled
        and n.rect.height() <= RULE_HEIGHT
        and n.rect.width() >= RULE_SPAN * tree.screen.width()
        and n.rect.top() < tree.screen.height() / 4
    ]
    if not rules:
        return []
    edge = min(r.right() for r in rules)
    window = _area(tree.screen)
    return [
        Finding("past-the-rule", [n.name], _tuple(n.ink), f"the text ends at {n.ink.right():.0f}, past the header rule's end at {edge:.0f}")
        for n in tree.texts()
        if n.overlay is None
        and not n.toast
        and "hint" not in n.name.lower()
        and n.ink.right() > edge + SLACK
        and n.ink.left() < edge
        and not n.seen().isEmpty()
        and not _under_a_layer(n, _later(tree, n), window)
    ]


def _touching(tree):
    """A text that ends within a few pixels of the top edge of a tile or picture that is not its own, or dips a little under it: a label crowded onto the row below."""
    out = []
    window = _area(tree.screen)
    for t in tree.texts():
        if t.scrolled or t.toast or _area(t.seen()) < 4 or _under_a_layer(t, _later(tree, t), window):
            continue
        for x in _later(tree, t) + [n for n in tree.nodes if n.order < t.order and n.kind in ("rect", "image") and not _ancestor(n, t)]:
            if _layer(x, window) or x.scrolled or min(x.rect.width(), x.rect.height()) < 8 or (x.kind == "rect" and not _opaque(x, MUDDLES)):
                continue
            across = min(t.ink.right(), x.rect.right()) - max(t.ink.left(), x.rect.left())
            gap = x.rect.top() - t.ink.bottom()
            if across > 0.5 * t.ink.width() and -DIP * t.ink.height() < gap < TOUCH and not _backed(tree, t, x) and not _dimmed(tree, t, x, window):
                out.append(Finding("touching", [t.name, x.name], _tuple(t.ink), f"the text ends {gap:.0f} px from the top edge of {x.name}"))
                break
    return out


def _dimmed(tree, t, x, window):
    """Whether a scrim is painted between the text and the sheet over it: the text is the page behind, not a line of the sheet."""
    return any(_layer(b, window) and t.order < b.order < x.order for b in tree.nodes)


def _backed(tree, t, x):
    """Whether something painted between a tile and the text over it, a scrim or a button, holds the whole text: the text is read against that, not the tile."""
    return any(b.kind == "rect" and x.order < b.order < t.order and b.rect.contains(t.ink) and (_faded(b) or _opaque(b, MUDDLES)) for b in tree.nodes)


def _logo_ink(n):
    """Where a hero logo's ink starts: its painted picture, less the margin its file leaves transparent."""
    item = n.item
    painted = item.property("paintedWidth") or 0
    align = int(QQmlExpression(QQmlEngine.contextForObject(item), item, "horizontalAlignment").evaluate()[0])
    left = n.rect.x() if align == 1 else n.rect.right() - painted if align == 2 else n.rect.x() + (n.rect.width() - painted) / 2
    return left + _blank_left(item.property("source").toString()) * painted


def _misaligned(tree):
    """A hero's logo whose ink starts off the left edge of the texts and buttons under it in its column: the margin its file leaves makes the title look indented."""
    out = []
    for logo in (n for n in tree.nodes if n.kind == "image" and "heroLogo" in n.name and not n.seen().isEmpty()):
        ink = _logo_ink(logo)
        pills = [n for n in tree.nodes if n.kind == "rect" and (n.item.property("radius") or 0) >= min(n.item.width(), n.item.height()) / 2 - 0.5]
        # A button's label starts where its button's padding ends, not where the column does.
        lines = pills + [n for n in tree.texts() if not any(p.rect.contains(n.rect) for p in pills)]
        below = [n for n in lines if logo.rect.bottom() - SLACK <= n.rect.top() <= logo.rect.bottom() + COLUMN_DEPTH]
        at = logo.parent
        while at is not None and not any(_ancestor(at, n) for n in below):
            at = at.parent
        for n in (n for n in below if at is not None and _ancestor(at, n)):
            edge = n.ink.left() if n.kind == "text" else n.item.parentItem().mapToScene(QPointF(n.item.x(), 0)).x()
            if ALIGNED < abs(edge - ink) <= COLUMN_REACH:
                out.append(
                    Finding("misaligned", [logo.name, n.name], _tuple(logo.rect), f"the logo's ink starts at {ink:.0f}, the line under it at {edge:.0f}")
                )
    return out


def _tuple(r):
    return (round(r.x()), round(r.y()), round(r.width()), round(r.height()))


def _covers(front, back):
    """The share of `back`'s visible rectangle `front` hides."""
    visible = back.seen()
    return _meets(visible, front.seen()) / _area(visible) if _area(visible) else 0.0


def _faded(n):
    """A rectangle whose gradient runs out to a transparent stop: its colour is opaque but its far end is not."""
    if n.faded is None:
        value = QQmlExpression(QQmlEngine.contextForObject(n.item), n.item, "gradient ? Array.from(gradient.stops, s => s.color.a) : []").evaluate()[0]
        n.faded = any(a < OPAQUE for a in (value.toVariant() if hasattr(value, "toVariant") else value))
    return n.faded


def _opaque(n, floor=OPAQUE):
    return n.kind == "rect" and _alpha(n.item) * n.opacity >= floor and not _faded(n)


def _layer(n, window):
    """A node that covers the window and is not a fade: a page's backdrop, an overlay's scrim."""
    if n.kind not in ("rect", "image") or _area(n.seen()) < LAYER * window:
        return False
    return n.kind == "image" or (_alpha(n.item) * n.opacity >= SCRIM and not _faded(n))


def _occlusion(tree):
    out = []
    window = _area(tree.screen)
    for t in tree.texts():
        if _area(t.seen()) < 4:
            continue
        later = _later(tree, t)
        if _under_a_layer(t, later, window):
            continue
        for x in later:
            if (_opaque(x, MUDDLES) or x.kind == "image") and _covers(x, t) >= HIDDEN and _covers(x, t) < 0.999:
                out.append(Finding("occluded", [t.name, x.name], _tuple(t.seen()), f"{_covers(x, t):.0%} of the text is under it"))
                break
    return out


def _later(tree, t):
    """The rectangles and images painted after the text, other than its own parents and the toasts, that its screen layer can see."""
    return [
        x
        for x in tree.nodes
        if x.order > t.order and x.kind in ("rect", "image") and not _ancestor(x, t) and not x.toast and (t.overlay is not None or x.overlay is None)
    ]


def _under_a_layer(t, later, window):
    """A text a page's later layer (an overlay's scrim, a page over it) mostly covers: the page under it is not judged."""
    return any(_layer(x, window) and _meets(t.seen(), x.seen()) >= _area(t.seen()) * 0.5 for x in later)


def _ancestor(node, of):
    at = of.parent
    while at is not None:
        if at is node:
            return True
        at = at.parent
    return False


def _text_over_text(tree):
    out = []
    window = _area(tree.screen)
    ts = [t for t in tree.texts() if _area(t.seen()) >= 4]
    for i, a in enumerate(ts):
        for b in ts[i + 1 :]:
            both = a.seen().intersected(b.seen())
            if _area(both) < 4 or _area(both) < 0.05 * min(_area(a.seen()), _area(b.seen())):
                continue
            if a.overlay is None and b.overlay is not None:
                continue
            if a.scrolled != b.scrolled:
                continue
            if a.item.property("text") == b.item.property("text") and abs(a.item.height() - b.item.height()) < 2:
                continue
            between = [
                x for x in tree.nodes if a.order < x.order < b.order and (_layer(x, window) or (_opaque(x) and _meets(both, x.seen()) >= _area(both) * 0.9))
            ]
            if between:
                continue
            out.append(Finding("text-over-text", [a.name, b.name], _tuple(both), "two texts draw over each other"))
    return out


def _overshoot(tree):
    out = []
    for n in tree.nodes:
        if n.kind not in ("rect", "image") or n.parent is None or n.scrolled:
            continue
        p = n.parent.rect
        r = n.rect.intersected(n.hard)
        if (
            r.isEmpty()
            or p.isEmpty()
            or _shadow(n)
            or _handle(n)
            or _grown(n)
            or _type(n.parent.item) == "Scrollbar"
            or (n.rect.contains(p) and _bleeds(n.rect, p))
        ):
            continue
        if r.left() < p.left() - SLACK or r.right() > p.right() + SLACK or r.top() < p.top() - SLACK or r.bottom() > p.bottom() + SLACK:
            out.append(Finding("overshoot", [n.name, n.parent.name or _named(n.parent.item)], _tuple(r), f"drawn outside its parent {_tuple(p)}"))
    return out


def _bleeds(r, p):
    """A backdrop a few pixels past its parent on every side, or a strip joined to its neighbour, is drawn so on purpose."""
    excess = max(p.left() - r.left(), r.right() - p.right(), p.top() - r.top(), r.bottom() - p.bottom())
    return excess <= max(8.0, 0.25 * min(p.width(), p.height()))


def _shadow(n):
    """A faint fill past its parent's edge is a shadow or a halo."""
    return n.kind == "rect" and _alpha(n.item) * n.opacity < SHADOW


def _grown(n):
    """An item scaled up, as a focused one is, spills over its parent by design."""
    at = n.item
    while at is not None and at != n.parent.item:
        if abs(at.scale() - 1) > 0.001:
            return True
        at = at.parentItem()
    return False


def _handle(n):
    """A dot or pill: a knob rides over its track's ends by design."""
    radius = n.item.property("radius") or 0
    return n.kind == "rect" and radius >= min(n.rect.width(), n.rect.height()) / 2 - 0.5


def highlight(image, findings):
    """`image` (a window grab) with each finding's rectangle outlined."""
    out = image.convertToFormat(QImage.Format.Format_RGB32)
    p = QPainter(out)
    p.setPen(QPen(QColor("#ff2d55"), 3))
    for f in findings:
        x, y, w, h = f.rect
        p.drawRect(QRectF(x - 2, y - 2, w + 4, h + 4))
    p.end()
    return out


def calm(window, max_ms=700, each=None):
    """Until the window stops changing, or it is clear something always moves; `each` hears every frame polled."""
    prev, quiet, frames = None, 0, 0
    clock = QElapsedTimer()
    clock.start()
    while clock.elapsed() < max_ms or (frames < MIN_FRAMES and clock.elapsed() < MAX_WAIT_MS):
        pump(50)
        frames += 1
        if each and clock.elapsed() <= ARRIVAL_MS:
            each()
        cur = window.grabWindow().scaled(160, 90, Qt.AspectRatioMode.IgnoreAspectRatio)
        if prev is not None and _same(prev, cur):
            quiet += 1
            if quiet >= 2 and clock.elapsed() >= SETTLE_MS:
                return True
        else:
            quiet = 0
        prev = cur
    return False


def _same(a, b):
    pa, pb = bytes(a.constBits()), bytes(b.constBits())
    return pa == pb or sum(1 for i in range(0, len(pa), 4) if abs(pa[i] - pb[i]) + abs(pa[i + 1] - pb[i + 1]) + abs(pa[i + 2] - pb[i + 2]) > 30) < 3
