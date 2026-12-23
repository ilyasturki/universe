import re
import time

from PySide6.QtCore import Signal, Slot

from ..models import file_url
from ..qt import QVARIANT, Property
from .media import _size
from .settings import AsyncScreen, RowsForm, _group, _row

# Kind → (one, the list's section).
KINDS = {"module": ("Feature", "Features"), "source": ("Store", "Stores"), "theme": ("Look", "Looks")}
EVERY = "All add-ons"
DOES = {
    "module": "Adds a feature that runs its own programs around your games.",
    "source": "Adds a store to sign in to, download from and install games from.",
    "theme": "Changes how Universe Big Screen looks. Pick it in Settings › Appearance.",
}
ICONS = {"module": "plus", "source": "folder", "theme": "grid"}
OFFLINE = "Offline. Showing the list last seen."
# The index is fetched again once a list shows past this, or at once after an install or a removal.
FRESH_S = 60


def host(url):
    scheme, _, rest = str(url or "").partition("://")
    return re.split(r"[/?#\\]", rest)[0].rpartition("@")[2] if scheme in ("https", "http") else rest or scheme


def state(row, busy=False):
    if busy:
        return "Installing…"
    if row.get("withdrawn"):
        return "Withdrawn"
    if row["installed"]:
        if row["update"]:
            return f"Update {row['update']}"
        return "Installed · Unlisted" if row["origin"] == "unlisted" else "Installed"
    if row["incompatible"]:
        return "Incompatible"
    return ""


def _ask(message, detail, yes, no="Not now", **extra):
    return {"message": message, "detail": detail, "yes": yes, "no": no, **extra}


class AddonsForm(AsyncScreen):
    """The index and the installed extensions, what may be done to each and the one download at a time."""

    listingChanged = Signal()
    # An install, an update or a removal is over, whichever way it went.
    settled = Signal()
    withdrawalChanged = Signal()

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        self._listing = None
        self._fetched = 0.0
        self._job = None
        # A file that is not the one last asked about, offered until it is accepted.
        self._changed = {}
        self._pictures = {}
        # The withdrawn rows the player has yet to be shown.
        self._untold = []
        # Shown here, which a list asked for before then does not know.
        self._told = set()
        client.jobFinished.connect(self._on_job_finished)

    def _fetch(self):
        def done(listing, error):
            self._listing = listing or {"index": {"url": "", "error": error, "stale": False}, "extensions": []}
            self._fetched = time.monotonic()
            self.listingChanged.emit()
            self.withdrawn(self._listing.get("withdrawn") or [])

        self._run(self._client.extensions, done)

    @Slot()
    def load(self):
        if self.busy or (self._listing is not None and time.monotonic() - self._fetched < FRESH_S):
            return
        self._fetch()

    def sweep(self, launched=False):
        """What the registry withdrew since, turned off without holding anything up."""

        def swept(rows):
            self.withdrawn(rows)
            if not rows:
                # Another app may have learned it, and told the player.
                self.settled.emit()

        self._client.extensionSweep(swept, launched)

    def withdrawn(self, rows):
        self._told &= {r["id"] for r in rows}
        rows = [r for r in rows if r["id"] not in self._told]
        known = {r["id"] for r in self._untold}
        if rows != self._untold:
            self._untold = rows
            self.withdrawalChanged.emit()
        if known.issuperset(r["id"] for r in rows):
            return
        self._client.modulesChanged.emit()
        self._client.sourcesChanged.emit()
        self.settled.emit()

    def _withdrawal(self):
        rows = self._untold
        if not rows:
            return ""
        why = f": {rows[0]['reason']}" if len(rows) == 1 and rows[0]["reason"] else ""
        names = ", ".join(r["name"] for r in rows) + (" was" if len(rows) == 1 else " were")
        return f"{names} withdrawn from the registry and turned off{why}"

    # Kept until `withdrawalShown`: a game, the lock or a change of look may hold the screen.
    withdrawal = Property(str, _withdrawal, notify=withdrawalChanged)

    @Slot()
    def withdrawalShown(self):
        ids = [r["id"] for r in self._untold]
        if ids:
            self._untold = []
            self._told.update(ids)
            self._client.extensionTold(ids)
            self.withdrawalChanged.emit()

    def names_withdrawn(self, ident):
        return any(r["id"] == ident for r in self._untold)

    def rows(self):
        return (self._listing or {}).get("extensions") or []

    def by_id(self, ident):
        return next((r for r in self.rows() if r["id"] == ident), None)

    @property
    def index(self):
        return (self._listing or {}).get("index") or {}

    def busy_on(self, ident):
        return bool(self._job) and self._job["id"] == ident

    def picture(self, row):
        """The theme's picture as a file URL, "" until it is here."""
        url = str(row.get("screenshot") or "")
        if not url.startswith(("http://", "https://")):
            return file_url(url).toString() if url else ""
        if url not in self._pictures:
            self._pictures[url] = ""

            def arrived(path):
                self._pictures[url] = file_url(str(path)).toString()
                self.listingChanged.emit()

            self._client.extensionPicture(url, arrived)
        return self._pictures[url]

    def actions(self, ident):
        """[(action, label)] of the add-on's page."""
        r = self.by_id(ident)
        if r is None or self.busy_on(ident):
            return []
        if not r["installed"]:
            return [] if r["incompatible"] else [("install", "Install")]
        out = []
        if ident in self._changed:
            out.append(("replace", "Replace with the new file…"))
        elif r["update"]:
            out.append(("update", f"Update to {r['update']}"))
        elif r["origin"] == "unlisted" and "://" in r["from"] and not r["from"].startswith("file:"):
            out.append(("check", "Check for a new version"))
        return [*out, ("remove", "Remove")]

    @Slot(str, str, result="QVariant")
    def confirm(self, ident, action):
        r = self.by_id(ident)
        if r is None or action == "check":
            return None
        if action == "remove":
            if r["kind"] == "theme":
                detail = f"Universe deletes it. {r['name']} cannot be picked until it is installed again."
            else:
                detail = f"Universe deletes it and turns it off. {r['name']} cannot run until it is installed again."
            return _ask(f"Remove {r['name']}?", detail, "Remove", "Keep it", kind=r["kind"], danger=True)
        listed = r["listed"] and r["origin"] != "unlisted"
        origin = f"From the index at {host(self.index.get('url'))}" if listed else f"Unlisted, from {host(r['from'])}"
        found = self._changed.get(ident) or {}
        detail = f"{r['trust']}\n\n{found.get('by') or r['by']}\n{origin}"
        extra = {"kind": r["kind"], "origin": "registry" if listed else "unlisted", "runsAsYou": True}
        if action == "replace":
            detail += f"\nReplaces {r['installed_version']} with {found.get('version', '?')}, a new file at its address"
            return _ask(f"Replace {r['name']}?", detail, "Replace", "Keep it", **extra)
        if action == "update":
            detail += f"\nReplaces {r['installed_version']}, installed now"
            return _ask(f"Update {r['name']} to {r['update']}?", detail, "Update", **extra)
        return _ask(f"Install {r['name']}?", detail, "Install", **extra)

    @Slot(str, str, result=bool)
    def act(self, ident, action):
        r = self.by_id(ident)
        if r is None or action not in [a for a, _ in self.actions(ident)]:
            return False
        if action == "remove":
            self._run(lambda: self._client.extensionRemove(ident), lambda ok, error: self._settled(error or f"Removed {r['name']}"))
            return True
        if self._job:
            self._client.notice.emit(f"{self._job['label']} first: wait for it")
            return False
        verb = {"install": "Installing", "update": "Updating", "replace": "Replacing", "check": "Checking"}[action]
        label = f"{verb} {r['name']}"
        if action == "install":
            job = self._client.extensionInstall(ident, r["token"])
        else:
            asked = {"replace": (self._changed.get(ident) or {}).get("token", ""), "update": r["token"]}
            job = self._client.extensionUpdate(ident, asked.get(action, ""))
        self._job = {"job": job, "id": ident, "action": action, "label": label, "name": r["name"]}
        self._client.notice.emit(f"{label}…")
        self.listingChanged.emit()
        return True

    def _settled(self, text):
        self._client.notice.emit(text)
        self._client.modulesChanged.emit()
        self._client.sourcesChanged.emit()
        self.settled.emit()
        self._fetch()

    def _on_job_finished(self, job_id, ok, text):
        if not self._job or self._job["job"] != job_id:
            return
        job, self._job = self._job, None
        if not ok:
            self._settled(text)
            return
        self._changed.pop(job["id"], None)
        result = self._client.jobResult(job_id)
        changed = next((u for u in (result if isinstance(result, list) else [result]) if isinstance(u, dict) and u.get("changed")), None)
        if changed and job["action"] in ("install", "update"):
            self._settled(f"{job['name']} changed in the index since you were asked: nothing was installed. Look at it again.")
        elif changed:
            self._changed[job["id"]] = changed
            self._settled(f"{job['name']} has a new file at its address")
        elif job["action"] == "check":
            self._settled(f"{job['name']} is up to date")
        else:
            self._settled(("Installed " if job["action"] == "install" else "Updated ") + text)

    listing = Property(QVARIANT, lambda self: self._listing, notify=listingChanged)


def _info_row(section, key, label, value="", detail=""):
    # An info row without `wraps` is drawn as a check that passed or failed.
    return {**_row(section, key, label, "info" if detail else "static", "", detail=detail), "display": value, "wraps": bool(detail)}


class _AddonRows(RowsForm):
    infoChanged = Signal()

    def __init__(self, client, addons, parent=None):
        super().__init__(client, parent)
        self._addons = addons
        self._info = {}
        self._ident = ""
        self._open = False
        addons.listingChanged.connect(lambda: self._refresh() if self._open else None)

    def _refresh(self):
        raise NotImplementedError

    @Slot(str)
    def load(self, ident=""):
        self._ident = ident
        self._open = True
        self._addons.load()
        self._refresh()

    @Slot()
    def close(self):
        self._open = False

    info = Property(QVARIANT, lambda self: dict(self._info), notify=infoChanged)


class StoreForm(_AddonRows):
    """The add-ons, one section per kind and one for all."""

    def _entry(self, section, r):
        picture = self._addons.picture(r) if r["kind"] == "theme" else ""
        line = " · ".join(p for p in (r["author"], r["description"]) if p)
        row = {
            **_row(section, "addon", r["name"], "action", "", module=r["id"]),
            "addon": r["id"],
            "display": state(r, self._addons.busy_on(r["id"])),
            "secondary": line,
            "action": "Open",
        }
        if picture:
            row.update(image=picture, swatch="#000000", swatchImage=picture)
        else:
            row["icon"] = ICONS.get(r["kind"], "sliders")
        return row

    def _refresh(self):
        error = self._addons.index.get("error", "")
        stale = self._addons.index.get("stale") is True
        self._info = {"name": "Add-ons", "meta": OFFLINE if stale else "", "description": "Features, stores and looks that players share."}
        rows, groups = [], []
        for kind, (_, title) in [*KINDS.items(), ("", ("", EVERY))]:
            shown = [r for r in self._addons.rows() if not kind or r["kind"] == kind]
            part = [self._entry(title, r) for r in shown]
            if self._addons.listing is None:
                part = [_info_row(title, "loading", "Loading add-ons…")]
            elif error and not stale:
                part = [{**_row(title, "retry", "Couldn't load add-ons", "action", ""), "action": "Try again", "display": "Try again"}, *part]
            elif not part:
                part = [_info_row(title, "empty", "No add-ons of this kind yet")]
            groups.append(_group(title, range(len(rows), len(rows) + len(part)), meta=str(len(shown)) if shown else ""))
            rows.extend(part)
        self._set_rows(rows, groups)
        self.infoChanged.emit()

    @Slot(str, result=int)
    def section(self, kind):
        return list(KINDS).index(kind) if kind in KINDS else len(KINDS)

    @Slot()
    def retry(self):
        self._addons._fetch()


class AddonForm(_AddonRows):
    """One add-on's page: what can be done with it, then what it is."""

    def _refresh(self):
        r = self._addons.by_id(self._ident)
        if r is None:
            loading = self._addons.listing is None
            self._info = {"name": "" if loading else "No longer listed"}
            self._set_rows(
                [_info_row("Add-on", "loading" if loading else "gone", "Loading add-ons…" if loading else "Nothing to install")], [_group("Add-on", [0])]
            )
            self.infoChanged.emit()
            return
        one = KINDS[r["kind"]][0]
        warning = f"Withdrawn from the registry: {r['withdrawn']}" if r["withdrawn"] else r["incompatible"]
        meta = " · ".join(
            p
            for p in (
                f"By {r['author']}" if r["author"] else "Author not named",
                one,
                r["installed_version"] or r["version"],
                OFFLINE if self._addons.index.get("stale") else "",
            )
            if p
        )
        source = str(r["source"] or "")
        self._info = {
            "name": r["name"],
            "meta": meta,
            "warning": warning,
            "picture": self._addons.picture(r) if r["kind"] == "theme" else "",
            "link": source if source.startswith("https://") else "",
        }
        rows = [
            {**_row(one, "addon_" + action, label, "action", ""), "addon": r["id"], "do": action, "display": "", "action": label}
            for action, label in self._addons.actions(r["id"])
        ]
        if self._addons.busy_on(r["id"]):
            rows.append(_info_row(one, "busy", state(r, True)))
        elif r["installed"]:
            rows.append(_info_row(one, "state", "Installed", r["installed_version"]))
        if r["description"]:
            rows.append(_info_row(one, "about", "About", detail=r["description"]))
        rows += [
            _info_row(one, "by", "Who wrote it", detail=r["by"]),
            _info_row(one, "trust", "What it can reach", detail=r["trust"]),
            _info_row(one, "does", "What it does", detail=DOES[r["kind"]]),
            _info_row(one, "license", "Licence", r["license"] or "Not stated"),
        ]
        if r["size"]:
            rows.append(_info_row(one, "size", "Download", _size(r["size"])))
        rows.append(_info_row(one, "source", "Source", detail=source or "Not stated"))
        self._set_rows(rows, [_group(one, range(len(rows)))])
        self.infoChanged.emit()
