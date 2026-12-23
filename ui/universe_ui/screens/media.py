import hashlib
import os
import re
import shutil
from datetime import datetime
from itertools import islice

import shiboken6
from PySide6.QtCore import QLocale, QObject, QProcess, QTimer, QUrl, Signal, Slot

from ..qt import Property
from .paths import universe_home


def _month(when):
    return QLocale.c().monthName(when.month, QLocale.FormatType.ShortFormat)


def _when(value):
    try:
        when = datetime.fromisoformat(str(value))
    except (TypeError, ValueError):
        return str(value or "")
    if when.tzinfo is not None:
        when = when.astimezone()
    return f"{when.day} {_month(when)} {when:%Y · %H:%M}"


def _duration(seconds):
    seconds = int(seconds or 0)
    if seconds < 60:
        return f"{seconds} s"
    if seconds < 3600:
        return f"{seconds // 60} min"
    return f"{seconds // 3600} h {(seconds % 3600) // 60:02d}"


def _size(n):
    return QLocale.c().formattedDataSize(int(n or 0), 1, QLocale.DataSizeFormat.DataSizeTraditionalFormat)


def _cache_dir():
    path = os.path.join(universe_home("CACHE", ".cache"), "frames")
    os.makedirs(path, exist_ok=True)
    return path


FRAME_COUNT = 16
FRAME_WIDTH = 640
# The frame standing for the recording: about a fifth in, past the launch and the menus.
THUMB = 3
WORKERS = 2
KILL_WAIT_MS = 5000
# The core makes thumbnails in the background; the lists look for them this often while any is missing.
THUMB_POLL_MS = 400
# One watch event emits libraryChanged, recordingFiled and entryWritten in a row: one reload serves them.
RELOAD_MS = 400


class Frames:
    def __init__(self, path, duration):
        self.path = path
        self.dir = os.path.join(_cache_dir(), hashlib.sha1(path.encode()).hexdigest())
        self.duration = float(duration or 0)
        self.extracted = {i for i in range(FRAME_COUNT) if os.path.exists(self.file(i))}

    def file(self, index):
        return os.path.join(self.dir, f"{index:02d}.jpg")

    # ffmpeg's output until it exits 0: a run killed midway leaves no frame that later passes for extracted.
    def partial(self, index):
        return os.path.join(self.dir, f"{index:02d}.part.jpg")

    def seconds(self, index):
        return (index + 0.5) / FRAME_COUNT * self.duration

    def thumbnail(self):
        return THUMB if THUMB in self.extracted else None

    def complete(self):
        return len(self.extracted) == FRAME_COUNT


class Thumbs(QObject):
    """The thumbnails the core is making: `url(path)` is the file's URL once it is there, `version` bumps as they land."""

    versionChanged = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._version = 0
        self._pending = {}
        self._poll = QTimer(self)
        self._poll.setInterval(THUMB_POLL_MS)
        self._poll.timeout.connect(self._check)

    def want(self, rows):
        """Each (thumbnail, its shot): watched until the thumbnail lands, or the shot it would come from is gone."""
        new = {thumb: shot for thumb, shot in rows if thumb}
        if new:
            self._pending |= new
            self._poll.start()

    def _check(self):
        landed = {t for t in self._pending if os.path.exists(t)}
        lost = {t for t, shot in self._pending.items() if t not in landed and shot and not os.path.exists(shot)}
        for t in landed | lost:
            del self._pending[t]
        if landed:
            self._version += 1
        if landed or lost:
            self.versionChanged.emit()
        if not self._pending:
            self._poll.stop()

    @Slot(str, result=str)
    def url(self, path):
        return QUrl.fromLocalFile(path).toString() if path and os.path.exists(path) else ""

    def shutdown(self):
        self._poll.stop()

    version = Property(int, lambda self: self._version, notify=versionChanged)
    pending = Property(int, lambda self: len(self._pending), notify=versionChanged)


class RecordingsList(QObject):
    rowsChanged = Signal()
    framesChanged = Signal()
    gameIdChanged = Signal()

    def __init__(self, client, parent=None):
        super().__init__(parent)
        self._client = client
        self._game_id = ""
        self._rows = []
        self._rows_out = None
        self._frames = {}
        self._map_out = None
        self._queue = []
        self._running = {}
        self._closed = False
        self._all = False
        # None until the first frame says whether the GPU decodes: VAAPI takes a quarter of the time and memory.
        self._hw = None
        self._vaapi = (client.gpu() or {}).get("vaapi")
        client.recordingFiled.connect(lambda session, ident, path: self.loadAll() if self._all else ident == self._game_id and self.load(ident))

    @Slot(str)
    def load(self, game_id):
        self._load(game_id, False)

    @Slot()
    def loadAll(self):
        self._load("", True)

    def _load(self, game_id, all_games):
        self._game_id, self._all = game_id, all_games
        self.gameIdChanged.emit()
        self._queue.clear()
        rows = []
        for line in self._client.sessions(game_id):
            rec = line.get("recording")
            if not rec:
                continue
            path = str(rec.get("path") or "")
            session = str(line.get("session") or "")
            rows.append(
                {
                    "session": session,
                    "path": path,
                    "url": QUrl.fromLocalFile(path).toString() if path else "",
                    "size": rec.get("size") or 0,
                    "sizeText": _size(rec.get("size")),
                    "duration_s": line.get("duration_s") or 0,
                    "durationText": _duration(line.get("duration_s")),
                    "dateText": _when(line.get("ended_at")),
                    "hasJournal": line.get("journal") is not None,
                    "created_at": str(line.get("ended_at") or ""),
                    "gameId": str(line.get("game") or ""),
                    "gameTitle": str(line.get("title") or ""),
                }
            )
            if path and session and session not in self._frames:
                self._frames[session] = Frames(path, rec.get("duration_s") or line.get("duration_s"))
        self._rows = rows
        self._changed()
        for row in rows:
            self._want_thumbnail(row["session"])
        self._pump()

    def _changed(self):
        self._rows_out = None
        self._map_out = None
        self.rowsChanged.emit()
        self.framesChanged.emit()

    @Slot()
    def unload(self):
        self._all = False

    def warm(self, session, path, duration):
        if path and session and session not in self._frames:
            self._frames[session] = Frames(path, duration)
        self._want_thumbnail(session)
        self._pump()

    # Frames built off the UI thread (the media timeline's), taken in for the sessions not known yet.
    def adopt(self, frames):
        for session, entry in frames.items():
            if session not in self._frames:
                self._frames[session] = entry
        for session in frames:
            self._want_thumbnail(session)
        self._pump()

    def has_thumbnail(self, session):
        frames = self._frames.get(session)
        return frames is not None and frames.thumbnail() is not None

    def thumbnail_url(self, session):
        frames = self._frames.get(session)
        if frames is None or frames.thumbnail() is None:
            return ""
        return QUrl.fromLocalFile(frames.file(THUMB)).toString()

    @Slot(str, str, result=bool)
    def remove(self, game_id, session):
        if not self._client.removeRecording(game_id, session):
            return False
        self._queue = [j for j in self._queue if j[0] != session]
        self._kill(session)
        frames = self._frames.pop(session, None)
        if frames is not None:
            shutil.rmtree(frames.dir, ignore_errors=True)
            self._map_out = None
            self.framesChanged.emit()
        return True

    # The picked recording's frames go first; another session's frames still waiting are dropped, its thumbnails stay.
    @Slot(str)
    def select(self, session):
        frames = self._frames.get(session)
        if frames is None:
            return
        jobs = [(session, i) for i in range(FRAME_COUNT) if i not in frames.extracted and (session, i) not in self._running]
        self._queue = jobs + [j for j in self._queue if j[0] != session and j[1] == THUMB]
        self._kill_frames_of_others(session)
        self._pump()

    def _kill_frames_of_others(self, session):
        for job, proc in list(self._running.items()):
            if job[0] != session and job[1] != THUMB:
                self._stop(job, proc)

    def _want_thumbnail(self, session):
        frames = self._frames.get(session)
        job = (session, THUMB)
        if frames is not None and frames.thumbnail() is None and job not in self._queue and job not in self._running:
            self._queue.append(job)

    def _pump(self):
        while self._queue and len(self._running) < WORKERS and not self._closed:
            job = self._queue.pop(0)
            frames = self._frames.get(job[0])
            if job in self._running or frames is None or frames.duration <= 0 or not os.path.exists(frames.path):
                continue
            self._extract(job, frames, self._vaapi if self._hw is not False else None)

    def _extract(self, job, frames, vaapi):
        ffmpeg = shutil.which("ffmpeg")
        if not ffmpeg:
            return
        index = job[1]
        os.makedirs(frames.dir, exist_ok=True)
        proc = QProcess(self)
        self._running[job] = proc
        proc.finished.connect(lambda code, status: self._extracted(job, proc, code, vaapi is not None))
        proc.start(ffmpeg, _ffmpeg_args(frames.path, frames.seconds(index), frames.partial(index), vaapi))

    def _extracted(self, job, proc, code, hw):
        self._finish(job, proc)
        session, index = job
        frames = self._frames.get(session)
        if frames is not None and code == 0 and os.path.exists(frames.partial(index)):
            os.replace(frames.partial(index), frames.file(index))
            frames.extracted.add(index)
            if hw:
                self._hw = True
            self._map_out = None
            self.framesChanged.emit()
        elif hw and self._hw is not True and frames is not None:
            # The GPU path failed before it ever worked: this run decodes in software, the job goes again.
            self._hw = False
            self._queue.insert(0, job)
        self._pump()

    def _finish(self, job, proc):
        self._running.pop(job, None)
        if shiboken6.isValid(proc):
            proc.deleteLater()

    def _stop(self, job, proc):
        proc.finished.disconnect()
        proc.kill()
        proc.waitForFinished(KILL_WAIT_MS)
        self._finish(job, proc)

    def _kill(self, session=None):
        for job, proc in list(self._running.items()):
            if session is None or job[0] == session:
                self._stop(job, proc)

    def shutdown(self):
        self._closed = True
        self._queue.clear()
        self._kill()

    # The listed sessions only: the map is read by every row, so it is built once per change and kept small.
    def _frame_map(self):
        if self._map_out is None:
            out = {}
            for row in self._rows:
                frames = self._frames.get(row["session"])
                if frames is None:
                    continue
                thumb = frames.thumbnail()
                out[row["session"]] = {
                    "thumbnail": QUrl.fromLocalFile(frames.file(thumb)).toString() if thumb is not None else "",
                    "frames": [QUrl.fromLocalFile(frames.file(i)).toString() if i in frames.extracted else "" for i in range(FRAME_COUNT)],
                    "complete": frames.complete(),
                    "duration": frames.duration,
                }
            self._map_out = out
        return self._map_out

    def _rows_list(self):
        if self._rows_out is None:
            self._rows_out = [dict(r) for r in self._rows]
        return self._rows_out

    rows = Property(list, _rows_list, notify=rowsChanged)
    count = Property(int, lambda self: len(self._rows), notify=rowsChanged)
    frameMap = Property(dict, _frame_map, notify=framesChanged)
    gameId = Property(str, lambda self: self._game_id, notify=gameIdChanged)
    hardware = Property(bool, lambda self: self._vaapi is not None and self._hw is not False, notify=framesChanged)


def _ffmpeg_args(path, seconds, out, vaapi):
    head = ["-loglevel", "error", "-y"]
    if vaapi:
        head += ["-hwaccel", "vaapi", "-hwaccel_device", vaapi, "-hwaccel_output_format", "vaapi"]
    scale = f"scale_vaapi=w={FRAME_WIDTH}:h=-2:format=nv12,hwdownload,format=nv12" if vaapi else f"scale={FRAME_WIDTH}:-2"
    return [*head, "-ss", f"{seconds:.3f}", "-i", path, "-frames:v", "1", "-vf", scale, "-q:v", "4", out]


class ScreenshotsList(QObject):
    rowsChanged = Signal()
    gameIdChanged = Signal()

    def __init__(self, client, thumbs, parent=None):
        super().__init__(parent)
        self._client = client
        self._thumbs = thumbs
        self._game_id = ""
        self._rows = []
        self._all = False
        self._generation = 0
        client.libraryChanged.connect(self._changed)

    def _changed(self, ids):
        if self._all:
            self.loadAll()
        elif self._game_id and (not ids or self._game_id in ids):
            self.load(self._game_id)

    @Slot(str)
    def load(self, game_id):
        self._load(game_id, False)

    @Slot()
    def loadAll(self):
        self._begin("", True)
        generation = self._generation
        self._client.runAsync(lambda: self._build(""), lambda rows: self._landed(generation, rows))

    def _load(self, game_id, all_games):
        self._begin(game_id, all_games)
        self._landed(self._generation, self._build(game_id))

    def _begin(self, game_id, all_games):
        self._generation += 1
        self._game_id, self._all = game_id, all_games
        self.gameIdChanged.emit()

    def _build(self, game_id):
        lines = self._client.sessions(game_id)
        journaled = {(str(line.get("game") or ""), str(line.get("session") or "")) for line in lines if line.get("journal")}
        return [_shot_row(shot, journaled) for shot in self._client.screenshots(game_id)]

    def _landed(self, generation, rows):
        if generation != self._generation:
            return
        self._thumbs.want((r["thumb"], r["path"]) for r in rows if not r["thumbReady"])
        if rows != self._rows:
            self._rows = rows
            self.rowsChanged.emit()

    @Slot(str, result=list)
    def of(self, game_id):
        return [r for r in self._rows if r["gameId"] == game_id]

    @Slot(int, result=list)
    def latest(self, limit):
        return self._rows[:limit]

    @Slot()
    def unload(self):
        self._all = False

    @Slot(str, str, result=bool)
    def remove(self, game_id, name):
        return bool(self._client.removeScreenshot(game_id, name))

    rows = Property(list, lambda self: [dict(r) for r in self._rows], notify=rowsChanged)
    count = Property(int, lambda self: len(self._rows), notify=rowsChanged)
    gameId = Property(str, lambda self: self._game_id, notify=gameIdChanged)


def _shot_row(shot, journaled):
    path = str(shot.get("path") or "")
    session = str(shot.get("session") or "")
    ident = str(shot.get("game") or "")
    return {
        "name": os.path.basename(path),
        "path": path,
        "url": QUrl.fromLocalFile(path).toString() if path else "",
        "thumb": str(shot.get("thumb") or ""),
        "thumbReady": bool(shot.get("thumb_ready")),
        "taken_at": str(shot.get("taken_at") or ""),
        "dateText": _when(shot.get("taken_at")),
        "session": session,
        "hasJournal": (ident, session) in journaled,
        "gameId": ident,
        "gameTitle": str(shot.get("title") or ""),
    }


# One list row from the core's `media` row; a recording's picture is `MediaTimeline.image(session)`, off the row.
def _media_row(r):
    kind = str(r.get("kind") or "")
    ident = str(r.get("game") or "")
    session = str(r.get("session") or "")
    path = str(r.get("path") or "")
    duration = int(r.get("duration_s") or 0)
    return {
        "kind": kind,
        "key": f"{kind}:{ident}:{path if kind == 'shot' else session or path}",
        "gameId": ident,
        "gameTitle": str(r.get("title") or ""),
        "when": str(r.get("when") or ""),
        "dateText": _when(r.get("date")),
        "session": session,
        "path": path,
        "name": os.path.basename(path) if kind == "shot" else "",
        "url": QUrl.fromLocalFile(path).toString() if kind == "shot" and path else "",
        "thumb": str(r.get("thumb") or ""),
        "thumbReady": bool(r.get("thumb_ready")),
        "hasJournal": bool(r.get("has_journal")),
        "title": _duration(duration) if kind == "recording" else str(r.get("heading") or "") if kind == "journal" else "",
        "excerpt": str(r.get("excerpt") or "") if kind == "journal" else "",
        "durationText": _duration(duration) if kind != "shot" and duration else "",
    }


class MediaTimeline(QObject):
    rowsChanged = Signal()
    loadingChanged = Signal()
    imagesChanged = Signal()

    def __init__(self, client, recordings, thumbs, parent=None):
        super().__init__(parent)
        self._client = client
        self._recordings = recordings
        self._thumbs = thumbs
        self._rows = []
        self._rows_out = None
        self._loaded = False
        self._loading = False
        self._error = ""
        self._generation = 0
        self._images = 0
        self._recorded = []
        self._framed_now = set()
        self._reload = QTimer(self)
        self._reload.setSingleShot(True)
        self._reload.setInterval(RELOAD_MS)
        self._reload.timeout.connect(self.load)
        client.libraryChanged.connect(lambda ids: self._loaded and self._reload.start())
        client.recordingFiled.connect(lambda session, ident, path: self._loaded and self._reload.start())
        client.entryWritten.connect(lambda session, ident: self._loaded and self._reload.start())
        recordings.framesChanged.connect(lambda: self._loaded and self._framed())

    @Slot()
    def load(self):
        self._loaded = True
        self._generation += 1
        generation = self._generation
        if not self._loading or self._error:
            self._loading, self._error = True, ""
            self.loadingChanged.emit()
        self._client.mediaAsync("", _build_media, lambda built: self._landed(generation, built), lambda e: self._missed(generation, e))

    # Over rows already shown the failure is a notice and the rows stay; with none, the page says why.
    def _missed(self, generation, e):
        if generation != self._generation:
            return
        self._loading = False
        if self._rows:
            self._client.error.emit(e.kind, e.message)
        else:
            self._error = e.message
        self.loadingChanged.emit()

    def _landed(self, generation, built):
        if generation != self._generation:
            return
        rows, frames = built
        self._loading = False
        self.loadingChanged.emit()
        self._recordings.adopt(frames)
        changed = rows != self._rows
        if changed:
            self._rows, self._rows_out = rows, None
        self._recorded = [r["session"] for r in rows if r["kind"] == "recording"]
        self._framed_now = self._thumbnailed()
        self._thumbs.want((r["thumb"], r["path"]) for r in rows if r["thumb"] and not r["thumbReady"])
        if changed:
            self.rowsChanged.emit()

    def _thumbnailed(self):
        return {s for s in self._recorded if self._recordings.has_thumbnail(s)}

    # A frame landing or going repaints the cards bound to `imageVersion`: re-sending the rows would rebuild every card.
    def _framed(self):
        now = self._thumbnailed()
        if now != self._framed_now:
            self._framed_now = now
            self._images += 1
            self.imagesChanged.emit()

    @Slot(str, result=str)
    def image(self, session):
        return self._recordings.thumbnail_url(session)

    @Slot()
    def unload(self):
        self._loaded = False

    def _rows_list(self):
        if self._rows_out is None:
            self._rows_out = [dict(r) for r in self._rows]
        return self._rows_out

    @Slot(str, int, result=list)
    def latest(self, kind, limit):
        return [dict(r) for r in islice((r for r in self._rows if r["kind"] == kind), limit)]

    rows = Property(list, _rows_list, notify=rowsChanged)
    count = Property(int, lambda self: len(self._rows), notify=rowsChanged)
    loading = Property(bool, lambda self: self._loading, notify=loadingChanged)
    error = Property(str, lambda self: self._error, notify=loadingChanged)
    imageVersion = Property(int, lambda self: self._images, notify=imagesChanged)


# Off the UI thread: the rows, and a `Frames` (16 stats each) for every recording.
def _build_media(core_rows):
    rows = [_media_row(r) for r in core_rows]
    frames = {}
    for r in core_rows:
        if r.get("kind") == "recording" and r.get("path") and r.get("session"):
            frames[str(r["session"])] = Frames(str(r["path"]), r.get("duration_s"))
    return rows, frames


LIST_ITEM = re.compile(r"^\s*(?:[-*+]|\d+[.)])\s+")


def markdown_blocks(paragraphs):
    blocks = []
    for p in paragraphs:
        if blocks and LIST_ITEM.match(p) and LIST_ITEM.match(blocks[-1].rsplit("\n", 1)[-1]):
            blocks[-1] += "\n" + p
        else:
            blocks.append(p)
    return blocks


SESSION_ID = re.compile(r"^\d{8}-\d{6}$")

STATE_TITLES = {"pending": "", "none": "", "failed": "Journal failed", "deferred": "Journal put off"}


def _untitled(state):
    return STATE_TITLES.get(state, "Untitled")


def _empty_row():
    """Every key a journal row carries, so a session without an entry reads like one."""
    return {
        "retry_at": "",
        "retryText": "",
        "reason": "",
        "provider": "",
        "paragraphs": [],
        "blocks": [],
        "next_up": "",
        "images": [],
        "written_at": "",
    }


class JournalList(QObject):
    rowsChanged = Signal()
    gameIdChanged = Signal()
    liveChanged = Signal()
    loadingChanged = Signal()

    def __init__(self, client, parent=None):
        super().__init__(parent)
        self._client = client
        self._game_id = ""
        self._rows = []
        self._rows_out = None
        self._all = False
        self._loading = False
        self._generation = 0
        client.entryWritten.connect(lambda session, ident: self.loadAll() if self._all else ident == self._game_id and self.load(ident))

    @Slot(str)
    def load(self, game_id):
        self._begin(game_id, False)
        self._landed(self._generation, self._build(game_id))

    # Every game's sessions and entries are read on a worker; the rows shown stay until the new ones land.
    @Slot()
    def loadAll(self):
        self._begin("", True)
        generation = self._generation
        self._client.runAsync(lambda: self._build(""), lambda rows: self._landed(generation, rows))

    def _begin(self, game_id, all_games):
        self._generation += 1
        self._game_id, self._all = game_id, all_games
        self.gameIdChanged.emit()
        self.liveChanged.emit()
        self._set_loading(all_games)

    def _set_loading(self, loading):
        if loading != self._loading:
            self._loading = loading
            self.loadingChanged.emit()

    def _landed(self, generation, rows):
        if generation != self._generation:
            return
        changed = rows != self._rows
        if changed:
            self._rows, self._rows_out = rows, None
        self._set_loading(False)
        if changed:
            self.rowsChanged.emit()

    # The newest entries written, `game_id`'s alone when given.
    @Slot(str, int, result=list)
    def written(self, game_id, limit):
        return list(islice((r for r in self._rows if r["state"] == "written" and game_id in ("", r["gameId"])), limit))

    def _build(self, game_id):
        lines = self._client.sessions(game_id)
        recorded = {(str(line.get("game") or ""), str(line.get("session") or "")) for line in lines if line.get("recording")}
        played = {}
        for line in lines:
            sid = str(line.get("session") or "")
            if SESSION_ID.match(sid):
                played.setdefault(str(line.get("game") or game_id), []).append(line)
        if game_id:
            titles = {game_id: str(self._client.game(game_id).get("title") or game_id)}
        else:
            titles = {}
            for line in lines:
                titles.setdefault(str(line.get("game") or ""), str(line.get("title") or ""))
        rows = [row for ident, title in titles.items() for row in self._rows_of(ident, title, recorded, played.get(ident) or [])]
        # Session ids are timestamps: a pending entry sorts among the written ones by when it was played.
        rows.sort(key=lambda r: r["session"], reverse=True)
        return rows

    def _rows_of(self, game_id, title, recorded, played):
        rows = []
        for entry in self._client.journal(game_id):
            session = str(entry.get("session") or "")
            state = str(entry.get("state") or "written")
            paragraphs = [str(p) for p in entry.get("paragraphs") or []]
            duration = int(entry.get("duration_s") or 0)
            rows.append(
                {
                    "session": session,
                    "title": str(entry.get("title") or _untitled(state)),
                    "state": state,
                    "retry_at": str(entry.get("retry_at") or ""),
                    "retryText": _when(entry.get("retry_at")) if state == "deferred" else "",
                    "reason": paragraphs[0] if state in ("failed", "deferred") and paragraphs else "",
                    "started_at": str(entry.get("started_at") or ""),
                    "dateText": _when(entry.get("written_at") or entry.get("started_at")),
                    "duration_s": duration,
                    "durationText": _duration(duration) if duration else "",
                    "provider": str(entry.get("provider") or ""),
                    "paragraphs": paragraphs,
                    "blocks": markdown_blocks(paragraphs),
                    "next_up": str(entry.get("next_up") or ""),
                    "images": [QUrl.fromLocalFile(str(p)).toString() for p in entry.get("images") or []],
                    "hasRecording": (game_id, session) in recorded,
                    "written_at": str(entry.get("written_at") or ""),
                    "gameId": game_id,
                    "gameTitle": title,
                }
            )
        # A session the module never wrote for (an imported recording, a game journaled later) is a row of its own: one action away from an entry.
        seen = {r["session"] for r in rows}
        for line in played:
            session = str(line.get("session") or "")
            if session in seen:
                continue
            duration = int(line.get("duration_s") or 0)
            rows.append(
                {
                    **_empty_row(),
                    "session": session,
                    "title": "",
                    "state": "none",
                    "started_at": str(line.get("started_at") or ""),
                    "dateText": _when(line.get("ended_at") or line.get("started_at")),
                    "duration_s": duration,
                    "durationText": _duration(duration) if duration else "",
                    "hasRecording": (game_id, session) in recorded,
                    "gameId": game_id,
                    "gameTitle": title,
                }
            )
        return rows

    @Slot()
    def unload(self):
        self._all = False
        self.liveChanged.emit()

    @Slot(str, str, result=bool)
    def remove(self, game_id, session):
        return bool(self._client.removeJournalEntry(game_id, session))

    @Slot(str, str, result=bool)
    @Slot(str, str, bool, result=bool)
    def write(self, game_id, session, rewrite=False):
        return bool(self._client.journalWrite(game_id, session, rewrite))

    def _rows_list(self):
        if self._rows_out is None:
            self._rows_out = [dict(r) for r in self._rows]
        return self._rows_out

    rows = Property(list, _rows_list, notify=rowsChanged)
    count = Property(int, lambda self: len(self._rows), notify=rowsChanged)
    loading = Property(bool, lambda self: self._loading, notify=loadingChanged)
    gameId = Property(str, lambda self: self._game_id, notify=gameIdChanged)
    # Whether an entry written now reloads every game's rows; one game's load follows only that game.
    live = Property(bool, lambda self: self._all, notify=liveChanged)


POLL_MS = 10000
# The wall lifts at its own instant; the timer that waits for it never sleeps past half an hour, so a clock change cannot strand it.
RETRY_FLOOR_MS = 60_000
RETRY_CEILING_MS = 30 * 60_000


def _seconds_until(stamp):
    try:
        when = datetime.fromisoformat(stamp)
    except (TypeError, ValueError):
        return None
    return max(0.0, (when - datetime.now(when.tzinfo)).total_seconds())


class PendingJournals(QObject):
    changed = Signal()
    appeared = Signal(str, str)
    resolved = Signal(str, str, str, str)

    def __init__(self, client, parent=None):
        super().__init__(parent)
        self._client = client
        self._rows = []
        self._announced = set()
        self._busy = False
        self._again = False
        self._sweeping = False
        self._timer = QTimer(self)
        self._timer.setInterval(POLL_MS)
        self._timer.timeout.connect(self.refresh)
        self._retry = QTimer(self)
        self._retry.setSingleShot(True)
        self._retry.timeout.connect(self._sweep)
        client.entryWritten.connect(lambda session, ident: self.refresh())
        client.sessionEnded.connect(lambda *args: self.refresh())
        self.refresh()

    # The read runs off the UI thread; a refresh asked meanwhile runs once the reply is in.
    @Slot()
    def refresh(self):
        if self._busy:
            self._again = True
            return
        self._busy = True
        self._client.runAsync(self._client.pendingJournals, self._apply)

    def _apply(self, entries):
        self._busy = False
        rows = [
            {
                "game": str(entry.get("game") or ""),
                "title": str(entry.get("title") or ""),
                "session": str(entry.get("session") or ""),
                "started_at": str(entry.get("started_at") or ""),
            }
            for entry in entries or []
        ]
        before = {r["session"]: r for r in self._rows}
        now = {r["session"]: r for r in rows}
        self._rows = rows
        if rows:
            self._timer.start()
        else:
            self._timer.stop()
            self._sweep()
        self.changed.emit()
        for session, row in now.items():
            if session not in self._announced:
                self._announced.add(session)
                self.appeared.emit(session, row["title"])
        for session, row in before.items():
            if session not in now:
                self._resolve(session, row["game"])
        if self._again:
            self._again = False
            self.refresh()

    # Nothing being written: hand the core whatever is owed, and come back when the next entry falls due.
    def _sweep(self):
        if self._sweeping:
            return
        self._sweeping = True
        self._client.runAsync(self._client.sweepJournals, self._swept)

    def _swept(self, report):
        self._sweeping = False
        report = report or {}
        if report.get("started"):
            self.refresh()
            return
        due = _seconds_until(str(report.get("next") or ""))
        if due is None:
            self._retry.stop()
            return
        self._retry.start(int(max(RETRY_FLOOR_MS, min(due * 1000, RETRY_CEILING_MS))))

    def _resolve(self, session, game):
        entry = next((e for e in self._client.journal(game) if str(e.get("session") or "") == session), None)
        # Its unit died with the file left behind: put off, not done.
        if entry is None or entry.get("state") == "pending":
            return
        state = str(entry.get("state") or "written")
        paragraphs = [str(p) for p in entry.get("paragraphs") or []]
        text = (paragraphs[0] if paragraphs else "") if state in ("failed", "deferred") else str(entry.get("title") or "Untitled")
        self.resolved.emit(session, game, state, text)

    def shutdown(self):
        self._timer.stop()
        self._retry.stop()

    rows = Property(list, lambda self: [dict(r) for r in self._rows], notify=changed)
    count = Property(int, lambda self: len(self._rows), notify=changed)
