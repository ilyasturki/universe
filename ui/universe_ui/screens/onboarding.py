import os

from PySide6.QtCore import QTimer, Signal, Slot

from .. import themes
from ..qt import Property
from .settings import RowsForm, _add, _plural, _row, login_words

MEMORY_KEY = "onboarded"
READ_ONLY_HOME_MANAGER = "Settings are managed by home-manager on this machine: change them in programs.universe.settings."
READ_ONLY = "config.toml is read-only on this machine: make it writable to change settings here."
NEEDED = "Needed to play some of these games"
NOT_YET = "Not supported yet"
IMPORTERS = ("lutris", "roms")
# Their games come in from the files on this machine, signed in or not.
SIGNLESS = ("steam",)
RUNNING = ("queued", "importing")

TITLES = {
    "look": "Choose your look",
    "network": "Connect to the internet",
    "steam": "Add Universe to Steam",
    "games": "Add your games",
    "stores": "Your stores",
    "folders": "Where games install",
    "empty": "Add your games",
    "adding": "Adding your games",
}
SUBTITLES = {
    "look": "You can change it later in Settings.",
    "network": "Pick a Wi-Fi network, or plug in a cable.",
    "steam": "Game Mode starts it from the Steam library.",
    "games": "Found on this machine. Adding them moves nothing.",
    "stores": "Optional: you can also sign in later, in Settings.",
    "folders": "New installs go here. Games already installed stay where they are.",
    "empty": "No games in the usual places. Add some yourself.",
    "adding": "They keep arriving on Home if you leave now.",
}
CHOICES = (
    ("file", "Add a game file", "A game or an emulator file on this machine, such as a .gba or .iso."),
    ("roms", "Choose a ROM folder", "Every game your emulators can play in that folder."),
    ("store", "Sign in to a store", "Steam, GOG, Epic Games or itch.io: the games you own."),
)
WELCOME = "Welcome to Universe"
# How long the core may take to look at the machine before the card shows its waiting state.
PATIENCE_MS = 500
DONE_HOME_MANAGER = "Settings come from home-manager on this machine."


def _step(ident):
    return {"id": ident, "title": TITLES[ident], "subtitle": SUBTITLES.get(ident, "")}


def _gb(size):
    return f"{size / (1 << 30):.0f} GB"


def _static(key, label, display, detail=""):
    return {**_row("", key, label, "static", display, detail=detail), "display": display}


def _found_display(launcher):
    """The row's short word; the reason, when there is one, is its detail line."""
    state, n = launcher["state"], launcher["count"]
    if state == "queued":
        return "Waiting…"
    if state == "importing":
        return "Adding…"
    if state == "imported":
        return f"{_plural(n, 'game')} added" if n else "Nothing new"
    if state == "failed":
        return "Not added"
    if state == "waiting":
        return "Waiting for a sign-in"
    if not launcher["games"]:
        return "No games"
    return _plural(launcher["games"], "game")


def _where(launcher, sources):
    """Where a launcher's games go once added."""
    if launcher["via"] == "lutris":
        return "They join the library with their play time."
    if launcher["via"] == "roms":
        return "The games your emulators list join the library."
    return "Universe plays and updates them."


def _importable(launcher):
    return bool(launcher["importable"] and (launcher["games"] or launcher.get("pseudo")))


def _unusable(source, via):
    """`(reason, why)` a launcher's games cannot go to the source that adopts them; empty when they can."""
    if source is None:
        return "no_source", "Not available on this machine"
    if source.get("available", True):
        return "", ""
    if source.get("incompatible"):
        return "incompatible", str(source["incompatible"])
    return "missing", "Needs " + ", ".join(source.get("missing") or ["its programs"])


def _shown(entries):
    """`(section, row, caps)` with the quiet rows left out (nothing to bring over, a signed-in store's sign-in), unless that is all of them."""
    kept = [e for e in entries if not e[1].get("quiet")]
    rows, groups = [], []
    for section, row, caps in kept or entries:
        _add(rows, groups, section, row, caps=caps)
    return rows, groups


def network_entries(wifi):
    entries = []
    if not wifi.enabled:
        entries.append(("", _row("", "wifi", "Wi-Fi", "bool", False, detail="Off: turn it on to see the networks around."), False))
    for n in wifi.networks:
        busy = wifi.connecting == n["ssid"]
        display = "Connected" if n["active"] else "Connecting…" if busy else "Saved" if n["saved"] else ""
        row = _row("", "network", n["ssid"], "action", "")
        # `verb`: the row says what A does, the looks draw no arrow to a page it does not open.
        row.update(
            {k: n[k] for k in ("ssid", "bars", "security", "secured", "joinable", "saved", "active")},
            display=display,
            action="" if n["active"] else "Connect",
            verb=True,
        )
        entries.append(("", row, False))
    if wifi.enabled and not wifi.networks:
        entries.append(("", _static("searching", "Wi-Fi networks", "Searching…"), False))
    return entries


class Onboarding(RowsForm):
    stepChanged = Signal()
    headChanged = Signal()
    loadingChanged = Signal()
    idleChanged = Signal()
    finished = Signal()
    resumingChanged = Signal()
    readyChanged = Signal()
    lookPicked = Signal(str)
    message = Signal(str)

    def __init__(self, client, memory, games, login, controller, components, wifi, parent=None):
        super().__init__(client, parent)
        self._wifi = wifi
        self._wifi_open = False
        self._memory = memory
        self._games = games
        self._login = login
        self._controller = controller
        controller.holdOffersForSetup(self._needed)
        self._components = components
        self._steps = []
        self._step = 0
        self._loading = False
        self._launchers = []
        self._queue = []
        self._gog_dirs = []
        self._stores = []
        self._disks = []
        self._steam = None
        self._steam_state = ""
        self._picked = {}
        self._finishing = False
        self._resume = False
        self._starting = None
        self._patient = False
        self._wait = QTimer(self)
        self._wait.setSingleShot(True)
        self._wait.setInterval(PATIENCE_MS)
        self._wait.timeout.connect(lambda: self._set_patient(True))
        self._first_root = ""
        self._sources = []
        self._signed_in = []
        self._prefs = {"config": {}}
        self._writable = True
        self._home_manager = False
        self._scans = {}
        login.finished.connect(self._on_login)
        login.changed.connect(lambda: self._refresh() if self._step_id() == "stores" else None)
        client.jobFinished.connect(self._on_job_finished)
        components.listingChanged.connect(lambda: self._refresh() if self._step_id() in ("games", "adding") else None)
        wifi.changed.connect(lambda: self._refresh() if self._step_id() == "network" else None)

    def _needed(self):
        if self._due():
            return True
        self._controller.releaseOffersForSetup()
        return False

    def _due(self):
        if self._client.onboarded():
            return False
        # ui-memory.json held the flag before the core kept one for every frontend: carried over once.
        if self._memory.get(MEMORY_KEY) or self._games.count > 0:
            self._client.markOnboarded()
            return False
        return True

    def _set_loading(self, loading):
        self._loading = loading
        self.loadingChanged.emit()
        self.readyChanged.emit()

    @Slot(str)
    def pickLook(self, ident):
        """The window holds the screen while the look is switched under it, until `landed`; "" gives the pick up."""
        known = ident in self.looks
        self._set_resume(known)
        if known:
            self.lookPicked.emit(ident)

    @Slot()
    def landed(self):
        starting, self._starting = self._starting, False
        if starting:
            self.resumingChanged.emit()
        self._set_resume(False)

    def _held(self):
        """The window holds the screen: a look is being switched, or the first run is about to open the setup, until `landed`."""
        if self._starting is None:
            self._starting = self._due()
        return self._resume or self._starting

    def _set_resume(self, resume):
        if resume != self._resume:
            self._resume = resume
            self.resumingChanged.emit()

    def _set_patient(self, patient):
        if patient != self._patient:
            self._patient = patient
            self.readyChanged.emit()

    @Slot()
    def load(self):
        if self._resume and self._steps:
            self._go(self._step)
            return
        self._set_resume(False)
        self._set_patient(False)
        self._wait.start()
        self._steps, self._step, self._scans, self._queue, self._signed_in = [_step("games")], 0, {}, [], []
        self._launchers, self._gog_dirs, self._sources, self._stores, self._disks, self._picked = [], [], [], [], [], {}
        self._steam, self._steam_state = None, ""
        self._finishing = False
        self._set_loading(True)
        self._set_rows([], [])
        self.stepChanged.emit()
        self.headChanged.emit()
        client = self._client

        # The first sources() of a process asks every store whether its sign-in still holds: off the UI thread, with the rest.
        def look():
            everything = client.sources()
            gog = client.getSourceSettings("gog") if any(s["id"] == "gog" for s in everything) else {}
            return client.core.first_run(), everything, client.config(), gog, client.core.network()

        def done(found, error):
            if error:
                self.message.emit(f"Could not look at this machine: {error}")
            report, everything, config, gog, network = found or ({}, [], {}, {}, {})
            self._prefs = {"config": config or {}}
            self._writable = bool(self._prefs["config"].get("config_writable", True))
            self._home_manager = self._prefs["config"].get("config_owner") == "home-manager"
            self._gog_dirs = [str(d) for d in report.get("gog_dirs") or []]
            self._stores = list(report.get("stores") or [])
            self._disks = list(report.get("disks") or []) if self._writable else []
            self._steam = report.get("steam")
            self._first_root = self._games_root()
            self._launchers = [{**launcher, "state": "", "count": 0, "error": "", "blocked": ""} for launcher in report.get("launchers") or []]
            # A source that is off is offered only where the config takes the write that turns it on.
            self._sources = [s for s in everything if s.get("available", True) and (s.get("enabled", True) or self._writable)]
            known = {s["id"]: s for s in everything}
            for launcher in self._launchers:
                via = launcher.get("via") or ""
                reason, why = _unusable(known.get(via), via) if via and via not in IMPORTERS else ("", "")
                if why:
                    launcher["importable"] = False
                elif not launcher["importable"]:
                    reason, why = "not_yet", NOT_YET
                launcher["detail"] = why
                launcher["where"] = _where(launcher, known)
                launcher["blocked"] = "" if self._writable or why else self._blocked(launcher, known.get(via), gog or {})
                if launcher["blocked"]:
                    reason, launcher["importable"] = "read_only", False
                launcher["reason"] = reason
            for store in self._stores:
                if store["signed_in"] and not any(launcher["via"] == store["id"] and launcher["found"] for launcher in self._launchers):
                    self._launchers.append(self._store_launcher(store, known.get(store["id"])))
            for launcher in self._launchers:
                if launcher["found"] and _importable(launcher):
                    self._picked[launcher["id"]] = True
            # Offline where NetworkManager could join a Wi-Fi network: that comes first, the stores need it.
            offline = network.get("available") and network.get("device") and not network.get("link")
            self._steps = [_step(s) for s in self._plan(offline)]
            self._wait.stop()
            self._set_loading(False)
            self._go(0)

        self._run(look, done)
        self._components.load()

    def _store_launcher(self, store, source):
        reason, why = _unusable(source, store["id"])
        launcher = {
            "id": "store:" + store["id"],
            "name": store["name"],
            "found": True,
            "dir": "",
            "games": 0,
            "titles": [],
            "importable": not why,
            "via": store["id"],
            "pseudo": True,
            "state": "",
            "count": 0,
            "error": "",
            "blocked": "",
            "detail": why,
            "reason": reason,
        }
        launcher["where"] = _where(launcher, {store["id"]: source or {}})
        return launcher

    def _tickable(self):
        return [launcher for launcher in self._launchers if launcher["found"] and _importable(launcher)]

    def _signable(self):
        """The stores found here that still ask for a sign-in."""
        known = {s["id"]: s for s in self._sources}
        return [
            store
            for store in self._stores
            if not store["signed_in"]
            and store["id"] in known
            and (known[store["id"]].get("enabled", True) or (store["launcher"] and store["id"] not in SIGNLESS))
        ]

    def _plan(self, offline):
        steps = [] if self._client.onboarded() else ["look"]
        if offline:
            steps.append("network")
        if self._steam:
            steps.append("steam")
        tickable, signable = bool(self._tickable()), bool(self._signable())
        if tickable:
            steps.append("games")
        if signable:
            steps.append("stores")
        if self._disks:
            steps.append("folders")
        if not tickable and not signable:
            steps.append("empty")
        return steps

    def _owner(self):
        return "home-manager" if self._home_manager else "config.toml"

    def _blocked(self, launcher, source, gog):
        """Under a read-only config, what the user has to write for a launcher's games to be adopted; empty when nothing."""
        via = launcher["via"]
        if via in IMPORTERS or source is None:
            return ""
        if not source.get("enabled", True):
            return f"{source.get('name', via)} is off: add {via} to sources.enabled in {self._owner()}."
        current = [d.strip() for d in str(gog.get("scan_dirs") or "").split(",") if d.strip()]
        missing = [d for d in self._gog_dirs if d not in current] if via == "gog" else []
        return f"Add {', '.join(missing)} to sources.gog.scan_dirs in {self._owner()}." if missing else ""

    def _step_id(self):
        if self._finishing:
            return "adding"
        return self._steps[self._step]["id"] if 0 <= self._step < len(self._steps) else ""

    # The Wi-Fi card scans while the network step is up.
    def _scan_wifi(self, on):
        if on != self._wifi_open:
            self._wifi_open = on
            self._wifi.open() if on else self._wifi.close()

    def _go(self, index):
        self._step = max(0, min(index, len(self._steps) - 1))
        self._scan_wifi(self._step_id() == "network")
        self._refresh()
        self.stepChanged.emit()
        self.headChanged.emit()

    def _running(self):
        return any(launcher["state"] in RUNNING for launcher in self._launchers)

    def _summary(self):
        """What the setup brought in, as the launchers stand now: one still importing reads so, and joins when it ends."""
        lines = []
        for launcher in self._launchers:
            state, n = launcher["state"], launcher["count"]
            if state in RUNNING:
                lines.append((launcher["id"], launcher["name"], "Adding…", state))
            elif state == "imported":
                lines.append((launcher["id"], launcher["name"], f"{_plural(n, 'game')} added" if n else "Nothing new", state))
            elif state in ("failed", "waiting"):
                lines.append((launcher["id"], launcher["name"], "Not added" if state == "failed" else "Waiting for a sign-in", state))
        return lines

    def _games_entries(self):
        entries = []
        for launcher in self._tickable():
            row = _row("", "pick", launcher["name"], "bool", bool(self._picked.get(launcher["id"])), detail=self._pick_detail(launcher))
            entries.append(("", {**row, "pick": launcher["id"]}, False))
        for launcher in self._launchers:
            if launcher["found"] and launcher["games"] and not _importable(launcher):
                why = launcher["blocked"] or launcher["detail"]
                row = _static(launcher["id"], launcher["name"], _found_display(launcher), detail=why)
                entries.append(("", {**row, "wraps": bool(why), "reason": launcher["reason"]}, False))
        for component in self._components.needed():
            row = _row(NEEDED, "component", component["name"], "action", "")
            busy = self._components.busyOn(component["id"])
            used = int(component.get("used_by") or 0)
            row.update(
                via="component",
                component=component["id"],
                display="Installing…" if busy else "Install for " + _plural(used, "game"),
                action="" if busy else "Install",
                detail=component.get("notice") or "",
                verb=True,
            )
            entries.append((NEEDED, row, True))
        return entries

    def _pick_detail(self, launcher):
        games = _plural(launcher["games"], "game") if launcher["games"] else "Signed in"
        source = self._source(launcher["via"])
        if source is not None and launcher["via"] not in SIGNLESS and not source.get("logged_in"):
            return f"{games}. They come in once you sign in to {source.get('name') or launcher['via']}."
        return f"{games}. {launcher['where']}"

    def _store_entries(self):
        """One row a store, which leads through the sign-in: the link first, then the code it gives."""
        entries = []
        for store in self._signable():
            source = self._source(store["id"])
            name = store["name"]
            words = login_words(source)
            started = self._login.source == store["id"] and bool(self._login.url)
            if started:
                key, label, action = "code", words["enter"], "Enter"
                detail = (
                    "Open the link or scan the code, sign in there, then type what it shows."
                    if words["kind"] == "code"
                    else "Open the link, copy your key, then type it here."
                )
            else:
                key, label, action = "link", (f"Sign in to {name}" if words["kind"] == "code" else f"Add your {name} API key"), words["go"]
                detail = "Gives you a link, then a code to type here."
            row = {
                **_row(name, key, label, "action", "", module=store["id"], detail=detail),
                "action": action,
                "display": "",
                "login": words["kind"],
                "prompt": words["prompt"],
            }
            entries.append((name, row, True))
        for ident in self._signed_in:
            source = self._source(ident)
            if source is not None:
                name = source.get("name") or ident
                entries.append((name, {**_static("signed_in", name, "Signed in"), "module": ident}, True))
        return entries

    @Slot(str)
    def signIn(self, ident):
        """A store's sign-in starts: one that is off comes on first, as the games it holds would."""
        source = self._source(ident)
        if source is not None and not source.get("enabled", True) and self._writable:
            self._client.enableSource(ident, True)
            self._reread()
        self._login.begin(ident)

    def _folder_entries(self):
        root = self._games_root()
        entries = []
        on_disk = next((d for d in self._disks if root == d["dir"] or root.startswith(d["dir"].rstrip("/") + "/")), None)
        folder = (root if on_disk is None else self._first_root).replace(os.path.expanduser("~"), "~", 1)
        if on_disk is None:
            entries.append(("", {**_static("install_dir", "Default folder", "In use", folder), "dir": root}, False))
        else:
            row = _row("", "install_dir", "Default folder", "action", "", detail=folder)
            entries.append(("", {**row, "via": "folder", "dir": self._first_root, "display": "Use", "action": "Use", "verb": True}, False))
        for disk in self._disks:
            target = os.path.join(disk["dir"], "Games")
            kind = "SD card" if disk["kind"] == "sd" else "Second disk"
            detail = f"{_gb(disk['free'])} free of {_gb(disk['total'])}"
            if on_disk is disk:
                entries.append(("", {**_static("install_dir", f"{kind} · {disk['label']}", "In use", detail), "dir": target}, False))
            else:
                row = _row("", "install_dir", f"{kind} · {disk['label']}", "action", "", detail=detail)
                entries.append(("", {**row, "via": "folder", "dir": target, "display": "Use", "action": "Use", "verb": True}, False))
        return entries

    def _steam_entries(self):
        if self._steam_state == "added":
            return [("", _static("steam", "Universe", "Added", "It is in your Steam library."), False)]
        busy = self._steam_state == "adding"
        detail = "Steam closes and opens again to take it in." if (self._steam or {}).get("running") else "It joins your Steam library."
        row = _row("", "steam", "Add to Steam", "action", "", detail=detail)
        return [("", {**row, "via": "steam", "display": "Adding…" if busy else "Add", "action": "" if busy else "Add", "verb": True}, False)]

    def _choice_entries(self):
        entries = []
        for key, label, detail in CHOICES:
            if key == "roms":
                row = {**_row("", "add_roms", label, "path", "", detail=detail), "display": "", "choice": key}
            else:
                row = {**_row("", "choice", label, "action", "", detail=detail), "display": "", "action": "Open", "choice": key}
            entries.append(("", row, False))
        return entries

    def _refresh(self):
        step = self._step_id()
        entries = []
        if self._loading or step == "look":
            pass
        elif step == "games":
            entries = self._games_entries()
        elif step == "empty":
            entries = self._choice_entries()
        elif step == "network":
            entries = network_entries(self._wifi)
        elif step == "steam":
            entries = self._steam_entries()
        elif step == "stores":
            entries = self._store_entries()
        elif step == "folders":
            entries = self._folder_entries()
        elif step == "adding":
            for key, label, display, state in self._summary():
                entries.append(("", {**_static(key, label, display), "state": state}, False))
        self._set_rows(*_shown(entries))

    def _commit(self):
        """The last step is answered: what is ticked goes in, and the setup closes once it is all in."""
        chosen = [launcher for launcher in self._tickable() if self._picked.get(launcher["id"]) and not launcher["state"]]
        if not chosen:
            self.finish()
            return
        self._finishing = True
        for launcher in chosen:
            self._start(launcher)
        self._refresh()
        self.stepChanged.emit()
        self.headChanged.emit()
        self._maybe_finish()

    def _maybe_finish(self):
        if self._finishing and not self._running():
            self._say_result()
            self.finish()

    def _say_result(self):
        """What the setup brought in, in one line: Home would otherwise look the same as before."""
        added = sum(launcher["count"] for launcher in self._launchers if launcher["state"] == "imported")
        waiting = [(self._source(launcher["via"]) or {}).get("name", launcher["via"]) for launcher in self._launchers if launcher["state"] == "waiting"]
        parts = [f"{_plural(added, 'game')} added." if added else "No games came in."]
        if waiting:
            parts.append(f"Sign in from Add a store, on Home, to bring in {', '.join(waiting)}.")
        self.message.emit(" ".join(parts))

    @Slot()
    def next(self):
        if self._loading or self._finishing:
            return
        if self._step >= len(self._steps) - 1:
            self._commit()
        else:
            self._go(self._step + 1)

    @Slot()
    def back(self):
        self._go(self._step - 1)

    @Slot()
    def finish(self):
        self._scan_wifi(False)
        self._finishing = False
        self._client.markOnboarded()
        self.finished.emit()

    def _launcher(self, ident):
        return next((launcher for launcher in self._launchers if launcher["id"] == ident), None)

    def _set_state(self, launcher, state, count=0, error=""):
        launcher.update(state=state, count=count, error=error)
        if self._step_id() in ("games", "adding"):
            self._refresh()
        self.headChanged.emit()
        self._maybe_finish()

    def _games_root(self):
        return str((self._prefs["config"].get("paths") or {}).get("games_root") or "")

    @Slot(int, result=bool)
    def runImport(self, index):
        row = self.row(index)
        if row.get("via") == "folder":
            ok = self._write({"key": "paths.games_root"}, row["dir"])
            self._refresh()
            return bool(ok)
        if row.get("via") == "steam":
            return self._add_to_steam()
        if row.get("via") == "component":
            ident = row["component"]
            return not self._components.busyOn(ident) and (self._components.propose(ident) or self._components.installById(ident))
        return False

    def _add_to_steam(self):
        if self._steam_state:
            return False
        self._steam_state = "adding"
        self._refresh()

        def done(_, error):
            self._steam_state = "" if error else "added"
            if error:
                self.message.emit(f"Could not add Universe to Steam: {error}")
            self._refresh()

        self._run(self._client.core.steam_add, done)
        return True

    @Slot(str, result=bool)
    def importFolder(self, path):
        """A ROM folder the user pointed at: what the installed emulators play in it joins the library."""
        path = str(path or "").strip()
        if not path:
            return False
        launcher = {
            "id": "folder:" + path,
            "name": os.path.basename(path.rstrip("/")) or path,
            "found": True,
            "games": 0,
            "importable": True,
            "via": "folder",
            "state": "",
            "count": 0,
            "error": "",
            "blocked": "",
            "detail": "",
            "reason": "",
            "where": "",
            "dir": path,
        }
        self._launchers.append(launcher)
        self._finishing = True
        self._queue.append(launcher)
        self._set_state(launcher, "queued")
        self._next_import()
        self.stepChanged.emit()
        return True

    def _start(self, launcher):
        if launcher["via"] in IMPORTERS:
            self._queue.append(launcher)
            self._set_state(launcher, "queued")
            self._next_import()
        elif launcher["via"] == "gog":
            self._adopt_gog(launcher)
        else:
            self._adopt(launcher)

    def _next_import(self):
        """One importer at a time, all writing the library; the rest of the setup stays usable meanwhile."""
        if not self._queue or any(launcher["state"] == "importing" and launcher["via"] in (*IMPORTERS, "folder") for launcher in self._launchers):
            return
        launcher = self._queue.pop(0)
        if launcher["via"] == "lutris":
            self._import(launcher, lambda: self._client.core.import_lutris(True), "Lutris import failed")
        elif launcher["via"] == "folder":
            self._import(launcher, lambda: self._client.core.import_folder(launcher["dir"], True), "ROM folder scan failed")
        else:
            self._import(launcher, lambda: self._client.core.import_roms(True), "Emulator folder scan failed")

    def _import(self, launcher, work, failed):
        def done(report, error):
            if error:
                self._set_state(launcher, "failed", error=error)
                self.message.emit(f"{failed}: {error}")
            else:
                imported = list(report.get("imported") or [])
                self._client.libraryChanged.emit([])
                self._components.load()
                self._set_state(launcher, "imported", len(imported))
                art = [f["id"] if isinstance(f, dict) else str(f) for f in imported]
                if art:
                    self._client.mediaRefreshMany(art)
            self._next_import()

        self._set_state(launcher, "importing")
        self._run(work, done)

    def _adopt_gog(self, launcher):
        current = [d.strip() for d in str(self._client.core.source_settings("gog").get("scan_dirs") or "").split(",") if d.strip()]
        missing = [d for d in self._gog_dirs if d not in current]
        if missing and not self._writable:
            self._set_state(launcher, "failed", error=f"Settings are read-only: add {', '.join(missing)} to sources.gog.scan_dirs in {self._owner()}.")
            return
        if missing and not self._client.setSourceSetting("gog", "scan_dirs", ",".join(current + missing)):
            self._set_state(launcher, "failed", error="Could not add the folders to the GOG source")
            return
        self._scan(launcher)

    def _source(self, ident):
        return next((s for s in self._sources if s["id"] == ident), None)

    def _reread(self):
        by_id = {s["id"]: s for s in self._client.sources()}
        self._sources = [by_id[s["id"]] for s in self._sources if s["id"] in by_id]

    def _adopt(self, launcher):
        source = self._source(launcher["via"])
        if source is None:
            self._set_state(launcher, "failed", error=_unusable(None, launcher["via"])[1])
            return
        if not source.get("enabled", True):
            if not self._writable:
                self._set_state(launcher, "failed", error=f"Settings are read-only: add {launcher['via']} to sources.enabled in {self._owner()}.")
                return
            self._client.enableSource(launcher["via"], True)
            self._reread()
        self._scan(launcher)

    def _scan(self, launcher):
        self._set_state(launcher, "importing")
        job = self._client.scan(launcher["via"])
        if job:
            self._scans[job] = launcher["id"]
        else:
            self._set_state(launcher, "failed", error="The scan could not start")

    def _on_job_finished(self, job, ok, text):
        launcher = self._launcher(self._scans.pop(job, "")) if job else None
        if launcher is None:
            return
        source = self._source(launcher["via"]) or {}
        name = source.get("name") or launcher["via"]
        if not ok:
            self._set_state(launcher, "failed", error=text)
            self.message.emit(f"{name} scan failed: {text}")
            return
        count = len(self._client.jobResult(job) or [])
        if not count and not source.get("logged_in", True):
            self._set_state(launcher, "waiting", error=f"Sign in to {name} to add them.")
            return
        if count:
            self._components.load()
        self._set_state(launcher, "imported", count)

    def _on_login(self, ok, text):
        if not ok:
            return
        self._reread()
        source = self._source(self._login.source)
        if source is not None and source["id"] not in self._signed_in:
            self._signed_in.append(source["id"])
        for store in self._stores:
            if store["id"] == self._login.source:
                store["signed_in"] = True
        for launcher in self._launchers:
            if launcher["state"] == "waiting" and launcher["via"] == self._login.source:
                self._scan(launcher)
        if source is not None and not any(launcher["via"] == source["id"] and launcher["found"] for launcher in self._launchers):
            launcher = self._store_launcher({"id": source["id"], "name": source.get("name", source["id"])}, source)
            self._launchers.append(launcher)
            self._picked[launcher["id"]] = True
        if self._step_id() in ("games", "stores", "adding"):
            self._refresh()
        self.headChanged.emit()

    def _write(self, row, payload):
        if row.get("pick"):
            self._picked[row["pick"]] = payload == "true"
            self.headChanged.emit()
            return True
        if row["key"] == "add_roms":
            return self.importFolder(payload)
        if row["key"] == "wifi":
            return self._wifi.setEnabled(payload == "true")
        ok = self._client.setConfig(row["key"], payload)
        if ok:
            self._prefs.update(config=self._client.config())
        return ok

    def _reload(self, row):
        self._refresh()

    def _head(self):
        if self._loading:
            return WELCOME, ""
        step = self._step_id()
        if step == "games" and not self._tickable() and not self._signable():
            step = "empty"
        if step == "adding" and not self._running():
            return TITLES["adding"], ""
        return TITLES.get(step, ""), SUBTITLES.get(step, "")

    def _set_rows(self, rows, groups):
        super()._set_rows(rows, groups)
        self.idleChanged.emit()

    def _added(self):
        """Games came in, or are on their way: leaving the setup then skips nothing."""
        return any(launcher["state"] in RUNNING or (launcher["state"] == "imported" and launcher["count"]) for launcher in self._launchers)

    def _idle(self):
        """No row on the step does anything: the looks put the focus on Continue, or Finish."""
        return all(row["type"] in ("static", "info") for row in self._rows)

    def _last(self):
        return not self._loading and self._step >= len(self._steps) - 1

    def _next_label(self):
        if self._loading or self._finishing:
            return ""
        if not self._last():
            return "Continue"
        return "Add games" if any(self._picked.get(launcher["id"]) for launcher in self._tickable() if not launcher["state"]) else "Finish"

    needed = Property(bool, _needed, constant=True)
    resuming = Property(bool, _held, notify=resumingChanged)
    # The card may be shown: the machine is read, or it is taking long enough that the card says it waits.
    ready = Property(bool, lambda self: not self._loading or self._patient, notify=readyChanged)
    steps = Property(list, lambda self: [dict(s) for s in self._steps], notify=stepChanged)
    step = Property(int, lambda self: self._step, notify=stepChanged)
    stepId = Property(str, _step_id, notify=stepChanged)
    title = Property(str, lambda self: self._head()[0], notify=headChanged)
    subtitle = Property(str, lambda self: self._head()[1], notify=headChanged)
    loading = Property(bool, lambda self: self._loading, notify=loadingChanged)
    idle = Property(bool, _idle, notify=idleChanged)
    added = Property(bool, _added, notify=headChanged)
    finishing = Property(bool, lambda self: self._finishing, notify=stepChanged)
    # The step's answers are already ticked as they should be: the keyboard's Enter, on the focused Continue, takes them.
    defaultsFit = Property(bool, lambda self: not self._loading and self._step_id() == "games", notify=stepChanged)
    nextLabel = Property(str, _next_label, notify=headChanged)
    last = Property(bool, _last, notify=stepChanged)
    looks = Property(list, lambda self: [t["id"] for t in themes.THEMES], constant=True)
    # Run again after a first start went through it: leaving skips nothing.
    again = Property(bool, lambda self: self._client.onboarded(), notify=headChanged)
