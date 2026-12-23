"""Walks every screen of a look by its keys, on the fake core, and writes what it found: the graph, a shot per state, the findings."""

import gc
import hashlib
import json
import re
import sys
import time
import traceback
from collections import deque
from dataclasses import dataclass, field
from pathlib import Path

import layout
from looks import Look, adapter, folder
from PySide6.QtCore import QElapsedTimer, QObject, QRectF, Qt
from PySide6.QtQml import QQmlExpression
from PySide6.QtQuick import QQuickItem
from PySide6.QtTest import QTest
from uitest import meta_levels, pump, type_name, until

KIT = folder("switch2").parent / "kit"
KEYS = {
    "Up": Qt.Key.Key_Up,
    "Down": Qt.Key.Key_Down,
    "Left": Qt.Key.Key_Left,
    "Right": Qt.Key.Key_Right,
    "A": Qt.Key.Key_Return,
    "B": Qt.Key.Key_Escape,
}
MOVES = {"Up", "Down", "Left", "Right"}
# Pressed only where the hint bar shows them.
HINTED = {"X": Qt.Key.Key_I, "Y": Qt.Key.Key_F, "Start": Qt.Key.Key_F1, "LB": Qt.Key.Key_Q, "RB": Qt.Key.Key_E}
# B presses from any state to home, at most.
HOME_WITHIN = 8
# Cursor states expanded per region before its moves wait for the rest: a grid's every cell is not a new screen.
PER_REGION = 10
# Suspects of B never getting home walked again, at most: each costs a new window.
CONFIRMED = 15
# The share of the budget the walk may use: the rest is the judge's, which replays each suspect from a new window.
WALK_SHARE = 0.75
FLOOR_MS = 60
# A known state not back by then is waited for as any other screen is.
ARRIVED_MS = 300
QUIET_MS = 40
# Tries of a button in a region that found no page earlier ones had: the button is worked out there.
SATURATED = 6
# States of one page expanded before only the keys no state of its region has tried are still walked to.
PER_PAGE = 40
# So many states expanded of a page count as one press further.
WALKED = 5
# How many presses nearer a state counts when its page names a page not yet reached.
DIRECTED = 20
FORCED = 100
# States walked in one section of a page before its other sections get their turn, and what each such turn costs: more than any distance.
STRETCH = 4
TURN = 25
# Presses of one walk that may land elsewhere than known and still have its way measured again.
ASTRAY = 8
# Longer text is an excerpt, cut on purpose.
EXCERPT = 60
# Long enough for any sheet to show once it has the focus.
SHOWN_MS = 800
# A property that names data rather than where the cursor stands.
NOT_CURSOR = {
    "shown",
    "guestId",
    "lastSession",
    "launchedSession",
    "openSound",
    "title",
    "alt",
    "subSource",
    "lastShown",
    "settingsLanding",
    "heroShown",
    "sideShown",
    "rowMoved",
}
# Text typed on a keyboard: whether there is some, not what, or every letter is a new state.
TYPED = {"query", "text", "typed", "search"}

SMALL = (160, 90)
TINY = (80, 45)
BUTTONS = {"X", "Y", "Start"}

# Run with the window's content item as scope; %d is the longest label length checked.
TRUNCATED = """(function () {
    var out = [];
    function walk(item, opacity) {
        opacity *= item.opacity;
        if (!item.visible || opacity < 0.05)
            return;
        // A path is elided on purpose: its end or middle is what tells it apart.
        var path = /^[\\/~]/.test(String(item.text));
        // The name on a thumbnail stands in for its picture; the row beside it has it whole.
        var thumbnail = item.objectName === "tileTitle" && item.width * 20 < width;
        if (item.truncated === true && item.elide !== undefined && !path && !thumbnail && String(item.text).length > 0 && String(item.text).length <= %d) {
            var at = item.mapToItem(null, 0, 0);
            if (at.x < width && at.y < height && at.x + item.width > 0 && at.y + item.height > 0)
                out.push(String(item.text));
        }
        for (var i = 0; i < item.children.length; i++)
            walk(item.children[i], opacity);
    }
    for (var i = 0; i < children.length; i++)
        walk(children[i], 1);
    return out;
})()"""


@dataclass
class State:
    key: str
    page: str
    chain: list
    cursor: dict
    path: list
    home: bool
    keys: list
    shot: str = ""
    edges: dict = field(default_factory=dict)
    findings: list = field(default_factory=list)
    expanded: bool = False
    picture: object = None
    region: str = ""
    shape: str = ""

    def untried(self):
        return [k for k in self.keys if k not in self.edges]


def section(state):
    """The section of its page a state stands in, None on a page that has none."""
    found = re.search(rf"\b{re.escape(state.page)}\.section=(\S+)", state.key)
    return found and found.group(1)


def _small(window):
    return window.grabWindow().scaled(*SMALL, Qt.AspectRatioMode.IgnoreAspectRatio, Qt.TransformationMode.SmoothTransformation)


def changed_pixels(a, b, tolerance=30, limit=3):
    """How many pixels of two equal-sized images differ by more than `tolerance` (summed over R, G and B), counted up to `limit`."""
    pa, pb = bytes(a.constBits()), bytes(b.constBits())
    changed, stride = 0, a.bytesPerLine()
    for row in range(0, len(pa), stride):
        if pa[row : row + stride] == pb[row : row + stride]:
            continue
        for i in range(row, row + stride, 4):
            if abs(pa[i] - pb[i]) + abs(pa[i + 1] - pb[i + 1]) + abs(pa[i + 2] - pb[i + 2]) > tolerance:
                changed += 1
                if changed >= limit:
                    return changed
    return changed


def _qml_type(item):
    name = type_name(item)
    return name.split("_QMLTYPE_")[0] if "_QMLTYPE_" in name else ""


def _rows(value):
    """A short name for a menu's rows by their actions or keys (a picker's by its labels, less their live detail), "" for any other list."""
    value = value.toVariant() if hasattr(value, "toVariant") else value
    if not isinstance(value, list) or not value:
        return ""
    if all(isinstance(v, dict) and ("action" in v or "act" in v or "key" in v or v.get("heading")) for v in value):
        names = [str(v.get("action", v.get("act", v.get("key", v.get("label"))))) for v in value]
    elif all(isinstance(v, str) for v in value):
        names = [v.partition(" · ")[0] for v in value]
    else:
        return ""
    return "rows:" + hashlib.sha1("\n".join(names).encode()).hexdigest()[:6]


def _cursor_props(item):
    """The writable int, string and bool properties a QML file declares on `item`: where its cursor stands, what it has open."""
    out = {}
    for name, props in meta_levels(item):
        if "_QML" not in name:
            break
        for prop, kind, writable in props:
            if not writable or prop in NOT_CURSOR:
                continue
            # A menu's list swapped for another under the same cursor: Media and Manage pushed over the game menu.
            if kind == "QVariant" and (rows := _rows(item.property(prop))):
                out[prop] = rows
            if kind not in ("int", "QString", "bool"):
                continue
            value = item.property(prop)
            if prop in TYPED:
                value = "typed" if value else ""
            elif isinstance(value, str) and (len(value) > 24 or " " in value or "/" in value):
                continue
            out[prop] = value
    if name in ("QQuickListView", "QQuickGridView", "QQuickPathView"):
        out["currentIndex"] = item.property("currentIndex")
    return out


def memory_mb():
    """The process's own memory, swapped out or not, what it maps from files left out."""
    with open("/proc/self/status") as status:
        return sum(int(line.split()[1]) for line in status if line.startswith(("RssAnon", "VmSwap"))) // 1024


def dirs(look):
    root = folder(look)
    return [root, root / "pages", root / "ui"]


def _own_name(path):
    """The objectName a file's root carries, its own or the kit's page it is made from; None when neither says."""
    text = path.read_text()
    if named := re.search(r'^    objectName: "(\w+)"', text, re.MULTILINE):
        return named.group(1)
    base = re.search(r"^Kit\.(\w+) \{", text, re.MULTILINE)
    return _own_name(KIT / f"{base.group(1)}.qml") if base else None


def page_objects(look):
    """Each page file's stem against the objectName the page carries, which is the stem's own unless the file says otherwise."""
    stems = {path: path.stem[0].lower() + path.stem[1:] for path in (folder(look) / "pages").glob("*.qml")}
    return {stem: _own_name(path) or stem for path, stem in stems.items()}


def page_names(look):
    """The objectName of every page the look opens: the pages/ files its QML names, not the components that sit beside them."""
    files = [p for d in dirs(look) for p in d.glob("*.qml")]
    objects = page_objects(look)
    named = {m[0].lower() + m[1:] for f in files for m in re.findall(r'"(?:pages/)?([A-Z]\w*Page)(?:\.qml)?"', f.read_text())}
    return {objects[m] for m in named & objects.keys()}


def page_links(look):
    """For each page or sheet a look's files define, the pages its file, or the kit's it is made from, names: where its keys may lead."""
    objects = page_objects(look)
    out = {}
    for d in dirs(look):
        for path in [*d.glob("*.qml"), *d.glob("*.js")]:
            text = path.read_text()
            if base := re.search(r"^Kit\.(\w+) \{", text, re.MULTILINE):
                text += (KIT / f"{base.group(1)}.qml").read_text()
            named = {m[0].lower() + m[1:] for m in re.findall(r'"(?:pages/)?([A-Z]\w*Page)(?:\.qml)?"', text)}
            stem = path.stem[0].lower() + path.stem[1:]
            out.setdefault(objects.get(stem, stem), set()).update(objects[m] for m in named & objects.keys())
    return out


def page_steppers(look):
    """The objectName of every page or sheet whose file answers the page-step keys, which no hint bar shows."""
    files = [p for d in dirs(look) for p in d.glob("*.qml")]
    return {p.stem[0].lower() + p.stem[1:] for p in files if re.search(r"is(Prev|Next)Page", p.read_text())}


class Explorer:
    def __init__(self, api, fake, name, out, width=1280, height=720, presses=3000, budget_s=1800, log=None):
        assert type(fake.core).__name__ == "FakeCore", "the explorer presses A on games: never on the real core"
        self.api = api
        self.fake = fake
        self.name = name
        self.steppers = page_steppers(name)
        self.pages = page_names(name)
        self.opens = page_links(name)
        for page, named in adapter(name).SIGNALLED.items():
            self.opens.setdefault(page, set()).update(named)
        self.out = Path(out)
        self.size = (width, height)
        self.presses = presses
        self.budget_s = budget_s
        self.log = log or list
        self.states = {}
        self.findings = []
        self.steps = 0
        self.resets = 0
        self.uncapped = False
        self.look = None
        self.current = None
        self.started = 0.0
        self.alias = {}
        self.mismatches = []
        self.discovered = {}
        self.by_region = {}
        self.active = {}
        self.last = None
        self.spent = {}
        self.complete = False
        self.memory = []
        self._slot_errors = []
        self._quits = []
        self._launches = []
        fake.launchRequested.connect(self._launches.append)

    def open(self):
        self.close()
        self.look = Look(self.api, self.name, *self.size)
        self.look.engine.quit.connect(lambda: self._quits.append(True))
        self.settle()

    def close(self):
        """The window and its engine gone, not kept: each holds up to 100 MB. A wrapper left over an object its engine deletes would
        stand for whatever takes the address next, so the collector runs before and after."""
        if self.look is None:
            return
        self.look._root = None
        gc.collect()
        self.look.close()
        self.look = None
        gc.collect()

    def settle(self, max_ms=2500):
        """Until the window stops drawing, or its picture stops changing where something always moves."""
        window = self.look.window
        timer = QElapsedTimer()
        timer.start()
        drawn = [0]

        def swapped():
            drawn[0] = timer.elapsed()

        window.frameSwapped.connect(swapped)
        prev, quiet, sampled = _small(window), 0, 0
        try:
            while timer.elapsed() < max_ms:
                pump(20)
                # A press can start its transition a frame or two late: 150 ms before calling a still window settled.
                if timer.elapsed() >= FLOOR_MS and timer.elapsed() - drawn[0] >= QUIET_MS:
                    return True
                if timer.elapsed() - sampled >= 60:
                    sampled = timer.elapsed()
                    cur = _small(window)
                    quiet = quiet + 1 if changed_pixels(prev, cur) < 3 else 0
                    prev = cur
                    if quiet >= 3:
                        return True
            return False
        finally:
            window.frameSwapped.disconnect(swapped)

    def arrive(self, expected):
        """Until the state `expected` is the one shown, or the window is still: three presses in four only walk back to a known screen."""
        timer = QElapsedTimer()
        timer.start()
        seen = 0
        while timer.elapsed() < ARRIVED_MS:
            pump(20)
            seen = seen + 1 if self.alias.get(self.observe()[0]) == expected else 0
            if seen >= 2 and timer.elapsed() >= FLOOR_MS:
                return
        self.settle()

    def press(self, key, expected=None):
        QTest.keyClick(self.look.window, HINTED.get(key) or KEYS[key])
        self.steps += 1
        if self.steps % 100 == 0:
            self.memory.append(memory_mb())
        if expected in self.states:
            self.arrive(expected)
        else:
            self.settle()
        # A launch plays its overlay before it asks the core.
        until(
            lambda: self._launches or self.api.theme.current != self.name or not self.look.root.property("launching"),
            "the launch overlay never ended",
            10000,
        )

    def hint_list(self):
        root = self.look.root
        if self.look.stacked:
            hints = root.property("hints")
        else:
            bar = self.look.window.findChild(QObject, "hintBar")
            hints = bar.property("hints") if bar is not None else []
        hints = hints.toVariant() if hasattr(hints, "toVariant") else hints
        return hints or []

    def hints(self):
        glyphs = set()
        for h in self.hint_list():
            glyphs.update(str(h.get("glyph", "")).split())
        return glyphs

    def hint_shape(self):
        """What the hint bar says, glyphs and labels: a tile that answers a key differently from its neighbours hints differently."""
        return "|".join(sorted(f"{h.get('glyph', '')}:{h.get('label', '')}" for h in self.hint_list()))

    def is_home(self):
        root = self.look.root
        if self.look.api.lock.locked or self.look.api.lock.asking:
            return False
        if self.look.stacked:
            return bool(root.property("onHome")) and not root.property("modal")
        overlays = [self.look.window.findChild(QObject, n) for n in ("confirm", "prompts")]
        page = root.property("activePage")
        return (
            root.property("tabIndex") == 0
            and not any(root.property(p) for p in ("subOpen", "detailOpen", "searchOpen", "menuOpen", "launching"))
            and not any(o is not None and o.property("open") for o in overlays)
            and not (page is not None and page.property("modal"))
        )

    def observe(self):
        window = self.look.window
        focus = window.activeFocusItem()
        chain, cursor = [], {}
        item = focus
        # The look's own root holds global state, not a cursor.
        while isinstance(item, QQuickItem) and isinstance(item.parentItem(), QQuickItem) and item.parentItem().objectName() != "look":
            if item.objectName():
                chain.append(item.objectName())
            for k, v in _cursor_props(item).items():
                cursor.setdefault(f"{item.objectName() or _qml_type(item) or 'item'}.{k}", v)
            item = item.parentItem()
        for name in self.look.CURSORS.get(next(iter(chain), ""), ()):
            for k, v in _cursor_props(self.look.window.findChild(QObject, name)).items():
                cursor.setdefault(f"{name}.{k}", v)
        chain.reverse()
        if focus is not None and not focus.objectName() and _qml_type(focus):
            chain.append(_qml_type(focus))
        page = next((n for n in chain if n.endswith("Page")), chain[0] if chain else "")
        if self.look.stacked and page == "bottomBar":
            page = "homePage"
        key = "/".join(chain) + " " + " ".join(f"{k}={v}" for k, v in sorted(cursor.items()))
        return key, page, chain, cursor, focus

    def checks(self, state, focus):
        window = self.look.window
        found = []
        if focus is None:
            found.append(("no-focus", "no item has the active focus"))
        elif not state.chain:
            found.append(("no-focus", "no page or overlay holds the focus: it sits on the look itself"))
        else:
            screen = QRectF(0, 0, window.width(), window.height())

            def unseen():
                rect = focus.mapRectToScene(QRectF(0, 0, focus.width(), focus.height()))
                return not focus.isVisible() or (focus.width() > 0 and focus.height() > 0 and not rect.intersects(screen))

            # A sheet takes the focus a moment before it shows: only one still unseen after that is lost.
            if unseen():
                pump(SHOWN_MS)
            if window.activeFocusItem() is focus and unseen():
                found.append(("focus-unseen", f"the focused {state.chain[-1]} is hidden or off screen"))
        found.extend(("truncated", text) for text in self.truncated())
        drawn = layout.check(window)
        if drawn:
            # A press settles fast: what a transition still has on screen is judged again once the window is still.
            layout.calm(window)
            drawn = layout.check(window)
        found.extend((f"layout:{f.kind}", f"{' | '.join(f.items)}: {f.detail}") for f in drawn if not self.look.by_design(f))
        return found

    def truncated(self):
        """The cut short labels on screen. Walked in QML: a Python wrapper per item would outlive the items a page unloads."""
        found = QQmlExpression(self.look.engine.rootContext(), self.look.window.contentItem(), TRUNCATED % EXCERPT).evaluate()[0]
        found = found.toVariant() if hasattr(found, "toVariant") else found
        return [str(t) for t in found or []]

    def record(self, path, move=None):
        """The state on screen, a known one when only a cursor the screen does not show tells them apart."""
        key, page, chain, cursor, focus = self.observe()
        # A region is the named items and the zone-like strings; its cursors are the values moves within it change.
        region = "/".join(chain) + " " + " ".join(f"{k}={v}" for k, v in sorted(cursor.items()) if isinstance(v, str))
        last, self.last = self.last, (region, cursor)
        if move in MOVES and last is not None and last[0] == region:
            self.active.setdefault(region, set()).update(k for k in cursor.keys() | last[1].keys() if cursor.get(k) != last[1].get(k))
        if key in self.alias:
            return self.states[self.alias[key]]
        active = self.active.get(region, set())
        picture = _small(self.look.window).scaled(*TINY)
        for known in self.by_region.get(region, ()):
            if all(known.cursor.get(k) == cursor.get(k) for k in active) or changed_pixels(known.picture, picture) <= 2:
                self.alias[key] = known.key
                return known
        hinted = self.hints()
        home = self.is_home()
        # A screen that hints nothing may still answer them: the PS5's home hides its strip. Home keeps the tab a page step chose
        # across windows, so a walk's replays would start elsewhere.
        steps = page in self.steppers and not home
        keys = list(KEYS) + sorted(k for k in HINTED if k in hinted or (not hinted and k in BUTTONS) or (k in ("LB", "RB") and steps))
        state = State(key, page, chain, cursor, list(path), home, keys)
        state.picture = picture
        state.shape = self.hint_shape()
        state.region = region
        self.by_region.setdefault(state.region, []).append(state)
        self.states[key] = state
        if page not in self.discovered:
            self.discovered[page] = [self.steps, round(time.monotonic() - self.started)]
        self.alias[key] = key
        state.findings = self.checks(state, focus)
        shot = hashlib.sha1(f"{self.name} {key}".encode()).hexdigest()[:12] + ".png"
        self.look.window.grabWindow().save(str(self.out / "shots" / shot))
        state.shot = shot
        return state

    def step(self, key, expected=None):
        before = self.current
        errors = len(self._slot_errors)
        self._launches.clear()
        began = time.monotonic()
        self.press(key, expected)
        spent = self.spent.setdefault(before.page, [0, 0.0])
        spent[0] += 1
        spent[1] = round(spent[1] + time.monotonic() - began, 1)
        if self._launches:
            before.edges[key] = "launch:" + self._launches[0]
            self.open()
            self.current = self.record([])
        elif self.api.theme.current != self.name:
            before.edges[key] = "look:" + self.api.theme.current
            self.open()
            self.current = self.record([])
        elif self._quits:
            self._quits.clear()
            before.edges[key] = "quit"
            self.open()
            self.current = self.record([])
        else:
            self.current = self.record([*before.path, key], key)
            before.edges[key] = self.current.key
        for w in [*self.log(), *self._slot_errors[errors:]]:
            before.findings.append(("warning", f"{key}: {w}"))

    def home(self):
        self.resets += 1
        for _ in range(HOME_WITHIN + 2):
            if self.current.home:
                return
            self.step("B")
        self.open()
        self.current = self.record([])

    def b_home(self, state):
        """B pressed from `state`, reached again from a new window, until home: the presses it took, None when home never came."""
        self.open()
        self.current = self.record([])
        for k in state.path:
            self.step(k)
        if self.current.page != state.page:
            return 0
        for presses in range(HOME_WITHIN + 1):
            if self.current.home:
                return presses
            self.step("B")
        return None

    def routes(self, start, moved=None):
        """The keys from `start` to every state; `moved` has the states a page no longer opens on, and the one it opens on instead."""
        seen = {start.key: []}
        queue = deque([start])
        while queue:
            s = queue.popleft()
            for k, end in s.edges.items():
                target = moved[end] if moved and end in moved and self.states[end].page != s.page else end
                if target in self.states and target not in seen:
                    seen[target] = [*seen[s.key], k]
                    queue.append(self.states[target])
        return seen

    def go(self, goal):
        """Walks to `goal` along known edges, planning again after each press: a page that remembers its cursor lands elsewhere."""
        shortest = len(self.depth.get(goal.key, goal.path))
        budget = 2 * shortest + 12
        homed = opened = False
        astray, moved = 0, {}
        while self.current.key != goal.key and budget > 0:
            keys = self.routes(self.current, moved).get(goal.key)
            if keys is None or (not homed and len(keys) > shortest + 2):
                if not homed:
                    homed = True
                    self.home()
                elif not opened:
                    opened = True
                    self.open()
                    self.current = self.record([])
                    moved.clear()
                    # A key that opens a page where it was left has forgotten where a new window lands: the way that found the goal knows.
                    if goal.key not in self.routes(self.current):
                        for k in goal.path:
                            self.step(k)
                else:
                    return False
                continue
            before = self.current
            expected = before.edges.get(keys[0])
            expected = moved.get(expected, expected)
            self.step(keys[0], expected)
            budget -= 1
            if self.current.key != expected:
                self.mismatches.append({"key": keys[0], "expected": expected, "got": self.current.key})
                # A page that opens where it was left does so by every key that opens it.
                if expected in self.states and self.states[expected].page != before.page:
                    moved[expected] = self.current.key
                astray += 1
                if astray <= ASTRAY:
                    shortest = max(shortest, len(self.routes(self.current, moved).get(goal.key, ())))
                    budget = max(budget, 2 * shortest + 12)
        return self.current.key == goal.key

    def outcome(self, state, key):
        target = state.edges.get(key, "")
        known = self.states.get(target)
        return known.page if known is not None else target.partition(":")[0]

    def alike(self, state):
        """The states of this one's region that hint the same: the tiles that answer a key as it does."""
        return [s for s in self.by_region.get(state.region, ()) if s.shape == state.shape]

    def diverse(self, state, key):
        """Whether `key` led to more than one page across this state's region: a menu's rows, not a grid's tiles."""
        return len({self.outcome(s, key) for s in self.alike(state) if key in s.edges}) > 1

    def saturated(self, state, key):
        """Whether `key` in this state's region stopped finding pages: its last tries led only where earlier ones had."""
        tries = [self.outcome(s, key) for s in self.alike(state) if key in s.edges]
        return len(tries) >= SATURATED and set(tries[:-SATURATED]) >= set(tries[-SATURATED:]) and bool(tries[:-SATURATED])

    def leads(self, page):
        """The pages `page` may open; the rows of a menu are the theme's own, whichever page raised it."""
        return self.opens.get(page, set()) | (self.opens.get("theme", set()) if page not in self.pages else set())

    def turns(self):
        """The moves that change the section of a page, by what holds the focus, and those each section has tried: a page opened from
        one section's rows waits behind the others."""
        moves, tried = set(), set()
        for s in self.states.values():
            for key in MOVES & s.edges.keys():
                tried.add((*s.chain, section(s), key))
                target = self.states.get(s.edges[key])
                if target is not None and target.chain == s.chain and section(target) != section(s):
                    moves.add((*s.chain, key))
        return moves, tried

    def next_goal(self, failed):
        self.depth = self.routes(self.origin)
        near = self.routes(self.current)
        expanded, by_page, by_section = {}, {}, {}
        for s in self.states.values():
            if s.expanded:
                expanded[s.region] = expanded.get(s.region, 0) + 1
                by_page[s.page] = by_page.get(s.page, 0) + 1
                by_section[*s.chain, section(s)] = by_section.get((*s.chain, section(s)), 0) + 1
        best = None
        unreached = self.pages - self.discovered.keys()
        capped = not (self.uncapped and unreached)
        turning, tried = self.turns() if unreached else (set(), set())
        for s in self.states.values():
            untried = s.untried()
            if not untried or failed.get(s.key, 0) >= 3:
                continue
            far = len(near[s.key]) if s.key in near else 99
            crowded = capped and not s.expanded and expanded.get(s.region, 0) >= PER_REGION
            # Pages whose file names a page the walk has yet to reach are asked first: the way to it is one of their keys.
            bonus = (DIRECTED if capped else FORCED) if self.leads(s.page) & unreached else 0
            full = capped and by_page.get(s.page, 0) >= PER_PAGE
            for key in untried:
                new = not any(key in t.edges for t in self.alike(s))
                if key in MOVES:
                    # Moving within a crowded region only finds more of the same rows.
                    if (crowded or full) and not bonus:
                        continue
                    rank = 1
                elif new:
                    rank = 0
                elif full and not bonus and not self.diverse(s, key):
                    continue
                else:
                    rank = 9 if (crowded or (capped and self.saturated(s, key))) and not bonus else 1
                # Nearest first: a button the region never tried is worth a walk of four presses; at a tie, a button before a move.
                # A page already much walked gives way, or one of many rows takes the whole walk.
                # A row opens its page under A: the other buttons answer alike on every row of their region.
                led = bonus if new or key == "A" or key in MOVES else 0
                if bonus and (*s.chain, key) in turning and (*s.chain, section(s), key) not in tried:
                    led = FORCED
                elif bonus and section(s) is not None and (key == "A" or key in MOVES):
                    led = max(bonus, FORCED - TURN * (1 + by_section.get((*s.chain, section(s)), 0) // STRETCH))
                order = (4 * rank + min(far, 20) + by_page.get(s.page, 0) // WALKED - led, key in MOVES, len(self.depth.get(s.key, s.path)))
                if best is None or order < best[0]:
                    best = (order, s, key)
        return best[1:] if best else (None, None)

    def past_half(self):
        """Half the walk's presses or time spent: a page still unreached by then is walked to however far."""
        return self.steps >= self.presses / 2 or time.monotonic() - self.started >= self.budget_s * WALK_SHARE / 2

    def crawl(self):
        (self.out / "shots").mkdir(parents=True, exist_ok=True)
        previous_hook = sys.excepthook

        def hook(*exc):
            self._slot_errors.append("".join(traceback.format_exception(*exc)).strip().splitlines()[-1])
            previous_hook(*exc)

        sys.excepthook = hook
        self.started = time.monotonic()
        try:
            self.open()
            self.current = self.origin = self.record([])
            self.depth = {}
            failed = {}
            while self.steps < self.presses and time.monotonic() - self.started < self.budget_s * WALK_SHARE:
                goal, key = self.next_goal(failed)
                if not self.uncapped and self.pages - self.discovered.keys() and self.past_half():
                    self.uncapped = True
                    continue
                if goal is None and not self.uncapped and self.pages - self.discovered.keys():
                    # The caps that keep a walk short must not hide a page: with a page still unreached they come off.
                    self.uncapped = True
                    continue
                if goal is None:
                    break
                if not self.go(goal):
                    failed[goal.key] = failed.get(goal.key, 0) + 1
                    continue
                goal.expanded = True
                if key in goal.untried():
                    self.step(key)
            self.complete = goal is None if self.states else False
            self.judge()
        finally:
            sys.excepthook = previous_hook
            self.close()
            self.write()
        return self.findings

    def judge(self):
        states = self.states
        shortest = self.routes(self.origin)
        for s in states.values():
            s.path = shortest.get(s.key, s.path)
        for s in states.values():
            for kind, detail in s.findings:
                self.findings.append({"kind": kind, "state": s.key, "page": s.page, "path": s.path, "detail": detail})
        # B, pressed again and again, reaches home; any state home cannot be reached from is a trap. The graph only suspects:
        # a page that remembers its cursor makes cycles of states it merged, so each suspect is walked again from a new window.
        back = {k: set() for k in states}
        for s in states.values():
            for target in s.edges.values():
                if target in back:
                    back[target].add(s.key)
        reach, queue = set(), deque(k for k, s in states.items() if s.home)
        reach.update(queue)
        while queue:
            k = queue.popleft()
            for prev in back[k] - reach:
                reach.add(prev)
                queue.append(prev)
        suspects = {}
        for s in states.values():
            if s.edges and not s.untried() and all(t == s.key for t in s.edges.values()):
                self.findings.append({"kind": "dead-end", "state": s.key, "page": s.page, "path": s.path, "detail": "no key leaves it"})
                continue
            # B on a keyboard deletes what was typed first.
            if s.home or "B" not in s.edges or "typed" in s.cursor.values():
                continue
            at, presses, seen = s, 0, set()
            while not at.home and presses <= HOME_WITHIN and at.key not in seen:
                seen.add(at.key)
                target = at.edges.get("B")
                if target not in states:
                    break
                at, presses = states[target], presses + 1
            cycles = not at.home and (presses > HOME_WITHIN or at.key in seen or at.edges.get("B") in states)
            if cycles or (not s.untried() and s.key not in reach):
                suspects.setdefault(s.region, s)
        for s in list(suspects.values())[:CONFIRMED]:
            if time.monotonic() - self.started >= self.budget_s:
                detail = "the budget ran out before B from here was walked again"
                self.findings.append({"kind": "unexplored", "state": s.key, "page": s.page, "path": s.path, "detail": detail})
                continue
            if self.b_home(s) is None:
                self.findings.append(
                    {"kind": "b-never-home", "state": s.key, "page": s.page, "path": s.path, "detail": f"B {HOME_WITHIN} times from here never reaches home"}
                )
        # No key reaches a page only once the walk ran out of keys to try; a walk out of presses only did not get there.
        reached = {s.page for s in states.values()}
        kind, why = ("unreached", "no key path reaches") if self.complete else ("unexplored", f"{self.steps} presses did not reach")
        for page in sorted(page_names(self.name) - reached):
            self.findings.append({"kind": kind, "state": "", "page": page, "path": [], "detail": f"{why} {page}"})

    def write(self):
        graph = {
            "look": self.name,
            "size": list(self.size),
            "steps": self.steps,
            "resets": self.resets,
            "seconds": round(time.monotonic() - self.started, 1),
            "spent": self.spent,
            "memory_mb": self.memory,
            "complete": self.complete,
            "mismatches": self.mismatches,
            "discovered": self.discovered,
            "states": [
                {"key": s.key, "page": s.page, "home": s.home, "path": s.path, "shot": s.shot, "edges": s.edges, "findings": s.findings, "expanded": s.expanded}
                for s in self.states.values()
            ],
            "findings": self.findings,
        }
        (self.out / "graph.json").write_text(json.dumps(graph, indent=1))
