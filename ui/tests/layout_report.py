"""`just layout-findings`: the findings of one full run of test_layout.py, written per look for whoever fixes that look.

python layout_report.py RAW OUT reads the JSON the run left in RAW (UNIVERSE_LAYOUT_OUT) and writes OUT/<look>.md and OUT/shots/.
"""

import json
import shutil
import sys
from collections import Counter
from pathlib import Path

import layout
from looks import LOOKS


def load(raw):
    found = {name: {} for name in LOOKS}
    for path in sorted(Path(raw).glob("*.json")):
        run = json.loads(path.read_text())
        for f in run["findings"]:
            key = (run["screen"], f["kind"], tuple(f["items"]))
            entry = found[run["look"]].setdefault(key, {"sizes": [], "variants": set(), "shot": run["shot"], "detail": f["detail"], "rect": f["rect"]})
            entry["sizes"].append(tuple(run["size"]))
            entry["variants"].add(run["variant"])
    return found


def _keeps(entry, screen, kind, items):
    return entry["kind"] == kind and entry.get("screen", screen) == screen and entry["item"] in " | ".join(items)


def write(raw, out):
    out = Path(out)
    (out / "shots").mkdir(parents=True, exist_ok=True)
    for name, entries in load(raw).items():
        counts = Counter(kind for (_, kind, _) in entries)
        lines = [f"# {name}: {len(entries)} findings", "", "By kind: " + (", ".join(f"{k} {n}" for k, n in sorted(counts.items())) or "none"), ""]
        for (screen, kind, items), e in sorted(entries.items()):
            names = " | ".join(items)
            sizes = ", ".join(f"{w}x{h}" for w, h in sorted(set(e["sizes"])))
            held = "allowlisted" if layout.allowed(name, kind, names, screen) else "not allowlisted"
            lines += [f"## {kind} on {screen}", "", f"- Items: {names}", f"- Sizes: {sizes}", f"- Where: {e['rect']}, {e['detail']} ({held})"]
            if e["variants"] - {""}:
                lines.append("- Modes: " + ", ".join(sorted(e["variants"] - {""})))
            if e["shot"]:
                shutil.copy(Path(raw) / "shots" / e["shot"], out / "shots" / e["shot"])
                lines.append(f"- Shot: shots/{e['shot']}")
            lines.append("")
        stale = [e for e in layout.ALLOWED.get(name, []) if not any(_keeps(e, screen, kind, items) for (screen, kind, items) in entries)]
        if stale:
            lines += (
                ["## Allowlist entries no finding matches any more", ""] + [f"- {e['kind']} {e.get('screen', 'anywhere')} {e['item']}" for e in stale] + [""]
            )
        (out / f"{name}.md").write_text("\n".join(lines))


if __name__ == "__main__":
    write(*sys.argv[1:3])
