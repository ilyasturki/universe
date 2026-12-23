import contextlib
import functools
import itertools
import operator
import os
from typing import Any, cast

from PySide6.QtCore import (
    QAbstractItemModel,
    QAbstractListModel,
    QDateTime,
    QModelIndex,
    QObject,
    QPersistentModelIndex,
    Qt,
    QTimer,
    QUrl,
    Signal,
    Slot,
)
from PySide6.QtGui import QImage
from PySide6.QtQml import QmlElement

from .qt import QVARIANT, Property

QML_IMPORT_NAME = "Universe"
QML_IMPORT_MAJOR_VERSION = 1

MODEL_DATA_ROLE = Qt.ItemDataRole.UserRole + 1

SOURCE_NAMES = {"gog": "GOG", "steam": "Steam", "epic": "Epic Games", "itch": "itch.io", "manual": "Added by hand"}

GAME_ROLES = [
    "id",
    "title",
    "sortTitle",
    "favorite",
    "hidden",
    "playTime",
    "playCount",
    "lastPlayed",
    "addedAt",
    "recentAt",
    "releaseYear",
    "developerList",
    "publisherList",
    "genreList",
    "players",
    "description",
    "summary",
    "source",
    "platform",
    "achievementsTotal",
    "achievementsNoted",
    "achievementsUnlocked",
    "tags",
    "assets",
    "collections",
    "extra",
    "installing",
    "progress",
]

KNOWN_METADATA = {
    "developers",
    "developer",
    "publishers",
    "publisher",
    "genres",
    "genre",
    "release_year",
    "players",
    "description",
    "summary",
}


def _as_list(value):
    if value is None or value == "":
        return []
    if isinstance(value, str):
        return [v.strip() for v in value.split(",") if v.strip()]
    return [str(v) for v in value]


def sort_title(title):
    first, _, rest = title.partition(" ")
    return rest if rest and first.lower() in ("the", "a", "an") else title


ASSET_SLOTS = ("box_front", "square", "banner", "background", "logo", "wallpaper")


def file_url(path):
    if not path:
        return QUrl()
    if "://" in str(path):
        return QUrl(path)
    # The mtime query keys the image cache: a slot replaced in place repaints instead of showing the cached bytes.
    url = QUrl.fromLocalFile(str(path))
    with contextlib.suppress(OSError):
        url.setQuery(f"v={int(os.stat(path).st_mtime_ns // 1_000_000)}")
    return url


@functools.lru_cache(maxsize=512)
def _blank_left(link):
    url = QUrl(link)
    if not url.isLocalFile():
        return 0.0
    image = QImage(url.toLocalFile()).convertToFormat(QImage.Format.Format_Alpha8)
    if image.isNull():
        return 0.0
    data, stride, width = bytes(image.constBits()), image.bytesPerLine(), image.width()
    inked = (data[y * stride : y * stride + width].lstrip(b"\0") for y in range(image.height()))
    return min((width - len(row) for row in inked if row), default=0) / width


def _source_kind(value):
    if isinstance(value, dict):
        return str(value.get("kind") or value.get("id") or value.get("name") or "")
    return str(value or "")


# Pegasus extras are lists (`extra["metacritic"][0]`); the core keeps scalars under metadata.
def _extras(meta):
    out = {}
    for key, value in meta.items():
        if key in KNOWN_METADATA or key.endswith(("_id", "_appid")) or value in (None, "", 0, [], {}):
            continue
        out[key.replace("_", "-")] = list(value) if isinstance(value, (list, tuple)) else [value]
    return out


def _datetime(value):
    if not value:
        return None
    dt = QDateTime.fromString(str(value), Qt.DateFormat.ISODate)
    return dt if dt.isValid() else None


class GameAssets(QObject):
    changed = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._urls = dict.fromkeys(ASSET_SLOTS, QUrl())
        self._shots = []

    # A refresh that moves no picture stays silent: a list handed over again rebuilds every view of it.
    def update(self, media):
        media = media or {}
        urls = {k: file_url(media.get(k)) for k in ASSET_SLOTS}
        shots = [file_url(p) for p in (media.get("screenshots") or [])]
        if urls == self._urls and shots == self._shots:
            return
        self._urls, self._shots = urls, shots
        self.changed.emit()

    boxFront = Property(QUrl, lambda self: self._urls["box_front"], notify=changed)
    square = Property(QUrl, lambda self: self._urls["square"], notify=changed)
    banner = Property(QUrl, lambda self: self._urls["banner"], notify=changed)
    background = Property(QUrl, lambda self: self._urls["background"], notify=changed)
    logo = Property(QUrl, lambda self: self._urls["logo"], notify=changed)
    logoInset = Property(float, lambda self: _blank_left(self._urls["logo"].toString()), notify=changed)
    wallpaper = Property(QUrl, lambda self: self._urls["wallpaper"], notify=changed)
    screenshotList = Property(list, lambda self: list(self._shots), notify=changed)


class Game(QObject):
    changed = Signal()
    favoriteChanged = Signal()
    progressChanged = Signal()

    def __init__(self, data, library, parent=None):
        super().__init__(parent)
        self._library = library
        self._assets = GameAssets(self)
        self._collections = None
        self._installing = False
        self._progress = -1.0
        self.update(data)

    def update(self, data):
        raw = data or {}
        before = dict(self.__dict__)
        meta = raw.get("metadata") or {}
        stats = raw.get("stats") or {}
        self._id = str(raw.get("id") or "")
        self._title = str(raw.get("title") or self._id)
        self._sortTitle = str(raw.get("sort_title") or sort_title(self._title))
        self._favorite = bool(raw.get("favorite", False))
        self._hidden = bool(raw.get("hidden", False))
        self._playTime = round(float(stats.get("hours") or 0) * 3600)
        self._playCount = int(stats.get("play_count") or 0)
        self._lastPlayed = _datetime(stats.get("last_played"))
        self._addedAt = _datetime(raw.get("added_at"))
        self._releaseYear = int(meta.get("release_year") or raw.get("release_year") or 0)
        self._developers = _as_list(meta.get("developers") or meta.get("developer"))
        self._publishers = _as_list(meta.get("publishers") or meta.get("publisher"))
        self._genres = _as_list(meta.get("genres") or meta.get("genre"))
        self._players = int(meta.get("players") or 1)
        self._description = str(meta.get("description") or "")
        self._summary = str(meta.get("summary") or "")
        self._source = _source_kind(raw.get("source"))
        achievements = raw.get("achievements") or {}
        self._achievementsTotal = int(achievements.get("total") or 0)
        self._achievementsNoted = bool(achievements.get("noted"))
        self._achievementsUnlocked = int(achievements.get("unlocked") or 0)
        self._platform = str(raw.get("platform") or "")
        effective = raw.get("effective") or {}
        self._runner = str(effective.get("runner") or "")
        self._runnerName = str(effective.get("runner_name") or self._runner)
        self._tags = _as_list(raw.get("tags"))
        self._extra = _extras(meta)
        self._version = dict(raw.get("version") or {})
        self._assets.update(raw.get("media"))
        if self.__dict__ != before:
            self.changed.emit()
            self.favoriteChanged.emit()

    def _update_state(self):
        v = self._version
        status, reason, store = (str(v.get(k) or "") for k in ("status", "reason", "store"))
        if status == "update" and reason == "not-owned":
            return f"Update available, not owned on {SOURCE_NAMES.get(store, store)}"
        return {"update": "Update available", "current": "Up to date"}.get(status, "")

    def _update_action(self):
        v = self._version
        return "update" if v.get("status") == "update" and v.get("how") == "apply" else ""

    def _update_mark(self):
        return "update" if self._version.get("status") == "update" else ""

    def setCollections(self, model):
        if model is self._collections:
            return
        self._collections = model
        self.changed.emit()

    def _set_favorite(self, value):
        value = bool(value)
        if value == self._favorite:
            return
        self._favorite = value
        self.favoriteChanged.emit()
        self.changed.emit()
        if self._library is not None:
            self._library.setGameKey(self._id, "favorite", "true" if value else "false")

    @Slot()
    def launch(self):
        if self._library is not None:
            self._library.launch(self)

    @Slot(QObject)
    def launchWith(self, grab):
        if self._library is not None:
            image = grab.property("image") if grab is not None else None
            self._library.launch(self, image)

    id = Property(str, lambda self: self._id, notify=changed)
    title = Property(str, lambda self: self._title, notify=changed)
    sortTitle = Property(str, lambda self: self._sortTitle, notify=changed)
    favorite = Property(bool, lambda self: self._favorite, _set_favorite, notify=favoriteChanged)
    hidden = Property(bool, lambda self: self._hidden, notify=changed)
    playTime = Property(int, lambda self: self._playTime, notify=changed)
    playCount = Property(int, lambda self: self._playCount, notify=changed)
    lastPlayed = Property(QVARIANT, lambda self: self._lastPlayed, notify=changed)
    addedAt = Property(QVARIANT, lambda self: self._addedAt, notify=changed)

    def _recent_at(self):
        stamps = [d for d in (self._lastPlayed, self._addedAt) if d is not None]
        return max(stamps) if stamps else None

    # The later of the last session and the arrival: what HOME orders by.
    recentAt = Property(QVARIANT, _recent_at, notify=changed)
    releaseYear = Property(int, lambda self: self._releaseYear, notify=changed)
    developerList = Property(list, lambda self: list(self._developers), notify=changed)
    publisherList = Property(list, lambda self: list(self._publishers), notify=changed)
    genreList = Property(list, lambda self: list(self._genres), notify=changed)
    players = Property(int, lambda self: self._players, notify=changed)
    description = Property(str, lambda self: self._description, notify=changed)
    summary = Property(str, lambda self: self._summary, notify=changed)
    source = Property(str, lambda self: self._source, notify=changed)
    platform = Property(str, lambda self: self._platform, notify=changed)
    achievementsTotal = Property(int, lambda self: self._achievementsTotal, notify=changed)
    achievementsNoted = Property(bool, lambda self: self._achievementsNoted, notify=changed)
    achievementsUnlocked = Property(int, lambda self: self._achievementsUnlocked, notify=changed)
    runner = Property(str, lambda self: self._runner, notify=changed)
    runnerName = Property(str, lambda self: self._runnerName, notify=changed)
    tags = Property(list, lambda self: list(self._tags), notify=changed)
    assets = Property(QObject, lambda self: self._assets, constant=True)
    collections = Property(QObject, lambda self: self._collections, notify=changed)
    extra = Property(dict, lambda self: dict(self._extra), notify=changed)
    # The core's `version`: the installed one, then how it stands against upstream's newest.
    version = Property(dict, lambda self: dict(self._version), notify=changed)
    installedVersion = Property(str, lambda self: str(self._version.get("installed") or ""), notify=changed)
    updateState = Property(str, _update_state, notify=changed)
    # `update` while its store applies one, else empty: the game page's update action.
    updateAction = Property(str, _update_action, notify=changed)
    updateMark = Property(str, _update_mark, notify=changed)
    # A store install under way (an `ArrivingGame`); -1 while the size is not known. A subclass cannot redefine a Property, so both live here.
    installing = Property(bool, lambda self: self._installing, constant=True)
    progress = Property(float, lambda self: self._progress, notify=progressChanged)


class ArrivingGame(Game):
    """A store install under way, shown on HOME before its library entry exists."""

    def __init__(self, source_id, title, image, parent=None):
        super().__init__({"id": f"arriving:{source_id}", "title": title, "media": {"square": image}}, None, parent)
        self._installing = True
        self._collections = ObjectListModel([], self)

    def setProgress(self, done, total):
        value = float(done) / float(total) if total > 0 else -1.0
        if value == self._progress:
            return
        self._progress = value
        self.progressChanged.emit()


class ObjectListModel(QAbstractListModel):
    countChanged = Signal()

    def __init__(self, objects=None, parent=None, roles=("name",)):
        super().__init__(parent)
        self._objects = list(objects or [])
        self._roles = {MODEL_DATA_ROLE: b"modelData", **{MODEL_DATA_ROLE + 1 + i: r.encode() for i, r in enumerate(roles)}}
        for signal in (self.rowsInserted, self.rowsRemoved, self.modelReset):
            signal.connect(self.countChanged)

    def objects(self):
        return self._objects

    def setObjects(self, objects):
        self.beginResetModel()
        self._objects = list(objects)
        self.endResetModel()

    def rowCount(self, parent=QModelIndex()):  # noqa: B008
        return 0 if parent.isValid() else len(self._objects)

    def data(self, index, role=Qt.ItemDataRole.DisplayRole):
        if not index.isValid() or not (0 <= index.row() < len(self._objects)):
            return None
        obj = self._objects[index.row()]
        if role == MODEL_DATA_ROLE:
            return obj
        name = self._roles.get(role)
        return obj.property(name.decode()) if name else None

    def roleNames(self):
        return dict(self._roles)

    @Slot(int, result=QVARIANT)
    def get(self, row):
        return self._objects[row] if 0 <= row < len(self._objects) else None

    count = Property(int, lambda self: len(self._objects), notify=countChanged)


class Collection(QObject):
    def __init__(self, ident, name, games, parent=None):
        super().__init__(parent)
        self._id = ident
        self._name = name
        self._games = games

    id = Property(str, lambda self: self._id, constant=True)
    name = Property(str, lambda self: self._name, constant=True)
    shortName = Property(str, lambda self: self._id, constant=True)
    games = Property(QObject, lambda self: self._games, constant=True)


class GameListModel(ObjectListModel):
    def __init__(self, parent=None):
        super().__init__(parent=parent, roles=GAME_ROLES)
        self._rows = {}
        self._ids = {}
        self._held = False

    def games(self):
        return self._objects

    # `setGames` ends it: its reset tells every view at once what each game's change would have told one by one.
    def hold(self):
        self._held = True

    def setGames(self, games):
        for game in self._objects:
            with contextlib.suppress(RuntimeError, TypeError):
                game.changed.disconnect(self._on_game_changed)
        self._held = False
        self._rows = {id(g): row for row, g in enumerate(games)}
        self._ids = {g.id: g for g in games}
        self.setObjects(games)
        for game in self._objects:
            game.changed.connect(self._on_game_changed)

    def _on_game_changed(self):
        row = -1 if self._held else self.rowOf(self.sender())
        if row >= 0:
            index = self.index(row, 0)
            self.dataChanged.emit(index, index)

    def rowOf(self, game):
        return self._rows.get(id(game), -1)

    @Slot(str, result=QVARIANT)
    def byId(self, ident):
        return self._ids.get(ident)


_LAYOUT_HINTED = ("QList<QPersistentModelIndex>", "QAbstractItemModel::LayoutChangeHint")


def _same(a, b):
    return len(a) == len(b) and all(map(operator.is_, a, b))


class GameProxy(QAbstractListModel):
    """A source's games filtered and sorted. Python sorts them in one go: a QSortFilterProxyModel calls back for each comparison, 0.3 s on 1,000 games."""

    countChanged = Signal()
    sourceModelChanged = Signal()
    sortRoleNameChanged = Signal()
    descendingChanged = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._source: Any = None
        self._sort_name = ""
        self._descending = False
        self._roles = {MODEL_DATA_ROLE: b"modelData", **{MODEL_DATA_ROLE + 1 + i: r.encode() for i, r in enumerate(GAME_ROLES)}}
        # None until something reads the rows: nothing was shown, so no change has to be told.
        self._games: Any = None
        self._keys: dict[int, Any] = {}
        self._rows = {}
        for signal in (self.rowsInserted, self.rowsRemoved, self.modelReset, self.layoutChanged):
            signal.connect(self.countChanged)

    def setSourceModel(self, model):
        if model is self._source:
            return
        if self._source is not None:
            for signal, slot in self._followed(self._source):
                with contextlib.suppress(RuntimeError, TypeError):
                    signal.disconnect(slot)
        self._source = model
        if model is not None:
            for signal, slot in self._followed(model):
                signal.connect(slot)
        self._reset()
        self.sourceModelChanged.emit()

    def _followed(self, model):
        return (
            (model.modelReset, self._reset),
            (model.rowsInserted, self._sync),
            (model.rowsRemoved, self._sync),
            (model.layoutChanged, self._sync),
            (model.dataChanged, self._source_changed),
        )

    def games(self) -> Any:
        if self._games is None:
            self._place(self._sorted())
        return self._games

    def _place(self, games):
        self._games = games
        self._rows = {id(g): row for row, g in enumerate(games)}

    def _sorted(self):
        source = self._source.games() if self._source is not None else []
        self._keys = {id(g): self._rank(g) for g in source}
        games = [g for g in source if self._keys[id(g)] is not None]
        if self._sort_name:
            # Ties read A to Z whichever way the key runs.
            games.sort(key=lambda g: self._keys[id(g)][1])
            games.sort(key=lambda g: self._keys[id(g)][0], reverse=self._descending)
        return games

    def _rank(self, game):
        if not self.acceptsGame(game):
            return None
        return (self.sortKey(game), game.sortTitle.casefold()) if self._sort_name else ()

    def _reset(self):
        self.beginResetModel()
        self._games = None
        self.endResetModel()

    # Another order: every view takes it as a new list.
    def _resort(self):
        if self._games is None or _same(games := self._sorted(), self._games):
            return
        if {id(g) for g in games} == set(self._rows):
            self._layout(games)
        else:
            self._sync()

    def _layout(self, games, hint=QAbstractItemModel.LayoutChangeHint.NoLayoutChangeHint):
        about, done = cast("Any", self.layoutAboutToBeChanged), cast("Any", self.layoutChanged)
        about[_LAYOUT_HINTED].emit([], hint)
        old = self.persistentIndexList()
        kept = [self._games[index.row()] for index in old]
        self._place(games)
        self.changePersistentIndexList(old, [self.index(self._rows.get(id(g), -1), 0) for g in kept])
        done[_LAYOUT_HINTED].emit([], hint)

    # The games that came or went are told as such, so a view keeps the delegates of the others.
    def _sync(self, *_):
        if self._games is None:
            return
        games = self._sorted()
        if _same(games, self._games):
            return
        wanted = {id(g) for g in games}
        for gone, run in itertools.groupby(reversed(list(enumerate(self._games))), lambda row: id(row[1]) not in wanted):
            if gone:
                rows = [row for row, _ in run]
                self.beginRemoveRows(QModelIndex(), rows[-1], rows[0])
                self._place(self._games[: rows[-1]] + self._games[rows[0] + 1 :])
                self.endRemoveRows()
        shown = set(self._rows)
        kept = [g for g in games if id(g) in shown]
        if not _same(kept, self._games):
            self._layout(kept, QAbstractItemModel.LayoutChangeHint.VerticalSortHint)
        for new, run in itertools.groupby(enumerate(games), lambda row: id(row[1]) not in shown):
            if new:
                rows = [row for row, _ in run]
                self.beginInsertRows(QModelIndex(), rows[0], rows[-1])
                self._place(self._games[: rows[0]] + games[rows[0] : rows[-1] + 1] + self._games[rows[0] :])
                self.endInsertRows()

    def _source_changed(self, top_left, bottom_right, *_):
        if self._games is None:
            return
        changed = self._source.games()[top_left.row() : bottom_right.row() + 1]
        if any(self._rank(g) != self._keys.get(id(g)) for g in changed):
            self._sync()
        for game in changed:
            if (row := self._rows.get(id(game), -1)) >= 0:
                self.dataChanged.emit(self.index(row, 0), self.index(row, 0))

    def _set_sort_name(self, name):
        if name == self._sort_name:
            return
        self._sort_name = name
        self.sortRoleNameChanged.emit()
        self._resort()

    def _set_descending(self, value):
        value = bool(value)
        if value == self._descending:
            return
        self._descending = value
        self.descendingChanged.emit()
        self._resort()

    def sortKey(self, game) -> tuple[Any, ...]:
        value = getattr(game, self._sort_name)
        if isinstance(value, QDateTime):
            return (1, value.toMSecsSinceEpoch())
        if value is None:
            return (0, 0)
        if isinstance(value, str):
            return (1, value.casefold())
        return (1, value)

    def acceptsGame(self, game):
        return True

    def rowCount(self, parent=QModelIndex()):  # noqa: B008
        return 0 if parent.isValid() else len(self.games())

    def data(self, index, role=Qt.ItemDataRole.DisplayRole):
        if not index.isValid() or (game := self.get(index.row())) is None:
            return None
        if role == MODEL_DATA_ROLE:
            return game
        name = self._roles.get(role)
        return game.property(name.decode()) if name else None

    def roleNames(self):
        return dict(self._roles)

    @Slot(int, result=QVARIANT)
    def get(self, row):
        games = self.games()
        return games[row] if 0 <= row < len(games) else None

    count = Property(int, lambda self: len(self.games()), notify=countChanged)
    sourceModel = Property(QObject, lambda self: self._source, setSourceModel, notify=sourceModelChanged)
    sortRoleName = Property(str, lambda self: self._sort_name, _set_sort_name, notify=sortRoleNameChanged)
    descending = Property(bool, lambda self: self._descending, _set_descending, notify=descendingChanged)


@QmlElement
class SortedGames(GameProxy):
    pass


class RecentOrderGames(GameProxy):
    playingIdChanged = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._sort_name = "recentAt"
        self._descending = True
        self._playing = ""
        # When each game's session ended in this run, in ms: it ranks as played then before the library's last_played says so.
        self._ended = {}

    def _set_playing(self, ident):
        ident = str(ident or "")
        if ident == self._playing:
            return
        ended, self._playing = self._playing, ident
        self.playingIdChanged.emit()
        if ended:
            self._ended[ended] = QDateTime.currentMSecsSinceEpoch()
        # The game that ended stays first, ranked by its end: no new layout, which a view takes as a reset of every delegate.
        if ident or self._sort_name != "recentAt" or not self._descending:
            self._resort()
        else:
            self._sync()

    def isRecent(self, game):
        return game.playCount > 0 or game.addedAt is not None or game.id == self._playing or game.id in self._ended

    def sortKey(self, game):
        key = super().sortKey(game)
        if (ended := self._ended.get(game.id)) is not None:
            key = max(key, (1, ended))
        return (2 if game.id == self._playing else 0, *key)

    playingId = Property(str, lambda self: self._playing, _set_playing, notify=playingIdChanged)


@QmlElement
class RecentGames(RecentOrderGames):
    def acceptsGame(self, game):
        return self.isRecent(game)


@QmlElement
class HomeRowGames(RecentOrderGames):
    """The Home row: the games played or added lately, newest first (the running one leading), then the newest releases, A to Z within a year, up to `limit`."""

    limitChanged = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._limit = 12

    def _set_limit(self, value):
        value = int(value)
        if value == self._limit:
            return
        self._limit = value
        self.limitChanged.emit()
        self._sync()

    def sortKey(self, game):
        if not self.isRecent(game):
            return (0, 0, game.releaseYear)
        return super().sortKey(game)

    def _sorted(self):
        return super()._sorted()[: max(self._limit, 0)]

    limit = Property(int, lambda self: self._limit, _set_limit, notify=limitChanged)


@QmlElement
class RecentFirstGames(RecentOrderGames):
    pass


@QmlElement
class SearchGames(GameProxy):
    queryChanged = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._query = ""
        self._sort_name = "lastPlayed"
        self._descending = True

    def _set_query(self, value):
        value = str(value)
        if value == self._query:
            return
        self._query = value
        self.queryChanged.emit()
        if self._games is not None and not _same(self._sorted(), self._games):
            self._reset()

    def acceptsGame(self, game):
        return self._query.casefold() in game.title.casefold()

    query = Property(str, lambda self: self._query, _set_query, notify=queryChanged)


LIBRARY_SORTS = [("lastPlayed", True), ("sortTitle", False), ("playTime", True), ("releaseYear", True)]


@QmlElement
class LibraryGames(GameProxy):
    sortModeChanged = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._mode = 0
        self._sort_name, self._descending = LIBRARY_SORTS[0]

    def _set_mode(self, mode):
        mode = int(mode) % len(LIBRARY_SORTS)
        if mode == self._mode:
            return
        self._mode = mode
        self._sort_name, self._descending = LIBRARY_SORTS[mode]
        self.sortModeChanged.emit()
        self._resort()

    sortMode = Property(int, lambda self: self._mode, _set_mode, notify=sortModeChanged)


def collection_key(game):
    return game.platform or game.source


class CollectionGames(GameProxy):
    def __init__(self, key, parent=None):
        super().__init__(parent)
        self._key = key
        self._sort_name = "sortTitle"

    def acceptsGame(self, game):
        return collection_key(game) == self._key


@QmlElement
class HeadedGames(QAbstractListModel):
    """`source`'s rows with `head` (an arriving install) as the first one while there is one."""

    countChanged = Signal()
    sourceChanged = Signal()
    headChanged = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self._source = None
        self._head = None
        self._roles = {MODEL_DATA_ROLE: b"modelData", **{MODEL_DATA_ROLE + 1 + i: r.encode() for i, r in enumerate(GAME_ROLES)}}
        self._kept = []
        self._open = 0
        self._deferred = None
        for signal in (self.rowsInserted, self.rowsRemoved, self.modelReset, self.layoutChanged):
            signal.connect(self.countChanged)

    @property
    def _offset(self):
        return 1 if self._head is not None else 0

    # A binding may pick another source from inside the current one's change (its count moved): the swap waits for the change to close.
    def _set_source(self, model):
        if model is self._source:
            return
        if self._open:
            self._deferred = model
            return
        self.beginResetModel()
        if self._source is not None:
            for signal, slot in self._forwarded(self._source):
                signal.disconnect(slot)
        self._source = model
        if model is not None:
            for signal, slot in self._forwarded(model):
                signal.connect(slot)
        self.endResetModel()
        self.sourceChanged.emit()

    # A source nests changes (a sort's layout change inside its reset): depth, not a flag.
    def _begin(self):
        self._open += 1

    def _end(self):
        self._open -= 1
        if not self._open and self._deferred is not None:
            deferred, self._deferred = self._deferred, None
            self._set_source(deferred)

    def _forwarded(self, model):
        return (
            (model.rowsAboutToBeInserted, self._rows_about_to_be_inserted),
            (model.rowsInserted, self._rows_inserted),
            (model.rowsAboutToBeRemoved, self._rows_about_to_be_removed),
            (model.rowsRemoved, self._rows_removed),
            (model.rowsAboutToBeMoved, self._rows_about_to_be_moved),
            (model.rowsMoved, self._rows_moved),
            (model.dataChanged, self._data_changed),
            (model.modelAboutToBeReset, self._about_to_reset),
            (model.modelReset, self._reset),
            (model.layoutAboutToBeChanged, self._layout_about_to_change),
            (model.layoutChanged, self._layout_changed),
        )

    def _rows_about_to_be_inserted(self, parent, first, last):
        self._begin()
        self.beginInsertRows(QModelIndex(), first + self._offset, last + self._offset)

    def _rows_inserted(self, parent, first, last):
        self.endInsertRows()
        self._end()

    def _rows_about_to_be_removed(self, parent, first, last):
        self._begin()
        self.beginRemoveRows(QModelIndex(), first + self._offset, last + self._offset)

    def _rows_removed(self, parent, first, last):
        self.endRemoveRows()
        self._end()

    def _rows_about_to_be_moved(self, parent, first, last, destination, row):
        self._begin()
        o = self._offset
        self.beginMoveRows(QModelIndex(), first + o, last + o, QModelIndex(), row + o)

    def _rows_moved(self, parent, first, last, destination, row):
        self.endMoveRows()
        self._end()

    def _data_changed(self, top_left, bottom_right, roles):
        o = self._offset
        self.dataChanged.emit(self.index(top_left.row() + o, 0), self.index(bottom_right.row() + o, 0), roles)

    def _about_to_reset(self):
        self._begin()
        self.beginResetModel()

    def _reset(self):
        # Picked as the source between its two reset signals: its begin reached no one.
        if not self._open:
            self.beginResetModel()
            self.endResetModel()
            return
        self.endResetModel()
        self._end()

    # A source reorder: the view's persistent rows follow the games they pointed at.
    def _layout_about_to_change(self, parents=None, hint=None):
        self._begin()
        self.layoutAboutToBeChanged.emit()
        o = self._offset
        source = self._source
        if source is None:
            return
        self._kept = [(i, QPersistentModelIndex(source.index(i.row() - o, 0)) if i.row() >= o else None) for i in self.persistentIndexList()]

    def _layout_changed(self, parents=None, hint=None):
        o = self._offset
        old, new = [], []
        for index, source in self._kept:
            old.append(index)
            new.append(self.index(source.row() + o, 0) if source is not None and source.isValid() else (index if source is None else QModelIndex()))
        self._kept = []
        self.changePersistentIndexList(old, new)
        self.layoutChanged.emit()
        self._end()

    def _set_head(self, game):
        if game is self._head:
            return
        if self._head is not None:
            with contextlib.suppress(RuntimeError, TypeError):
                self._head.progressChanged.disconnect(self._head_changed)
        if game is not None and self._head is not None:
            self._head = game
            self._head_changed()
        elif game is not None:
            self.beginInsertRows(QModelIndex(), 0, 0)
            self._head = game
            self.endInsertRows()
        else:
            self.beginRemoveRows(QModelIndex(), 0, 0)
            self._head = None
            self.endRemoveRows()
        if game is not None:
            game.progressChanged.connect(self._head_changed)
        self.headChanged.emit()

    def _head_changed(self):
        self.dataChanged.emit(self.index(0, 0), self.index(0, 0), [])

    def rowCount(self, parent=QModelIndex()):  # noqa: B008
        if parent.isValid():
            return 0
        return self._offset + (self._source.rowCount() if self._source is not None else 0)

    def _object_at(self, row):
        if row < 0:
            return None
        if row < self._offset:
            return self._head
        if self._source is None or row - self._offset >= self._source.rowCount():
            return None
        return self._source.data(self._source.index(row - self._offset, 0), MODEL_DATA_ROLE)

    def data(self, index, role=Qt.ItemDataRole.DisplayRole):
        obj = self._object_at(index.row()) if index.isValid() else None
        if obj is None:
            return None
        if role == MODEL_DATA_ROLE:
            return obj
        name = self._roles.get(role)
        return obj.property(name.decode()) if name else None

    def roleNames(self):
        return dict(self._roles)

    @Slot(int, result=QVARIANT)
    def get(self, row):
        return self._object_at(row)

    count = Property(int, lambda self: self.rowCount(), notify=countChanged)
    source = Property(QObject, lambda self: self._source, _set_source, notify=sourceChanged)
    head = Property(QObject, lambda self: self._head, _set_head, notify=headChanged)


@QmlElement
class GameAnchor(QObject):
    clientChanged = Signal()
    modelChanged = Signal()
    indexChanged = Signal()
    gameChanged = Signal()
    moved = Signal(int)

    def __init__(self, parent=None):
        super().__init__(parent)
        self._client = None
        self._model = None
        self._index = -1
        self._game = None
        self._game_id = ""
        self._settling = False

    def _set_client(self, client):
        if client is self._client:
            return
        if self._client is not None:
            self._client.sessionEnded.disconnect(self._session_ended)
        self._client = client
        if client is not None:
            client.sessionEnded.connect(self._session_ended)
        self.clientChanged.emit()

    def _session_ended(self, session_id, ident, duration, end=""):
        self.hold(ident)

    def _set_model(self, model):
        if model is self._model:
            return
        if self._model is not None:
            self._model.countChanged.disconnect(self._changed)
            self._model.modelReset.disconnect(self._on_reset)
        self._model = model
        if model is not None:
            model.countChanged.connect(self._changed)
            model.modelReset.connect(self._on_reset)
        self.modelChanged.emit()
        self._resolve()

    def _set_index(self, index):
        if index == self._index:
            return
        self._index = index
        self.indexChanged.emit()
        if not self._settling:
            self._refresh()

    def _refresh(self, adopt=True):
        game = self._model.get(self._index) if self._model is not None else None
        if adopt or not self._game_id:
            self._game_id = game.id if game is not None else ""
        if game is not self._game:
            self._game = game
            self.gameChanged.emit()

    @Slot(str)
    def hold(self, ident):
        self._game_id = str(ident or "")
        self._resolve()

    # A reset is another list (a collection switched, the library reloaded): the cursor's row stands.
    def _on_reset(self):
        self._game_id = ""

    def _changed(self):
        # The view adjusts its own index while the rows move; settle once the whole change is in.
        if self._settling:
            return
        self._settling = True
        QTimer.singleShot(0, self, self._resolve)

    def _resolve(self):
        self._settling = False
        model, ident = self._model, self._game_id
        index = next((i for i in range(model.rowCount()) if model.get(i).id == ident), -1) if model is not None and ident else -1
        if index >= 0 and index != self._index:
            self.moved.emit(index)
        self._refresh(adopt=index >= 0)

    client = Property(QObject, lambda self: self._client, _set_client, notify=clientChanged)
    model = Property(QObject, lambda self: self._model, _set_model, notify=modelChanged)
    index = Property(int, lambda self: self._index, _set_index, notify=indexChanged)
    game = Property(QObject, lambda self: self._game, notify=gameChanged)
