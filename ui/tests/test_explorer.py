"""The crawl's explorer: a walk that runs out of its budget still reports."""

import json

import pytest
from explorer import Explorer, _rows


@pytest.mark.slow
def test_a_walk_out_of_budget_still_writes_what_it_found(api, fake, tmp_path):
    explorer = Explorer(api, fake, "reprise", tmp_path, presses=6000, budget_s=6)
    findings = explorer.crawl()

    graph = json.loads((tmp_path / "graph.json").read_text())
    assert graph["complete"] is False and 0 < graph["steps"] < 6000 and graph["states"]
    assert graph["findings"] == findings
    assert {f["kind"] for f in findings if f["page"] == "albumPage"} <= {"unexplored"}
    assert sum(presses for presses, _ in graph["spent"].values()) == graph["steps"]


def test_a_settings_list_of_other_rows_is_another_state_and_the_same_rows_are_not():
    options = [{"key": "info", "label": "Software Information"}, {"heading": True, "label": "Danger"}, {"key": "remove", "label": "Remove"}]
    with_achievements = [{"key": "achievements", "label": "Achievements"}, *options]
    assert _rows(options) == _rows([dict(o, label="Other words") if "key" in o else o for o in options])
    assert _rows(options) != _rows(with_achievements)
