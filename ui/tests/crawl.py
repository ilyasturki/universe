"""`just crawl`: every look walked by its keys on the fake core. Not a test_ file, so `just verify` leaves it out."""

import json
import os
from pathlib import Path

import pytest
from explorer import Explorer
from looks import LOOKS, adapter

from universe_ui.errors import UniverseError

OUT = Path(os.environ.get("UNIVERSE_CRAWL_OUT", ".crawl/run"))
SIZE = tuple(int(n) for n in os.environ.get("UNIVERSE_CRAWL_SIZE", "1280x720").split("x"))
PRESSES = int(os.environ.get("UNIVERSE_CRAWL_PRESSES", "16000"))
MEMORY_MB = 2048
BUDGET_S = float(os.environ.get("UNIVERSE_CRAWL_BUDGET_S", "3600"))


class Played(dict):
    """A play log is a page of sessions only where a game has some: every game, one the walk installs too, has the first one's."""

    def get(self, ident, default=None):
        if ident not in self:
            self[ident] = [{**line, "game": ident, "recording": None} for line in self["the-technomancer"]]
        return self[ident]


@pytest.mark.slow
@pytest.mark.parametrize("name", LOOKS)
def test_crawl(api, fake, qtlog, monkeypatch, name):
    def refused(*_):
        raise UniverseError("Busy", "the explorer leaves the library as it found it")

    def set_but_order(ident, key, value, original=fake.core.set):
        if key in ("favourite", "hidden"):
            refused()
        return original(ident, key, value)

    # A game played, favoured, hidden or removed would reorder Home for the rest of the walk, and for the next run's shots.
    for write in ("launch", "remove", "uninstall", "remove_screenshot", "remove_recording", "remove_journal_entry"):
        monkeypatch.setattr(fake.core, write, refused)
    monkeypatch.setattr(fake.core, "set", set_but_order)

    # The walk judges the screens at the look's own text size; test_layout holds them at the largest, in high contrast.
    def memory_but_accessibility(key, value, original=api.theme._memory.set):
        if not key.endswith(("TextSize", "HighContrast")):
            original(key, value)

    monkeypatch.setattr(api.theme._memory, "set", memory_but_accessibility)
    monkeypatch.setitem(fake.core._data, "sessions", Played(fake.core._data["sessions"]))
    # Nothing here opens a link: the pages that draw it as a code are the ones a walk can reach.
    monkeypatch.setitem(fake.core._data, "opener", "none")
    seen = [0]

    def warnings():
        records = [r for r in qtlog.records if r.type_name in ("QtWarningMsg", "QtCriticalMsg", "QtFatalMsg") and not r.ignored]
        new = records[seen[0] :]
        seen[0] = len(records)
        return [r.message for r in new]

    explorer = Explorer(api, fake, name, OUT / name, *SIZE, presses=PRESSES, budget_s=BUDGET_S, log=warnings)
    findings = explorer.crawl()
    print(f"\n{name}: {len(explorer.states)} states, {explorer.steps} presses, {explorer.resets} resets, complete={explorer.complete}")
    for f in findings:
        print(f"  {f['kind']:16} {f['page']:24} {' '.join(f['path'])[:60]:60} {f['detail'][:120]}")
    (OUT / name / "findings.json").write_text(json.dumps(findings, indent=1))
    assert max(explorer.memory, default=0) < MEMORY_MB, "windows or states pile up: three walks at once must fit a machine"
    # A layout finding is told, never failed: the layout check's allowlist is judged on the screens test_layout opens, which a walk's states exceed.
    assert [f for f in findings if not f["kind"].startswith("layout:") and not known(name, f)] == []


def known(look, finding):
    return any(finding["kind"] == kind and (finding["page"] == what or what in finding["detail"]) for kind, what in adapter(look).KNOWN)
