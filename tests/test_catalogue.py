import hashlib
import importlib.machinery
import importlib.util
import io
import sys
import zipfile
from pathlib import Path

import pytest

TOOL = Path(__file__).parent.parent / "tools" / "catalogue"


@pytest.fixture
def catalogue(monkeypatch):
    loader = importlib.machinery.SourceFileLoader("catalogue", str(TOOL))
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader("catalogue", loader))
    # Its dataclasses look their module up by name.
    monkeypatch.setitem(sys.modules, "catalogue", module)
    loader.exec_module(module)
    return module


def zip_holding(name: str) -> bytes:
    out = io.BytesIO()
    with zipfile.ZipFile(out, "w") as z:
        z.writestr(name, b"tarball bytes")
    return out.getvalue()


BODY = zip_holding("Zelda64Recompiled.tar.gz")
SHA = hashlib.sha256(BODY).hexdigest()


def release(tag: str, *names: str) -> dict:
    assets = [{"name": n, "browser_download_url": f"https://example.invalid/{tag}/{n}", "size": len(BODY), "digest": f"sha256:{SHA}"} for n in names]
    return {"tag_name": tag, "published_at": f"2025-08-{tag[-1]}T00:00:00Z", "assets": assets}


def test_a_recomps_zip_holding_its_tarball_is_pinned_with_it_and_kept_on_the_next_run(catalogue, monkeypatch):
    up = next(u for u in catalogue.UPSTREAMS if u.id == "zelda64recomp")
    found = [
        release(
            "v1.2.2",
            "Zelda64Recompiled-v1.2.2-Linux-X64-Flatpak.zip",
            "Zelda64Recompiled-v1.2.2-Linux-X64.zip",
            "Zelda64Recompiled-v1.2.2-Windows.zip",
        ),
        release("v1.2.1", "Zelda64Recompiled-v1.2.1-Linux-X64-Flatpak.zip", "Zelda64Recompiled-v1.2.1-Linux-X64.zip"),
    ]
    monkeypatch.setattr(catalogue, "get_json", lambda url: found)
    fetched = []

    def fetch(url):
        fetched.append(url)
        return SHA, len(BODY), BODY

    monkeypatch.setattr(catalogue, "fetch", fetch)
    entry = catalogue.component(up, None)
    assert entry["kind"] == "emulator"
    newest = entry["builds"][0]
    assert newest["version"] == "1.2.2"
    [asset] = newest["assets"]
    assert asset["url"].endswith("/Zelda64Recompiled-v1.2.2-Linux-X64.zip"), "never the Flatpak"
    assert (asset["format"], asset["tarball"], asset["program"]) == ("zip", "Zelda64Recompiled.tar.gz", "Zelda64Recompiled")
    assert asset["sha256"] == SHA
    assert len(fetched) == 2, "a zip is read once to find what it holds"

    fetched.clear()
    again = catalogue.component(up, entry)
    assert fetched == [], "a pinned zip is not downloaded again"
    assert again["builds"] == entry["builds"], "its tarball is kept from the previous catalogue"
