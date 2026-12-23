import QtQuick
import "../core"
import "../../core" as Base
import "../sound"
import "../ui"
import "Entries.js" as Entries
import "../../kit/Removal.js" as Removal

FocusScope {
    id: page

    objectName: "mediaGalleryPage"
    property var shell: null
    property var args: ({})
    signal closeRequested
    focus: true

    readonly property var store: api.screens.media
    readonly property var rows: Base.Timeline.rows
    // "" is everything.
    property string kind: ""
    property string filterId: ""
    property bool oldestFirst: false
    // The folder entered, "" for every game's.
    property string groupId: ""
    property bool inRows: false
    property var landing: null

    readonly property var matching: {
        var out = rows.filter(function (r) {
            return (filterId === "" || r.gameId === filterId) && (kind === "" || r.kind === kind);
        });
        return oldestFirst ? out.slice().reverse() : out;
    }
    readonly property var folders: {
        var seen = {}, out = [];
        matching.forEach(function (r) {
            if (!seen[r.gameId]) {
                seen[r.gameId] = {
                    id: r.gameId,
                    title: r.gameTitle,
                    count: 0
                };
                out.push(seen[r.gameId]);
            }
            seen[r.gameId].count++;
        });
        return out;
    }
    readonly property bool single: filterId !== "" || folders.length <= 1
    readonly property bool deep: inRows || single
    readonly property var shown: single || groupId === "" ? matching : matching.filter(function (r) {
        return r.gameId === groupId;
    })
    readonly property var current: deep && items.index >= 0 && items.index < shown.length ? shown[items.index] : null
    readonly property var shots: shown.filter(function (r) {
        return r.kind === "shot";
    })
    readonly property var game: filterId !== "" ? api.allGames.byId(filterId) : null
    readonly property alias viewing: viewer.open
    readonly property bool modal: viewing

    readonly property var hints: {
        if (viewing)
            return viewer.hints;
        var out = [
            {
                glyph: "Y",
                label: "Options"
            },
            {
                glyph: "B",
                label: "Back"
            }
        ];
        var a = !deep ? (folders.length > 0 ? "Open" : "") : current ? verbOf(current) : store.error !== "" ? "Try Again" : "";
        if (a !== "")
            out.push({
                glyph: "A",
                label: a
            });
        return out;
    }

    function verbOf(row) {
        return row.kind === "shot" ? "View" : row.kind === "recording" ? "Play" : "Read";
    }

    function counted(n, k) {
        var words = k === "shot" ? ["picture", "pictures"] : k === "recording" ? ["video", "videos"] : k === "journal" ? ["entry", "entries"] : ["item", "items"];
        return n + " " + words[n === 1 ? 0 : 1];
    }
    function iconOf(k) {
        return k === "shot" ? "camera" : k === "recording" ? "film" : k === "journal" ? "book" : "folder";
    }
    // The versions are read so a row repaints when its thumbnail lands.
    function pictureOf(row) {
        if (row.kind === "recording")
            return (store.imageVersion, store.image(row.session));
        var thumb = row.thumb ? (api.screens.thumbs.version, api.screens.thumbs.url(row.thumb)) : "";
        return thumb !== "" ? thumb : row.url;
    }

    readonly property var folderEntries: {
        var out = [
            {
                key: "",
                icon: iconOf(kind),
                title: kind === "shot" ? "All Pictures" : kind === "recording" ? "All Videos" : kind === "journal" ? "All Entries" : "All Captures",
                desc: counted(matching.length, kind)
            }
        ];
        return out.concat(folders.map(function (f) {
            var g = api.allGames.byId(f.id);
            return {
                key: f.id,
                icon: "folder",
                picture: g ? Entries.picture(g) : "",
                wide: true,
                title: f.title,
                desc: counted(f.count, kind)
            };
        }));
    }

    readonly property bool failed: store.error !== "" && rows.length === 0
    readonly property var itemEntries: {
        if (failed)
            return [
                {
                    key: "retry",
                    icon: "refresh",
                    title: "Try Again",
                    desc: store.error
                }
            ];
        var mixed = !single && groupId === "" || single && filterId === "" && folders.length > 1;
        return shown.map(function (r) {
            var what = r.kind === "shot" ? "Screenshot" : r.kind === "recording" ? r.durationText : "Journal entry";
            var named = mixed || folders.length === 1;
            var title = r.kind === "journal" && r.title !== "" ? r.title : named ? r.gameTitle : r.dateText;
            return {
                key: r.key,
                icon: r.kind === "shot" ? "shot" : r.kind === "recording" ? "clip" : "book",
                // Read by the card that draws it: a thumbnail landing leaves the other thousand entries alone.
                get picture() {
                    return page.pictureOf(r);
                },
                wide: true,
                title: title,
                desc: [title === r.gameTitle ? "" : mixed ? r.gameTitle : "", title === r.dateText ? "" : r.dateText, what].filter(Boolean).join("   ")
            };
        });
    }

    Component.onCompleted: store.load()

    onArgsChanged: {
        if (args.gameId)
            filterId = args.gameId;
        if (typeof args.tab === "string")
            kind = args.tab;
        if (args.path || args.session)
            landing = {
                path: args.path || "",
                session: args.session || ""
            };
        Qt.callLater(land);
    }

    onRowsChanged: Qt.callLater(land)

    Connections {
        target: page.store
        function onLoadingChanged() {
            Qt.callLater(page.land);
        }
    }

    onFoldersChanged: {
        if (groupId !== "" && !folders.some(function (f) {
            return f.id === groupId;
        })) {
            groupId = "";
            inRows = false;
        }
    }

    onDeepChanged: Qt.callLater(focusLevel)

    function focusLevel() {
        if (viewing || (shell && (shell.topPage !== page || shell.menuUp || shell.modal)))
            return;
        (deep ? items : list).forceActiveFocus();
    }

    onActiveFocusChanged: if (activeFocus)
        Qt.callLater(focusLevel)

    function land() {
        if (!landing || store.loading || rows.length === 0)
            return;
        var want = landing;
        var at = matching.findIndex(function (r) {
            return want.path !== "" ? r.kind === "shot" && r.path === want.path : r.kind === "recording" && r.session === want.session;
        });
        landing = null;
        if (at < 0)
            return;
        groupId = "";
        inRows = true;
        items.jumpTo(at);
        open();
    }

    function enter() {
        var entry = list.current;
        if (!entry)
            return;
        Sound.play("ok");
        groupId = entry.key;
        inRows = true;
        items.jumpTo(0);
    }

    function goBack() {
        if (inRows && !single) {
            Sound.play("back");
            inRows = false;
        } else {
            closeRequested();
        }
    }

    // A row read back from the list is another object than the one it was.
    function keyIndex(list, key) {
        return list.findIndex(function (r) {
            return r.key === key;
        });
    }

    function open() {
        var row = current;
        if (!row && store.error !== "") {
            Sound.play("ok");
            store.load();
            return;
        }
        if (!row) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        if (row.kind === "shot")
            viewer.show(keyIndex(shots, row.key));
        else
            shell.push(row.kind === "recording" ? "pages/PlayerPage.qml" : "pages/ArticlePage.qml", {
                gameId: row.gameId,
                session: row.session
            });
    }

    function openJournal(row) {
        if (!row || !(row.hasJournal || row.kind === "journal")) {
            Sound.play("edge");
            return;
        }
        if (viewing)
            viewer.close();
        shell.push("pages/ArticlePage.qml", {
            gameId: row.gameId,
            session: row.session
        });
    }

    // The row as Removal.js reads it: a journal row from the timeline says whether a recording shares its session.
    function removalRow(row) {
        return Object.assign({
            state: "written",
            hasRecording: rows.some(function (r) {
                return r.kind === "recording" && r.gameId === row.gameId && r.session === row.session;
            })
        }, row);
    }

    function remove(row) {
        var done = function () {
            viewer.close();
            store.load();
        };
        if (row.kind === "shot")
            Removal.screenshot(shell, api.screens, row, done);
        else if (row.kind === "recording")
            Removal.recording(shell, api.screens, row, done);
        else
            Removal.entry(shell, api.screens, removalRow(row), done);
    }

    function viewOptions() {
        return [
            {
                label: "Show…",
                act: "show",
                gap: true
            },
            {
                label: oldestFirst ? "Sort by Newest" : "Sort by Oldest",
                act: "sort"
            }
        ];
    }

    function options() {
        var row = current;
        var out = [];
        if (row) {
            out.push({
                label: verbOf(row),
                act: "open"
            });
            if (row.hasJournal && row.kind !== "journal")
                out.push({
                    label: "Journal Entry",
                    act: "journal"
                });
            if (shell.openGame && api.allGames.byId(row.gameId))
                out.push({
                    label: "Go to Game",
                    act: "game"
                });
            out.push({
                label: "Delete " + (row.kind === "shot" ? "Screenshot" : row.kind === "recording" ? "Recording" : "Entry") + "…",
                act: "remove"
            });
        }
        if (filterId !== "")
            out.push({
                label: "All Games",
                act: "all",
                gap: out.length > 0
            });
        else if (row)
            out.push({
                label: "Only " + row.gameTitle,
                act: "only",
                gap: true
            });
        out = out.concat(viewOptions());
        Sound.play("ok");
        shell.showMenu({
            title: row ? row.gameTitle + " · " + row.dateText : "Options",
            items: out
        }, function (i) {
            if (i < 0)
                return;
            var act = out[i].act;
            if (act === "open")
                open();
            else if (act === "journal")
                openJournal(row);
            else if (act === "game")
                shell.openGame(row.gameId);
            else if (act === "remove")
                remove(row);
            else if (act === "all")
                setFilter("");
            else if (act === "only")
                setFilter(row.gameId);
            else if (act === "sort") {
                oldestFirst = !oldestFirst;
                items.jumpTo(0);
            } else
                pickKind();
        });
    }

    function pickKind() {
        var kinds = ["", "shot", "recording", "journal"];
        shell.pick({
            title: "Show",
            choices: ["Everything", "Pictures", "Videos", "Journal Entries"],
            index: kinds.indexOf(kind)
        }, function (i) {
            if (i < 0 || kinds[i] === kind)
                return;
            kind = kinds[i];
            list.jumpTo(0);
            items.jumpTo(0);
        });
    }

    function setFilter(id) {
        filterId = id;
        groupId = "";
        inRows = false;
        list.jumpTo(0);
        items.jumpTo(0);
    }

    Keys.onPressed: function (event) {
        if (!event.isAutoRepeat && api.keys.isCancel(event) && inRows && !single) {
            event.accepted = true;
            goBack();
        }
    }

    Trail {
        visible: !page.viewing
        icon: page.deep && !page.single ? "folder" : page.kind === "" ? "camera" : page.iconOf(page.kind)
        picture: page.game ? Entries.picture(page.game) : ""
    }

    component Level: Item {
        property bool shown: false
        property real away: 0

        width: page.width
        height: page.height
        x: shown ? 0 : away
        opacity: shown ? 1 : 0
        visible: opacity > 0.01

        Behavior on x {
            NumberAnimation {
                duration: Theme.durSlide
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.slide
            }
        }
        Behavior on opacity {
            NumberAnimation {
                duration: Theme.durSlide
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.slide
            }
        }
    }

    Level {
        shown: !page.deep
        away: -Theme.dp(120)

        KeptColumn {
            id: list

            objectName: "galleryFolders"
            width: parent.width
            height: parent.height - Theme.dp(70)
            clip: true
            focus: !page.deep
            list: page.folderEntries
            lit: !page.deep
            menued: lit && page.shell !== null && page.shell.menuUp === true
            onActivated: page.enter()
            onEscapedRight: page.enter()
            onEscapedLeft: page.goBack()
            onOptions: {
                var out = page.viewOptions();
                out[0].gap = false;
                Sound.play("ok");
                page.shell.showMenu({
                    title: "Options",
                    items: out
                }, function (i) {
                    if (i < 0)
                        return;
                    if (out[i].act === "sort")
                        page.oldestFirst = !page.oldestFirst;
                    else
                        page.pickKind();
                });
            }
        }
    }

    Level {
        shown: page.deep
        away: Theme.dp(120)

        KeptColumn {
            id: items

            objectName: "galleryGrid"
            pictureName: "galleryPicture"
            width: parent.width
            height: parent.height - Theme.dp(70)
            clip: true
            focus: page.deep
            list: page.itemEntries
            lit: page.deep
            menued: lit && page.shell !== null && page.shell.menuUp === true
            empty: page.store.loading ? "Loading…" : page.rows.length === 0 ? "Screenshots, recordings and journal entries land here as you play." : page.kind === "shot" ? "There are no pictures." : page.kind === "recording" ? "There are no videos." : "There is nothing here."
            onActivated: page.open()
            onEscapedRight: Sound.play("edge")
            onEscapedLeft: page.goBack()
            onOptions: page.options()
            onInfo: page.openJournal(page.current)
        }
    }

    PictureViewer {
        id: viewer

        objectName: "galleryViewer"
        z: 5
        rows: page.shots
        onClosed: {
            var row = page.shots[index];
            if (row)
                items.jumpTo(page.keyIndex(page.shown, row.key));
            Qt.callLater(page.focusLevel);
        }
        onJournal: page.openJournal(row)
        onRemove: page.remove(row)
    }
}
