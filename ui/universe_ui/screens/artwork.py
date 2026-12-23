from PySide6.QtCore import QTimer, Signal, Slot

from ..models import file_url
from ..qt import QVARIANT, Property
from .settings import AsyncScreen

SLOTS = [
    ("box_front", "Box front", 600 / 900, "Details, launch, settings"),
    ("square", "Square", 1.0, "Home rail, Switch 2 tiles"),
    ("banner", "Banner", 920 / 430, "News cards, info pane; backdrops without a background"),
    ("background", "Background", 1920 / 620, "Behind the home and details"),
    ("logo", "Logo", 3.0, "Over the background, launch"),
    ("wallpaper", "Wallpaper", 16 / 9, "The Universe look's launch screen"),
]
SLOT_LABELS = {slot: label for slot, label, _, _ in SLOTS}
SLOT_ASPECTS = {slot: aspect for slot, _, aspect, _ in SLOTS}
SLOT_USES = {slot: use for slot, _, _, use in SLOTS}
ORIGIN_LABELS = {
    "picked": "your pick",
    "sgdb": "SteamGridDB",
    "steam": "Steam",
    "gamesdb": "GOG GamesDB",
    "libretro": "libretro",
    "epic": "Epic Games Store",
    "gog": "GOG",
    "itch": "itch.io",
    "generated": "Made from the box front",
}
CATALOGUES = {"sgdb": "SteamGridDB", "gamesdb": "GOG GamesDB"}
RELOAD_MS = 300


# One label per slot, carrying its state and where the art came from: the pill both looks draw.
def _kind_label(kind, origin_label):
    return "Your pick" if kind == "picked" else "Missing" if kind == "missing" else origin_label or "Default"


def _slot_row(raw):
    slot = str(raw.get("slot") or "")
    kind = str(raw.get("kind") or "missing")
    origin = str(raw.get("origin") or "")
    default_origin = str(raw.get("default_origin") or "")
    origin_label = ORIGIN_LABELS.get(origin, origin)
    return {
        "slot": slot,
        "label": SLOT_LABELS.get(slot, slot),
        "aspect": SLOT_ASPECTS.get(slot, 1.0),
        "use": SLOT_USES.get(slot, ""),
        "url": file_url(raw.get("path")).toString(),
        "defaultUrl": file_url(raw.get("default")).toString(),
        "overrideUrl": file_url(raw.get("override")).toString(),
        "origin": origin,
        "originLabel": origin_label,
        "defaultOriginLabel": ORIGIN_LABELS.get(default_origin, default_origin) or "Default",
        "kind": kind,
        "kindLabel": _kind_label(kind, origin_label),
        "hasOverride": bool(raw.get("override")),
        "hasDefault": bool(raw.get("default")),
    }


def _candidate_row(raw, index):
    provider = str(raw.get("provider") or "")
    return {
        "index": index,
        "id": int(raw.get("id") or 0),
        "provider": provider,
        "providerLabel": ORIGIN_LABELS.get(provider, provider),
        "url": str(raw.get("url") or ""),
        "thumb": file_url(raw.get("thumb") or raw.get("url")).toString(),
        "votes": int(raw.get("score") or 0) // 1000 if provider == "sgdb" else 0,
        "slot": str(raw.get("slot") or ""),
        "narrow": bool(raw.get("narrow")),
    }


# GamesDB's ids pass 2^53: QML gets them as text.
def _hit_row(raw):
    return {
        "id": str(raw.get("id") or ""),
        "provider": str(raw.get("provider") or ""),
        "name": str(raw.get("name") or ""),
        "year": int(raw.get("year") or 0),
        "verified": bool(raw.get("verified")),
        "current": bool(raw.get("current")),
    }


def _entry_label(entry):
    if not entry:
        return ""
    if not entry["name"]:
        return f"entry {entry['id']}"
    return entry["name"] + (f" ({entry['year']})" if entry["year"] else "")


class ArtworkForm(AsyncScreen):
    slotsChanged = Signal()
    candidatesChanged = Signal()
    hitsChanged = Signal()
    gameIdChanged = Signal()
    message = Signal(str)
    applied = Signal(str)
    searchErrorChanged = Signal()

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        self._game_id = ""
        self._title = ""
        self._entry = {}
        self._sgdb_key = False
        self._slots = []
        self._candidates = []
        self._candidates_slot = ""
        self._page = 0
        self._more = False
        self._candidates_busy = False
        self._hits = []
        self._search_busy = False
        self._search_error = ""
        self._fetch_seq = 0
        client.mediaChanged.connect(self._on_media_changed)
        client.libraryChanged.connect(self._on_library_changed)

    @Slot(str)
    def load(self, game_id):
        if game_id != self._game_id:
            self._candidates = []
            self._candidates_slot = ""
            self._hits = []
            self.candidatesChanged.emit()
            self.hitsChanged.emit()
        self._game_id = game_id
        self.gameIdChanged.emit()
        self.reload()

    @Slot()
    def unload(self):
        self._game_id = ""
        self.gameIdChanged.emit()
        self._slots = []
        self.slotsChanged.emit()

    def reload(self):
        if not self._game_id:
            return
        rows = self._client.mediaStatus(self._game_id)
        status = rows[0] if rows else {}
        self._title = str(status.get("title") or self._game_id)
        self._sgdb_key = bool(status.get("sgdb_key"))
        self._take_entry(status.get("entry") or {})
        self._slots = [_slot_row(s) for s in status.get("slots") or []]
        self.slotsChanged.emit()

    # A pin names the entry before the core caches its name: the name stays until the core knows it.
    def _take_entry(self, raw):
        entry = {
            "provider": str(raw.get("provider") or ""),
            "id": str(raw.get("id") or ""),
            "name": str(raw.get("name") or ""),
            "year": int(raw.get("year") or 0),
        }
        if not entry["id"]:
            entry = {}
        elif entry["id"] == self._entry.get("id") and not entry["name"]:
            return False
        changed = entry != self._entry
        self._entry = entry
        return changed

    def _on_media_changed(self, ident):
        if ident == self._game_id:
            self.reload()

    def _on_library_changed(self, ids):
        ids = list(ids or [])
        if self._game_id and (not ids or self._game_id in ids):
            self.reload()

    def slot(self, name):
        return next((dict(s) for s in self._slots if s["slot"] == name), {})

    @Slot(str)
    def loadCandidates(self, slot):
        if slot == self._candidates_slot and (self._candidates or self._candidates_busy):
            return
        self._candidates = []
        self._candidates_slot = slot
        self._page = 0
        self._more = False
        self.candidatesChanged.emit()
        self._fetch(slot, 0)

    @Slot()
    def moreCandidates(self):
        if self._more and not self._candidates_busy and self._candidates_slot:
            self._fetch(self._candidates_slot, self._page + 1)

    def _fetch(self, slot, page):
        self._fetch_seq += 1
        seq = self._fetch_seq
        game_id = self._game_id
        self._candidates_busy = True
        self.candidatesChanged.emit()

        def done(data, error):
            if seq != self._fetch_seq:
                return
            self._candidates_busy = False
            if not data:
                self.candidatesChanged.emit()
                return
            items = [_candidate_row(c, len(self._candidates) + i) for i, c in enumerate(data.get("items") or [])]
            self._candidates = self._candidates + items
            self._page = int(data.get("page") or page)
            self._more = bool(data.get("more"))
            key = bool(data.get("sgdb_key"))
            if self._take_entry(data.get("entry") or {}) or key != self._sgdb_key:
                self._sgdb_key = key
                self.slotsChanged.emit()
            self.candidatesChanged.emit()

        self._run(lambda: self._client.mediaCandidates(game_id, slot, page), done)

    @Slot(str, str)
    def apply(self, slot, url):
        game_id = self._game_id
        label = SLOT_LABELS.get(slot, slot)

        def done(placed, error):
            if not placed:
                return
            self.applied.emit(slot)
            self.message.emit(f"{label} picked for {self._title}")

        self._run(lambda: self._client.mediaSetUrl(game_id, slot, url), done)

    @Slot(str, str)
    def useFile(self, slot, path):
        game_id = self._game_id
        label = SLOT_LABELS.get(slot, slot)
        name = path.rstrip("/").rsplit("/", 1)[-1]

        def done(placed, error):
            if not placed:
                return
            self.applied.emit(slot)
            self.message.emit(f"{label} picked for {self._title}: {name}")

        self._run(lambda: self._client.mediaSetSlot(game_id, slot, path), done)

    @Slot(str, result=bool)
    def removeOverride(self, slot):
        label = SLOT_LABELS.get(slot, slot)
        gone = self._client.mediaUnset(self._game_id, slot)
        if gone:
            row = self.slot(slot)
            self.message.emit(
                f"{label}: back to the default" + (f" from {row['originLabel']}" if row.get("originLabel") else "")
                if row.get("hasDefault")
                else f"{label}: pick removed, nothing under it"
            )
        return gone

    # The client toasts the core's refusal and answers empty; the page shows the reason instead.
    @Slot(str)
    def search(self, query):
        game_id = self._game_id
        self._search_busy = True
        self.hitsChanged.emit()
        failures = []
        failed = lambda kind, message: failures.append(message)
        self._client.error.connect(failed)

        def done(hits, error):
            self._client.error.disconnect(failed)
            self._search_busy = False
            self._search_error = failures[0] if failures else ""
            self._hits = [] if failures else [_hit_row(h) for h in hits or []]
            self.searchErrorChanged.emit()
            self.hitsChanged.emit()

        self._run(lambda: self._client.mediaSearch(game_id, query), done)

    def _reload_candidates(self):
        slot = self._candidates_slot
        self._candidates_slot = ""
        if slot:
            self.loadCandidates(slot)

    @Slot(str)
    def pin(self, hit_id):
        hit = next((h for h in self._hits if h["id"] == hit_id), None)
        if hit is None or not self._client.mediaPin(self._game_id, hit["provider"], hit_id):
            return
        self._hits = [dict(h, current=h["id"] == hit_id) for h in self._hits]
        self._entry = {"provider": hit["provider"], "id": hit_id, "name": hit["name"], "year": hit["year"]}
        self.hitsChanged.emit()
        self.slotsChanged.emit()
        self._client.libraryChanged.emit([self._game_id])
        self._reload_candidates()
        self.message.emit(f"{self._title} now takes its art from {hit['name'] or hit_id}")

    @Slot(str)
    def addKey(self, key):
        key = key.strip()
        if not key or not self._client.setConfig("keys.sgdb", key):
            return
        self._sgdb_key = True
        self.slotsChanged.emit()
        self._reload_candidates()
        self.message.emit("SteamGridDB key added: its art joins the picker")

    @Slot()
    def refresh(self):
        self._client.mediaRefresh(self._game_id, False)
        self.message.emit(f"Fetching the missing art of {self._title}…")

    gameId = Property(str, lambda self: self._game_id, notify=gameIdChanged)
    title = Property(str, lambda self: self._title, notify=slotsChanged)
    matched = Property(bool, lambda self: bool(self._entry), notify=slotsChanged)
    sgdbKey = Property(bool, lambda self: self._sgdb_key, notify=slotsChanged)
    catalogue = Property(str, lambda self: CATALOGUES["sgdb" if self._sgdb_key else "gamesdb"], notify=slotsChanged)
    entry = Property(str, lambda self: _entry_label(self._entry), notify=slotsChanged)
    entryDiffers = Property(bool, lambda self: bool(self._entry.get("name")) and self._entry["name"].casefold() != self._title.casefold(), notify=slotsChanged)
    slots = Property(list, lambda self: [dict(s) for s in self._slots], notify=slotsChanged)
    candidates = Property(list, lambda self: [dict(c) for c in self._candidates], notify=candidatesChanged)
    candidatesSlot = Property(str, lambda self: self._candidates_slot, notify=candidatesChanged)
    candidatesBusy = Property(bool, lambda self: self._candidates_busy, notify=candidatesChanged)
    more = Property(bool, lambda self: self._more, notify=candidatesChanged)
    hits = Property(list, lambda self: [dict(h) for h in self._hits], notify=hitsChanged)
    searchBusy = Property(bool, lambda self: self._search_busy, notify=hitsChanged)
    searchError = Property(str, lambda self: self._search_error, notify=searchErrorChanged)


class ArtworkOverview(AsyncScreen):
    rowsChanged = Signal()
    jobChanged = Signal()
    message = Signal(str)

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        self._rows = []
        self._loaded = False
        self._unloads = 0
        self._job = None
        self._reload = QTimer(self)
        self._reload.setSingleShot(True)
        self._reload.setInterval(RELOAD_MS)
        self._reload.timeout.connect(self.load)
        client.mediaChanged.connect(lambda ident: self._stale())
        client.libraryChanged.connect(lambda ids: self._stale())
        client.progress.connect(self._on_progress)
        client.jobFinished.connect(self._on_job_finished)

    def _stale(self):
        if self._loaded:
            self._reload.start()

    @Slot()
    def load(self):
        if self._busy:
            self._reload.start()
            return
        unloads = self._unloads

        def work():
            status = self._client.mediaStatus("")
            games = self._client.list(["id", "hidden", "removed", "metadata.description"])
            hidden = {str(g.get("id") or "") for g in games if g.get("hidden") or g.get("removed")}
            described = {str(g.get("id") or "") for g in games if (g.get("metadata") or {}).get("description")}
            rows = []
            for g in status:
                ident = str(g.get("id") or "")
                if ident in hidden:
                    continue
                by_slot = {str(s.get("slot") or ""): _slot_row(s) for s in g.get("slots") or []}
                slots = [by_slot.get(slot) or _slot_row({"slot": slot}) for slot, *_ in SLOTS]
                rows.append({"id": ident, "title": str(g.get("title") or ident), "slots": slots, "described": ident in described})
            return sorted(rows, key=lambda r: r["title"].casefold())

        def done(rows, error):
            if unloads != self._unloads:
                return
            self._loaded = True
            if error:
                self.message.emit(error)
            else:
                self._rows = rows
            self.rowsChanged.emit()

        self._run(work, done)

    @Slot()
    def unload(self):
        self._loaded = False
        self._unloads += 1
        self._reload.stop()
        # Unloaded, the store hears no media change: kept rows could name a pick deleted meanwhile.
        self._rows = []
        self.rowsChanged.emit()

    @Slot()
    def refreshAll(self):
        if self._job and self._job.get("ok") is None:
            self.message.emit("Already fetching")
            return
        job_id = self._client.mediaRefresh("", False)
        if not job_id:
            return
        self._job = {"id": job_id, "message": "Fetching the missing art of every game…", "done": 0, "total": 0, "ok": None, "cancelled": False}
        self.jobChanged.emit()

    @Slot(result=bool)
    def cancelRefresh(self):
        """Stops the library fetch after the game in hand; what was fetched stays."""
        if not self._job or self._job["ok"] is not None or self._job["cancelled"] or not self._client.cancel(self._job["id"]):
            return False
        self._job.update({"cancelled": True, "message": "Stopping…"})
        self.jobChanged.emit()
        return True

    def _on_progress(self, job_id, done, total, text):
        if self._job and self._job["id"] == job_id and not self._job["cancelled"]:
            self._job.update({"done": int(done), "total": int(total), "message": text or self._job["message"]})
            self.jobChanged.emit()

    def _on_job_finished(self, job_id, ok, text):
        if self._job and self._job["id"] == job_id:
            if self._job["cancelled"] and ok:
                text = f"Stopped after {self._job['done'] + 1} of {self._job['total']} games"
            else:
                text = ("Artwork fetched: " if ok else "Artwork fetch failed: ") + text
            self._job.update({"ok": bool(ok), "message": text})
            self.jobChanged.emit()
            self.message.emit(text)
            self._stale()

    rows = Property(list, lambda self: [dict(r, slots=[dict(s) for s in r["slots"]]) for r in self._rows], notify=rowsChanged)
    columns = Property(list, lambda self: [{"slot": slot, "label": label, "aspect": aspect, "use": use} for slot, label, aspect, use in SLOTS], constant=True)
    missingGames = Property(
        int, lambda self: sum(not r["described"] or any(s["kind"] == "missing" for s in r["slots"]) for r in self._rows), notify=rowsChanged
    )
    job = Property(QVARIANT, lambda self: dict(self._job) if self._job else None, notify=jobChanged)
