import QtQuick
import Universe
import "../core"
import "../sound"
import "../ui"
import "Entries.js" as Entries
import "GameActions.js" as GameActions
import "../../kit/Groups.js" as Groups
import "../../core/Format.js" as Format

FocusScope {
    id: page

    objectName: "libraryPage"
    property var shell: null
    property var args: ({})
    signal closeRequested
    focus: true

    readonly property var sorts: [
        {
            label: "Name",
            role: "sortTitle",
            desc: false
        },
        {
            label: "Last Played",
            role: "lastPlayed",
            desc: true
        },
        {
            label: "Date Added",
            role: "addedAt",
            desc: true
        },
        {
            label: "Play Time",
            role: "playTime",
            desc: true
        },
        {
            label: "Release Date",
            role: "releaseYear",
            desc: true
        }
    ]
    readonly property var groupings: ["Off", "Gamelists", "Platform", "Source", "Genre"]
    property int sortMode: kept("ps3LibrarySort", sorts.length)
    property int grouping: kept("ps3LibraryGroup", groupings.length)
    property string folder: ""
    property string query: ""
    property var games: []
    // The first listing waits its turns: until then the column is not empty, it is on its way.
    property bool listed: false
    readonly property bool resumable: true

    readonly property string playingId: shell ? shell.playingId : ""
    readonly property bool empty: api.allGames.count === 0
    readonly property bool inFolders: grouping > 0 && folder === ""

    readonly property var found: {
        var q = query.trim().toLowerCase();
        return q === "" ? games : games.filter(function (g) {
            return g.title.toLowerCase().indexOf(q) >= 0;
        });
    }

    readonly property var folders: grouping === 0 ? [] : grouping === 1 ? gamelists() : bucketed(grouping === 2 ? platformNames : grouping === 3 ? sourceNames : genreNames)
    readonly property var openedFolder: folders.find(function (f) {
        return f.key === page.folder;
    }) || null

    readonly property var shown: {
        if (empty)
            return [
                {
                    key: "add",
                    icon: "plus",
                    title: "Add a Game",
                    desc: "A game file or a ROM folder on this machine"
                }
            ];
        if (inFolders)
            return folders.map(function (f) {
                return {
                    key: f.key,
                    icon: "folder",
                    title: f.name,
                    desc: Format.plural(f.games.length, "game", "games"),
                    folder: true
                };
            });
        var list = grouping === 0 ? found : openedFolder ? openedFolder.games : [];
        return list.map(function (g) {
            var e = Entries.gameEntry(g, page.playingId);
            if (page.sorts[page.sortMode].role === "releaseYear" && g.releaseYear > 0)
                e.desc = [String(g.releaseYear), e.desc].filter(function (t) {
                    return t !== "";
                }).join("   ");
            return e;
        });
    }

    readonly property var hints: []
    function kept(key, count) {
        var v = Number(api.memory.get(key));
        return v >= 0 && v < count ? Math.floor(v) : 0;
    }

    function platformNames(g) {
        var p = g.platform || g.source;
        return p ? [p === "windows" ? "Windows" : p === "linux" ? "Linux" : p] : [];
    }
    function sourceNames(g) {
        return g.source ? [api.sourceNames[g.source] || g.source.charAt(0).toUpperCase() + g.source.slice(1)] : [];
    }
    function genreNames(g) {
        return g.genreList;
    }

    function bucketed(namesOf) {
        var by = {};
        found.forEach(function (g) {
            namesOf(g).forEach(function (n) {
                (by[n] = by[n] || []).push(g);
            });
        });
        return Object.keys(by).sort(function (a, b) {
            return a.toLowerCase() < b.toLowerCase() ? -1 : 1;
        }).map(function (n) {
            return {
                key: "group:" + n,
                name: n,
                games: by[n]
            };
        });
    }

    function gamelists() {
        return Groups.groups(api.allGames, api.collections).map(function (l) {
            var ids = {};
            l.games.forEach(function (g) {
                ids[g.id] = true;
            });
            return {
                key: l.key,
                name: l.name === "Favourites" ? "Favorites" : l.name,
                games: page.found.filter(function (g) {
                    return ids[g.id] === true;
                })
            };
        }).filter(function (l) {
            return l.games.length > 0;
        });
    }

    function rebuild() {
        var out = [];
        for (var i = 0; i < sorted.count; i++) {
            var g = sorted.get(i);
            if (g)
                out.push(g);
        }
        if (out.length !== games.length || out.some(function (g, i) {
            return g !== games[i];
        }))
            games = out;
        listed = true;
    }

    function refill() {
        var key = column.current ? column.current.key : "";
        column.entries = shown;
        var i = shown.findIndex(function (e) {
            return e.key === key;
        });
        if (i >= 0)
            column.jumpTo(i);
    }

    onShownChanged: refill()
    onFoldersChanged: if (folder !== "" && !openedFolder)
        Qt.callLater(dropFolder)

    function dropFolder() {
        if (folder !== "" && !openedFolder)
            folder = "";
    }

    Component.onCompleted: if (column.entries !== shown)
        refill()

    // Creating the page, sorting 1,000 games and listing them each take a turn: together they miss frames.
    Timer {
        interval: 16
        running: true
        onTriggered: sorted.sourceModel = api.allGames
    }

    function toTop() {
        Qt.callLater(function () {
            column.jumpTo(0);
        });
    }

    readonly property real parentX: Theme.dp(267) - column.anchorX

    function open(key, at) {
        var was = parentColumn.item;
        var inward = key !== "";
        var state = slide.running ? [was.x, was.opacity, was.wording] : inward ? [-Theme.dp(60), 0, 1] : [parentX, 0, 0];
        slide.stop();
        was.entries = column.entries;
        was.restTitles = column.restTitles;
        was.placeAt(column.index);
        was.x = column.x;
        was.opacity = column.opacity;
        was.wording = column.wording;
        folder = key;
        column.placeAt(at());
        column.x = state[0];
        column.opacity = state[1];
        column.wording = state[2];
        slide.inward = inward;
        slide.start();
    }

    function enter(key) {
        open(key, () => 0);
    }

    function leave() {
        var was = folder;
        open("", () => Math.max(0, shown.findIndex(e => e.key === was)));
    }

    function back() {
        Sound.play("back");
        if (folder !== "")
            leave();
        else
            closeRequested();
    }

    function dated(d, none) {
        if (!d || isNaN(d.getTime()) || d.getFullYear() <= 1971)
            return none;
        var days = (Date.now() - d.getTime()) / 86400000;
        return days < 1 ? "Today" : days < 7 ? "This Week" : days < 31 ? "This Month" : String(d.getFullYear());
    }

    function markOf(i) {
        var e = column.entries[i];
        if (!e)
            return "";
        var g = e.gameId ? api.allGames.byId(e.gameId) : null;
        var role = g ? sorts[sortMode].role : "sortTitle";
        if (role === "sortTitle") {
            var c = String(g ? g.sortTitle : e.title).normalize("NFD").charAt(0).toUpperCase();
            return c.toLowerCase() !== c ? c : "#";
        }
        if (role === "releaseYear")
            return g.releaseYear > 0 ? String(g.releaseYear) : "Unknown Year";
        if (role === "playTime") {
            var h = g.playTime / 3600;
            return h <= 0 ? "Not Played" : h < 1 ? "Under 1 h" : h < 10 ? "1 h +" : h < 100 ? "10 h +" : "100 h +";
        }
        return role === "addedAt" ? dated(g.addedAt, "Undated") : dated(g.lastPlayed, "Not Played");
    }

    function jump(d) {
        var here = markOf(column.index);
        var i = column.index;
        if (d > 0) {
            while (i < column.count && markOf(i) === here)
                i++;
        } else {
            if (i > 0 && markOf(i - 1) !== here)
                here = markOf(--i);
            while (i > 0 && markOf(i - 1) === here)
                i--;
        }
        if (i >= column.count || i === column.index) {
            Sound.play("edge");
            return;
        }
        Sound.play("tick");
        column.jumpTo(i);
        flash.text = markOf(i);
        flashing.restart();
    }

    function search() {
        shell.prompt({
            title: "Search by Name",
            value: query,
            max: 40
        }, function (v) {
            if (v === null)
                return;
            page.query = v.trim();
            page.folder = "";
            page.toTop();
        });
    }

    function chooseSort() {
        shell.pick({
            title: "Sort By",
            choices: sorts.map(function (s) {
                return s.label;
            }),
            index: sortMode
        }, function (i) {
            if (i < 0 || i === page.sortMode)
                return;
            page.sortMode = i;
            api.memory.set("ps3LibrarySort", i);
            page.toTop();
        });
    }

    function chooseGrouping() {
        shell.pick({
            title: "Group Content",
            choices: groupings,
            index: grouping
        }, function (i) {
            if (i < 0 || i === page.grouping)
                return;
            page.folder = "";
            page.grouping = i;
            api.memory.set("ps3LibraryGroup", i);
            page.toTop();
        });
    }

    function options(entry) {
        var g = entry && entry.gameId ? api.allGames.byId(entry.gameId) : null;
        var items = empty ? [] : [
            {
                label: "Sort By",
                detail: sorts[sortMode].label,
                act: "sort"
            },
            {
                label: "Group Content",
                detail: groupings[grouping],
                act: "group"
            },
            {
                label: "Search by Name",
                detail: query !== "" ? "“" + query + "”" : "",
                act: "search"
            }
        ];
        if (query !== "")
            items.push({
                label: "Clear Search",
                act: "clear"
            });
        items.push({
            label: "Add a Game",
            act: "add"
        });
        var own = items.length;
        var mine = g && !g.installing ? GameActions.options(g, g.id === playingId) : [];
        if (mine.length > 0) {
            mine[0] = Object.assign({
                gap: true
            }, mine[0]);
            items = items.concat(mine);
        }
        var id = g ? g.id : "";
        shell.showMenu({
            title: g ? g.title : "All Games",
            items: items,
            index: mine.length > 0 ? own : 0
        }, function (i) {
            if (i < 0)
                return;
            var act = items[i].act;
            if (i >= own)
                page.shell.gameOption(act, id);
            else if (act === "sort")
                page.chooseSort();
            else if (act === "group")
                page.chooseGrouping();
            else if (act === "search")
                page.search();
            else if (act === "clear") {
                page.query = "";
                page.toTop();
            } else
                page.shell.push("pages/AddGamePage.qml", {});
        });
    }

    function activate(entry) {
        if (entry.folder) {
            Sound.play("ok");
            enter(entry.key);
            return;
        }
        if (entry.key === "add") {
            Sound.play("ok");
            shell.push("pages/AddGamePage.qml", {});
            return;
        }
        var g = api.allGames.byId(entry.gameId);
        if (!g || g.installing)
            Sound.play("edge");
        else
            shell.launch(g);
    }

    Keys.onPressed: function (event) {
        if (event.isAutoRepeat)
            return;
        if (api.keys.isCancel(event)) {
            if (folder === "" && query === "")
                return;
            event.accepted = true;
            Sound.play("back");
            if (folder !== "")
                leave();
            else {
                query = "";
                toTop();
            }
        } else if (column.count === 0 && (api.keys.isFilters(event) || api.keys.isMenu(event))) {
            event.accepted = true;
            options(null);
        }
    }

    SortedGames {
        id: sorted
        sortRoleName: page.sorts[page.sortMode].role
        descending: page.sorts[page.sortMode].desc
    }

    // Not Qt.callLater, which would list the rows in the same turn as their sort.
    Timer {
        id: relist
        interval: 16
        onTriggered: page.rebuild()
    }

    Connections {
        target: sorted
        function onCountChanged() {
            relist.restart();
        }
        function onRowsMoved() {
            relist.restart();
        }
        function onLayoutChanged() {
            relist.restart();
        }
        function onModelReset() {
            relist.restart();
        }
        function onDataChanged() {
            relist.restart();
        }
    }

    Trail {
        icon: "folder"
        category: "pad"
        siblings: ["cup", "chart"]
        menued: column.menued
    }

    Label {
        x: Theme.dp(96)
        y: Theme.dp(Theme.itemY + 76)
        width: Theme.dp(440)
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        maximumLineCount: 4
        color: Theme.textSecondary
        font.pixelSize: Theme.sp(Theme.fontSmall)
        text: [page.folder !== "" && page.openedFolder ? page.openedFolder.name : "", page.query !== "" ? "“" + page.query + "”" : ""].filter(Boolean).join("\n")
    }

    XColumn {
        id: column

        objectName: "grid"
        width: parent.width
        height: parent.height
        focus: true
        anchorX: Theme.dp(Theme.childX + 40)
        aboveY: Theme.dp(330)
        restTitles: page.inFolders
        menued: page.shell !== null && page.shell.menuUp
        lifted: page.shell !== null && page.shell.iconAway
        empty: page.query !== "" ? "No game matches “" + page.query + "”." : page.listed ? "Nothing here yet." : ""

        onActivated: (i, entry) => page.activate(entry)
        onOptions: (i, entry) => page.options(entry)
        onInfo: (i, entry) => entry && entry.gameId ? page.shell.openInfo(entry.gameId) : Sound.play("edge")
        onEscapedLeft: page.back()
        onEscapedRight: column.current && column.current.folder ? page.activate(column.current) : Sound.play("edge")
        onLetterRequested: direction => page.jump(direction)
    }

    // The level left behind, for as long as it slides out.
    Loader {
        id: parentColumn

        anchors.fill: parent
        active: page.grouping > 0
        sourceComponent: XColumn {
            objectName: "gridLeft"
            enabled: false
            lit: false
            anchorX: column.anchorX
            aboveY: column.aboveY
        }
    }

    ParallelAnimation {
        id: slide

        property bool inward: true
        readonly property Item child: inward ? column : parentColumn.item
        readonly property Item parent: inward ? parentColumn.item : column

        onFinished: parentColumn.item.entries = []

        SequentialAnimation {
            PauseAnimation {
                duration: slide.inward ? Theme.durLag : 0
            }
            ParallelAnimation {
                NumberAnimation {
                    target: slide.child
                    property: "x"
                    to: slide.inward ? 0 : -Theme.dp(60)
                    duration: Theme.durSlide
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Theme.slide
                }
                NumberAnimation {
                    target: slide.child
                    property: "opacity"
                    to: slide.inward ? 1 : 0
                    duration: Theme.durWords
                }
            }
        }
        NumberAnimation {
            target: slide.parent
            property: "x"
            to: slide.inward ? page.parentX : 0
            duration: Theme.durSlide
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.slide
        }
        NumberAnimation {
            target: slide.parent
            property: "opacity"
            to: slide.inward ? 0 : 1
            duration: Theme.durFade
        }
        SequentialAnimation {
            PauseAnimation {
                duration: slide.inward ? 0 : Theme.durLag
            }
            NumberAnimation {
                target: slide.parent
                property: "wording"
                to: slide.inward ? 0 : 1
                duration: Theme.durWords
            }
        }
    }

    Label {
        id: flash

        objectName: "jumpMark"
        x: Theme.dp(96)
        y: Theme.dp(260)
        width: Theme.dp(440)
        horizontalAlignment: Text.AlignHCenter
        opacity: 0
        font.pixelSize: Theme.sp(text.length > 2 ? Theme.fontHead : 110)
    }

    SequentialAnimation {
        id: flashing

        PropertyAction {
            target: flash
            property: "opacity"
            value: 1
        }
        PauseAnimation {
            duration: 700
        }
        NumberAnimation {
            target: flash
            property: "opacity"
            to: 0
            duration: Theme.durFade
        }
    }
}
