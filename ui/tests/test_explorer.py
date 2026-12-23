"""The crawl's explorer: a walk that runs out of its budget still reports, and it leans toward the pages that open one it has not reached."""

import json
import time

import pytest
from explorer import PER_PAGE, STRETCH, WALK_SHARE, WALKED, Explorer, State, _rows, page_names, page_steppers
from looks import adapter


@pytest.mark.slow
def test_a_walk_out_of_budget_still_writes_what_it_found(api, fake, tmp_path):
    explorer = Explorer(api, fake, "reprise", tmp_path, presses=6000, budget_s=6)
    findings = explorer.crawl()

    graph = json.loads((tmp_path / "graph.json").read_text())
    assert graph["complete"] is False and 0 < graph["steps"] < 6000 and graph["states"]
    assert graph["findings"] == findings
    assert {f["kind"] for f in findings if f["page"] == "albumPage"} <= {"unexplored"}
    assert sum(presses for presses, _ in graph["spent"].values()) == graph["steps"]


@pytest.mark.slow
@pytest.mark.parametrize("name", ["switch2", "reprise"])
def test_a_window_opened_again_keeps_none_of_the_one_before(api, fake, tmp_path, name):
    walk = Explorer(api, fake, name, tmp_path)
    walk.open()
    gone = []
    walk.look.window.destroyed.connect(lambda: gone.append("window"))
    walk.look.engine.destroyed.connect(lambda: gone.append("engine"))
    walk.open()
    assert set(gone) == {"window", "engine"}, "each window kept is up to 100 MB more, and a walk opens hundreds"
    walk.close()


def test_the_wii_u_home_s_cursor_tells_its_tiles_apart(api, fake, tmp_path):
    walk = Explorer(api, fake, "wiiu", tmp_path)
    walk.open()
    try:
        first = walk.observe()[0]
        walk.press("Right")
        assert walk.observe()[0] != first
    finally:
        walk.close()


def test_a_settings_list_of_other_rows_is_another_state_and_the_same_rows_are_not():
    options = [{"key": "info", "label": "Software Information"}, {"heading": True, "label": "Danger"}, {"key": "remove", "label": "Remove"}]
    with_achievements = [{"key": "achievements", "label": "Achievements"}, *options]
    assert _rows(options) == _rows([dict(o, label="Other words") if "key" in o else o for o in options])
    assert _rows(options) != _rows(with_achievements)


def _state(key, page, keys, **edges):
    found = State(key, page, [page], {}, [], key == "s0", keys, edges=edges)
    found.region = page
    return found


def _explorer(states, current):
    explorer = object.__new__(Explorer)
    explorer.states = {s.key: s for s in states}
    explorer.by_region = {}
    for s in states:
        explorer.by_region.setdefault(s.region, []).append(s)
    explorer.origin = explorer.current = current
    explorer.discovered = {"plainPage": [0, 0], "openerPage": [0, 0]}
    explorer.pages = {"plainPage", "openerPage", "targetPage"}
    explorer.opens = {"openerPage": {"targetPage"}}
    explorer.uncapped = False
    return explorer


def test_a_page_naming_a_page_not_yet_reached_is_walked_to_before_a_nearer_one():
    chain = [_state(f"s{i}", "plainPage", ["Right"], Right=f"s{i + 1}") for i in range(1, 6)]
    states = [_state("s0", "plainPage", ["Down"]), *chain, _state("s6", "openerPage", ["Down"])]
    states[0].edges["Right"] = "s1"
    explorer = _explorer(states, states[0])

    assert [s.key for s in [explorer.next_goal({})[0]]] == ["s6"]

    explorer.discovered["targetPage"] = [1, 1]
    assert explorer.next_goal({})[0].key == "s0"


def test_a_page_naming_a_page_not_yet_reached_is_walked_to_however_far_once_the_caps_are_off():
    chain = [_state(f"s{i}", "plainPage", ["Right"], Right=f"s{i + 1}") for i in range(1, 30)]
    states = [_state("s0", "plainPage", ["Down"]), *chain, _state("s30", "openerPage", ["Down"])]
    states[0].edges["Right"] = "s1"
    explorer = _explorer(states, states[0])
    assert explorer.next_goal({})[0].key == "s0"
    explorer.uncapped = True
    assert explorer.next_goal({})[0].key == "s30"


def test_the_sections_of_a_page_naming_one_not_yet_reached_are_turned_before_its_rows():
    def side(n, rows="", **edges):
        found = _state(f"side openerPage.section={n}{rows}", "openerPage", ["Down"], **edges)
        # A page that names its section by a word makes a region of each.
        found.chain, found.region = ["openerPage", "side"], f"side {n}"
        return found

    states = [
        side(0, Down="side openerPage.section=1"),
        side(1),
        side(0, " other rows"),
        _state("row0", "openerPage", ["A", "Down"], B="side openerPage.section=0 other rows"),
    ]
    explorer = _explorer(states, states[3])
    states[2].edges["Up"] = states[0].key
    assert explorer.next_goal({}) == (states[1], "Down"), "a section already left by that key is not turned again"
    explorer.discovered["targetPage"] = [1, 1]
    assert explorer.next_goal({})[0] is states[3]


def test_a_far_section_s_rows_are_walked_before_a_near_one_s_are_all_done():
    def row(n, i, keys, **edges):
        found = _state(f"rows openerPage.section={n} row={i}", "openerPage", keys, **edges)
        found.chain, found.region = ["openerPage", "rows"], f"rows {n}"
        return found

    near = [row(0, i, ["Down"], Down=f"rows openerPage.section=0 row={i + 1}") for i in range(STRETCH)]
    for s in near:
        s.expanded = True
    way = [_state(f"w{i}", "plainPage", ["LB"], LB=f"w{i + 1}") for i in range(18)]
    way[-1].edges["LB"] = "rows openerPage.section=1 row=0"
    last, far = row(0, STRETCH, ["Down"], LB="w0"), row(1, 0, ["Down"])
    explorer = _explorer([*near, last, *way, far], last)
    assert explorer.next_goal({}) == (far, "Down")
    near[0].expanded = False
    assert explorer.next_goal({}) == (last, "Down"), "a section is walked a stretch at a time, not a row"


def test_a_page_that_opens_on_the_section_it_was_left_on_is_still_walked_to_its_last_one(monkeypatch):
    rows, doors = 15, ["LB", "A", "Down"]
    home = _state("s0", "plainPage", doors, **dict.fromkeys(doors, f"row{rows}"))
    states = [home, *(_state(f"row{i}", "openerPage", ["Down", "B"], Down=f"row{min(i + 1, rows)}", B="s0") for i in range(rows + 1))]
    explorer = _explorer(states, home)
    explorer.mismatches = []
    explorer.depth = explorer.routes(home)

    def step(key, expected=None):
        if explorer.current is home:
            home.edges[key] = "row0"
        explorer.current = explorer.states[explorer.current.edges[key]]

    monkeypatch.setattr(explorer, "step", step)
    monkeypatch.setattr(explorer, "home", lambda: setattr(explorer, "current", home))
    assert explorer.go(states[-1]), "one press away by the graph, sixteen from where every key opens the page"


def test_a_page_found_to_reopen_elsewhere_by_one_key_is_not_tried_by_each_other_one(monkeypatch):
    doors = ["LB", "RB", "A", "Up", "Left", "Right", "X", "Y", "LT", "RT", "Start"]
    home = _state("s0", "plainPage", [*doors, "Select"], **dict.fromkeys(doors, "last"), Select="w0")
    way = [_state(f"w{i}", "plainPage", ["Down"], Down=f"w{i + 1}") for i in range(3)]
    way[-1].edges["Down"] = "goal"
    explorer = _explorer(
        [
            home,
            _state("last", "openerPage", ["Down", "B"], Down="goal", B="s0"),
            _state("first", "openerPage", ["B"], B="s0"),
            *way,
            _state("goal", "openerPage", ["B"]),
        ],
        home,
    )
    explorer.mismatches, pressed = [], []
    explorer.depth = explorer.routes(home)

    def step(key, expected=None):
        pressed.append(key)
        if explorer.current is home and key in doors:
            home.edges[key] = "first"
        explorer.current = explorer.states[explorer.current.edges[key]]

    monkeypatch.setattr(explorer, "step", step)
    monkeypatch.setattr(explorer, "home", lambda: setattr(explorer, "current", home))
    assert explorer.go(explorer.states["goal"])
    assert len([k for k in pressed if k in doors]) == 1


def test_a_state_no_known_key_leads_to_any_more_is_found_again_by_its_first_way_in_a_new_window(monkeypatch):
    # The page opens on its last row in a window that has been there, on its first in a new one.
    home = _state("s0", "plainPage", ["A"], A="last")
    goal = _state("goal", "openerPage", ["Down"])
    goal.path = ["A", "Down"]
    explorer = _explorer([home, _state("first", "openerPage", ["Down"], Down="goal"), goal, _state("last", "openerPage", ["B"], B="s0")], home)
    explorer.mismatches = []
    explorer.depth = explorer.routes(home)
    fresh = []

    def step(key, expected=None):
        if explorer.current is home:
            home.edges[key] = "first" if fresh else "last"
        explorer.current = explorer.states[explorer.current.edges[key]]

    monkeypatch.setattr(explorer, "step", step)
    monkeypatch.setattr(explorer, "home", lambda: setattr(explorer, "current", home))
    monkeypatch.setattr(explorer, "open", lambda: fresh.append(True))
    monkeypatch.setattr(explorer, "record", lambda path: home)
    assert explorer.go(goal)


def test_a_page_that_steps_is_found_by_its_file():
    assert "allSoftwarePage" in page_steppers("switch2")


def test_a_page_is_named_by_the_objectname_its_file_gives_it():
    assert "achievements" in page_names("ps5") and "achievementsPage" not in page_names("ps5")
    assert "controllersPage" in page_names("steam") and "pairController" not in page_names("steam"), "a part's name inside the page is not the page's"


def _crowded_page(opener, keys):
    # A page of PER_PAGE expanded states and one more with every key untried.
    states = [_state(f"s{i}", "listPage", keys, A=f"t{i}", Down=f"s{i + 1}") for i in range(PER_PAGE)]
    for s in states:
        s.expanded = True
    explorer = _explorer([*states, _state("last", "listPage", keys)], states[0])
    explorer.pages |= {"listPage"}
    explorer.opens = {"listPage": {"targetPage"}} if opener else {}
    for i in range(PER_PAGE):
        explorer.states[f"t{i}"] = _state(f"t{i}", f"p{i}", [])
    return explorer


def test_a_menu_whose_rows_lead_to_other_pages_is_walked_on_past_the_cap_and_a_grid_of_tiles_is_not():
    menu = _crowded_page(False, ["A"])
    assert (menu.next_goal({})[0].key, menu.next_goal({})[1]) == ("last", "A")
    grid = _crowded_page(False, ["A"])
    for i in range(PER_PAGE):
        grid.states[f"t{i}"].page = "launchPage"
    assert grid.next_goal({}) == (None, None)
    grid.uncapped = True
    assert grid.next_goal({})[1] == "A"
    grid.discovered |= {"listPage": [0, 0], "targetPage": [0, 0]}
    assert grid.next_goal({}) == (None, None), "the caps are back once every page is reached"


def test_a_menu_leads_to_the_pages_the_theme_names():
    states = [_state("s0", "plainPage", ["Down"], Right="s1"), _state("s1", "picker", ["A"], Down="s2"), _state("s2", "picker", [], A="s0")]
    explorer = _explorer(states, states[0])
    explorer.opens = {"theme": {"targetPage"}}
    assert explorer.next_goal({}) == (states[1], "A")


def test_a_page_already_much_walked_gives_way_to_a_farther_one():
    walked = [_state(f"s{i}", "listPage", [], Right=f"s{i + 1}") for i in range(3 * WALKED)]
    for n, s in enumerate(walked):
        s.expanded, s.region = True, f"list{n}"
    near = _state(f"s{3 * WALKED}", "listPage", ["Down"], Right="far")
    far = _state("far", "plainPage", ["Down"])
    explorer = _explorer([*walked, near, far], near)
    assert explorer.next_goal({}) == (far, "Down")


def test_a_page_that_names_a_page_not_yet_reached_is_walked_past_the_cap():
    assert _crowded_page(False, ["Down"]).next_goal({}) == (None, None)
    assert _crowded_page(True, ["Down"]).next_goal({})[1] == "Down"


def test_a_button_on_a_crowded_page_that_names_a_page_not_yet_reached_is_asked_before_a_move_elsewhere():
    crowded = _crowded_page(True, ["A"])
    other = _state("other", "plainPage", ["Right"])
    crowded.states["other"] = other
    crowded.by_region.setdefault("plainPage", []).append(other)
    assert crowded.next_goal({}) == (crowded.states["last"], "A")
    crowded.discovered["targetPage"] = [1, 1]
    assert crowded.next_goal({})[1] == "Right"


def test_the_caps_come_off_once_half_the_walk_is_spent_with_a_page_unreached():
    explorer = object.__new__(Explorer)
    explorer.presses, explorer.steps, explorer.budget_s, explorer.started = 1000, 499, 100, time.monotonic()
    assert not explorer.past_half()
    explorer.steps = 500
    assert explorer.past_half()
    explorer.steps, explorer.started = 0, time.monotonic() - 100 * WALK_SHARE / 2
    assert explorer.past_half()


def test_the_ps5_hub_cards_cut_by_the_screen_edge_and_a_parked_slide_are_not_told():
    import layout

    cut = layout.Finding(kind="text-cut", items=["Item/HubCard/Column/Label"], rect=(0, 0, 1, 1), detail="")
    parked = layout.Finding(kind="overshoot", items=["GalleryViewer/Item/Item/Image", "mediaGalleryPage/GalleryViewer/Item/Item"], rect=(0, 0, 1, 1), detail="")
    real = layout.Finding(kind="text-cut", items=["Item/Label"], rect=(0, 0, 1, 1), detail="")
    tile = layout.Finding(kind="off-screen", items=["tileTitle"], rect=(0, 0, 1, 1), detail="")
    covered = layout.Finding(kind="occluded", items=['Item/StoreTile/Rectangle/Label "Installed"', "installPage/Rectangle"], rect=(0, 0, 1, 1), detail="")
    assert [adapter("ps5").by_design(f) for f in (cut, parked, tile, covered, real)] == [True, True, True, True, False]
    assert not adapter("switch2").by_design(cut)


def test_a_layout_finding_that_a_still_window_no_longer_has_is_not_told(api, fake, tmp_path, monkeypatch):
    import layout

    explorer = Explorer(api, fake, "ps5", tmp_path, presses=1, budget_s=60)
    explorer.open()
    state = explorer.record([])
    seen = [[layout.Finding(kind="text-over-text", items=["a", "b"], rect=(0, 0, 1, 1), detail="mid-fade")], []]
    monkeypatch.setattr(layout, "check", lambda *_: seen.pop(0) if seen else [])
    assert [k for k, _ in explorer.checks(state, explorer.look.window.activeFocusItem()) if k.startswith("layout:")] == []
    explorer.look.close()


def test_the_wii_u_name_bubble_and_the_keyboards_mode_mark_are_not_told():
    import layout

    bubble = layout.Finding(kind="text-over-text", items=['tileTitle "Disco Elysium"', 'homePage/IconBubble/Text "Daily Log"'], rect=(0, 0, 1, 1), detail="")
    mark = layout.Finding(kind="on-the-rule", items=['Row/Item/Row/Label "ABC"', "Column/Row/Item/Rectangle"], rect=(0, 0, 1, 1), detail="")
    length = layout.Finding(kind="cut-by-frame", items=['Loader/Item/Rectangle/Label "20sec"', "focusOutline/Rectangle"], rect=(0, 0, 1, 1), detail="")
    real = layout.Finding(kind="on-the-rule", items=['Label "On this PC"', "Rectangle"], rect=(0, 0, 1, 1), detail="")
    assert [adapter("wiiu").by_design(f) for f in (bubble, mark, length, real)] == [True, True, True, False]


def test_the_ps5_rings_around_a_round_icon_are_not_told_and_a_ring_over_a_card_is():
    import layout

    caption = layout.Finding(kind="cut-by-frame", items=['Item/TopBar/Item/Label "Search"', "Item/TopBar/Item/Rectangle"], rect=(0, 0, 1, 1), detail="")
    rail = layout.Finding(kind="overshoot", items=["libraryPage/LibraryRail/Item/Rectangle", "libraryPage/LibraryRail/Item"], rect=(0, 0, 1, 1), detail="")
    real = layout.Finding(kind="cut-by-frame", items=['StoreTile/Label "Hades"', "FocusFrame/Rectangle"], rect=(0, 0, 1, 1), detail="")
    assert [adapter("ps5").by_design(f) for f in (caption, rail, real)] == [True, True, False]
