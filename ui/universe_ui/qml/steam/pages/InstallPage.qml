import QtQuick
import "../core"
import "../sound"
import "../ui"
import "../../kit" as Kit
import "../../ui" as Base
import "../../core/Format.js" as Format

// Store: what you own and could install, as tiles with a size to download. Manage: the disk, what is
// installing or paused, what is installed — rows with a size and an action.
FocusScope {
    id: page

    objectName: "installPage"
    property var shell: null
    property var args: ({})
    signal closeRequested
    focus: true

    readonly property var sources: api.screens.sources
    // Every read of `sources.rows` copies the whole list out of Python.
    readonly property var listed: sources.rows
    property int tab: 0
    property string zone: "main"
    property int index: 0
    property int rowIndex: 0

    readonly property string sourceName: sources.current ? sources.current.name : (sources.source || "Install")
    readonly property bool loggedIn: sources.current ? sources.current.logged_in === true : false
    readonly property string gamesDir: sources.current && sources.current.games_dir ? sources.current.games_dir : ""
    readonly property bool running: sources.job !== null && sources.job !== undefined && (sources.job.ok === null || sources.job.ok === undefined)

    // Store: not installed (a stopped download among them), or the search's results.
    readonly property var cells: {
        var rows = listed;
        function group(label, idx) {
            return [
                {
                    heading: true,
                    label: label,
                    count: idx.length
                }
            ].concat(idx.map(function (i) {
                return {
                    row: i,
                    game: rows[i]
                };
            }));
        }
        var all = rows.map(function (r, i) {
            return i;
        });
        if (sources.query)
            return group("Results for “" + sources.query + "”", all);
        var owned = all.filter(function (i) {
            return !rows[i].installed;
        });
        return owned.length > 0 ? group("Not installed", owned) : [];
    }
    readonly property var current: index >= 0 && index < cells.length && !cells[index].heading ? cells[index] : null

    // Manage: the jobs first, then the installs.
    readonly property var lines: {
        var rows = listed, out = [], jobs = [], installed = [], running = 0, paused = 0;
        for (var i = 0; i < rows.length; i++) {
            if (rows[i].busy || rows[i].partial) {
                jobs.push(i);
                rows[i].busy ? running++ : paused++;
            } else if (rows[i].installed)
                installed.push(i);
        }
        function group(label, meta, idx) {
            return [
                {
                    heading: true,
                    label: label,
                    meta: meta
                }
            ].concat(idx.map(function (i) {
                return {
                    row: i,
                    game: rows[i]
                };
            }));
        }
        if (jobs.length > 0)
            out = group("Installing", [running > 0 ? running + " running" : "", paused > 0 ? paused + " paused" : ""].filter(Boolean).join(" · "), jobs);
        return out.concat(group("On this PC", Format.plural(installed.length, "game", "games") + (page.onDisk > 0 ? " · " + Format.bytes(page.onDisk) : "") + (sources.folders.length > 0 ? " · in " + sources.folders.join(", ") : ""), installed));
    }
    readonly property var currentLine: rowIndex >= 0 && rowIndex < lines.length && !lines[rowIndex].heading ? lines[rowIndex] : null
    readonly property real onDisk: {
        return listed.reduce(function (sum, r) {
            return sum + (r.installed ? r.disk_size : 0);
        }, 0);
    }
    readonly property string libraryLine: sources.error !== "" ? sourceName + " unreachable · listing from " + (sources.libraryAge || "before") : sources.busy ? "Loading…" : (loggedIn ? "Signed in" : "Not signed in") + (sources.libraryAge ? " · refreshed " + sources.libraryAge : "")

    readonly property var hints: {
        var out = [
            {
                glyph: "Y",
                label: "Refresh"
            }
        ];
        if (running)
            out.push({
                glyph: "X",
                label: "Cancel " + (sources.job.label.indexOf("Updating") === 0 ? "update" : "install")
            });
        out.push({
            glyph: "B",
            label: "Back"
        });
        if (zone === "rail")
            out.push({
                glyph: "A",
                label: "OK"
            });
        else if (tab === 0 && current)
            out.push({
                glyph: "A",
                label: current.game.action
            });
        else if (tab === 1 && currentLine)
            out.push({
                glyph: "A",
                label: "Options"
            });
        return out;
    }

    readonly property int columns: 6
    readonly property real gridX: Theme.dp(300)
    readonly property real gridW: parent ? parent.width - gridX - Theme.dp(Theme.edgeMargin) - Theme.dp(40) : 0
    readonly property real gap: Theme.dp(24)
    readonly property real cellW: (gridW - gap * (columns - 1)) / columns
    readonly property real artH: Math.round(cellW * 1.5)
    // Under the tile, two lines of title and two of status.
    readonly property real cellH: artH + Theme.dp(Theme.ringRoom + 128)
    readonly property real headingH: Math.max(Theme.dp(80) * Math.max(1, Theme.textScale), nameLine.height + Theme.dp(42))
    // Title, state and the download's bar.
    readonly property real lineH: Math.max(Theme.dp(123), nameLine.height + stateLine.height + Theme.dp(54))
    readonly property real room: Theme.dp(Theme.ringRoom)
    readonly property real contentY: header.height + tabs.height + Theme.dp(10)

    readonly property var layout: {
        var out = [], y = 0, col = 0;
        for (var i = 0; i < cells.length; i++) {
            if (cells[i].heading) {
                if (col > 0) {
                    y += cellH + gap;
                    col = 0;
                }
                out.push({
                    x: 0,
                    y: y,
                    w: gridW,
                    h: headingH
                });
                y += headingH;
                continue;
            }
            out.push({
                x: col * (cellW + gap),
                y: y,
                w: cellW,
                h: cellH
            });
            col++;
            if (col === columns) {
                col = 0;
                y += cellH + gap;
            }
        }
        return {
            cells: out,
            height: col > 0 ? y + cellH : y
        };
    }

    function lineY(i) {
        var y = 0;
        for (var k = 0; k < i; k++)
            y += lines[k].heading ? headingH : lineH;
        return y;
    }
    readonly property real linesHeight: lineY(lines.length)

    Label {
        id: nameLine
        visible: false
        text: " "
    }
    Label {
        id: stateLine
        visible: false
        text: " "
        font.pixelSize: Theme.sp(Theme.fontTiny)
    }

    Component.onCompleted: sources.load()

    // Opened onto Manage from HOME's arriving tile.
    onArgsChanged: if (args.tab)
        tabs.index = page.tab = args.tab

    function firstGame() {
        return cells.map(function (c) {
            return !c.heading;
        }).indexOf(true);
    }

    function firstLine() {
        return lines.map(function (c) {
            return !c.heading;
        }).indexOf(true);
    }

    onCellsChanged: {
        if (!current)
            index = Math.max(0, firstGame());
    }
    onLinesChanged: {
        if (!currentLine)
            rowIndex = Math.max(0, firstLine());
    }
    onIndexChanged: {
        view.scrollToCurrent();
        if (current)
            sources.peek(current.row);
    }
    onRowIndexChanged: list.scrollToCurrent()

    function point(i) {
        index = i;
        focusMain();
    }

    function pointLine(i) {
        rowIndex = i;
        focusMain();
    }

    function focusMain() {
        zone = "main";
        (tab === 0 ? grid : manage).forceActiveFocus();
    }

    function move(dx, dy) {
        if (!current) {
            index = Math.max(0, firstGame());
            return;
        }
        var here = layout.cells[index];
        var best = -1, bestD = 1e9;
        if (dx !== 0) {
            var n = index + dx;
            best = n >= 0 && n < cells.length && !cells[n].heading ? n : -1;
        } else {
            for (var i = 0; i < cells.length; i++) {
                var c = layout.cells[i];
                if (cells[i].heading || i === index || dy > 0 && c.y <= here.y || dy < 0 && c.y >= here.y)
                    continue;
                var d = Math.abs(c.y - here.y) * 10 + Math.abs(c.x - here.x) / cellW;
                if (d < bestD) {
                    bestD = d;
                    best = i;
                }
            }
        }
        if (best < 0) {
            if (dx < 0)
                toRail();
            else
                Sound.play("edge");
            return;
        }
        Sound.play("tick");
        index = best;
    }

    function stepLine(d) {
        var stops = lines.map(function (l, i) {
            return i;
        }).filter(function (i) {
            return !lines[i].heading;
        });
        var pos = stops.indexOf(rowIndex) + d;
        if (pos < 0 || pos >= stops.length) {
            Sound.play("edge");
            return;
        }
        Sound.play("tick");
        rowIndex = stops[pos];
    }

    function toRail() {
        zone = "rail";
        rail.forceActiveFocus();
        Sound.play("tick");
    }

    function askInstall(g, row) {
        var parts = [];
        if (g.download_size > 0)
            parts.push(Format.bytes(g.download_size) + " to download");
        if (g.disk_size > 0)
            parts.push(Format.bytes(g.disk_size) + " on disk");
        var free = sources.freeSpace > 0 ? Format.bytes(sources.freeSpace) + " free" + (gamesDir ? " in " + gamesDir : "") : gamesDir ? "Into " + gamesDir : "";
        shell.dialogAsk({
            message: "Install " + g.title + "?",
            detail: [parts.length > 0 ? parts.join(" · ") : "Size not known yet", free].filter(Boolean).join("\n"),
            buttons: ["Not now", "Install"]
        }, function (k) {
            if (k === 1)
                Sound.play(sources.install(row) !== "" ? "ok" : "edge");
        });
    }

    function cancel() {
        if (!running) {
            Sound.play("edge");
            return;
        }
        sources.cancel() ? Sound.play("back") : Sound.play("edge");
    }

    function activate(g, row) {
        if (running && g.busy) {
            page.cancel();
            return;
        }
        if (!g.installed && !g.partial) {
            askInstall(g, row);
            return;
        }
        var items = [];
        var inLibrary = g.installed && g.game_id && !!api.allGames.byId(g.game_id);
        if (g.partial) {
            items.push({
                label: "Resume",
                act: "resume"
            });
            if (!g.game_id)
                items.push({
                    label: "Delete Download…",
                    act: "trash"
                });
        } else if (g.pending)
            items.push({
                label: "Update",
                act: "update"
            });
        if (g.installed && !g.game_id)
            items.push({
                label: "Add to Library",
                act: "adopt"
            }, {
                label: "Delete Files…",
                act: "trash"
            });
        if (inLibrary)
            items.push({
                label: "Start",
                act: "start"
            }, {
                label: "Game Info",
                act: "info"
            }, {
                label: "Game Settings",
                act: "settings"
            });
        if (g.installed && g.game_id && !api.universe.isPlaying(g.game_id))
            items.push({
                label: "Uninstall…",
                act: "uninstall"
            });
        if (g.installed && g.game_id)
            items.push({
                label: "Remove from library…",
                act: "remove"
            });
        if (items.length === 0) {
            Sound.play("edge");
            return;
        }
        var title = g.title, gameId = g.game_id;
        shell.menu(title, items, function (a) {
            if (a === "resume" || a === "update") {
                Sound.play(sources.install(row) !== "" ? "ok" : "edge");
            } else if (a === "adopt") {
                Sound.play(sources.adopt(row) !== "" ? "ok" : "edge");
            } else if (a === "start") {
                shell.launch(api.allGames.byId(gameId));
            } else if (a === "info") {
                Sound.play("ok");
                shell.push("pages/GamePage.qml", {
                    gameId: gameId,
                    tab: "info"
                });
            } else if (a === "settings") {
                Sound.play("ok");
                shell.push("pages/GameSettingsPage.qml", {
                    gameId: gameId
                });
            } else if (a === "uninstall") {
                var via = api.universe.uninstallVia(gameId);
                shell.dialogAsk({
                    message: "Uninstall " + title + "?",
                    detail: (via ? via + " removes the files" : "The install folder goes to the trash") + "; the hours and the journal stay.",
                    buttons: ["Cancel", "Uninstall"],
                    danger: 1
                }, function (k) {
                    if (k === 1)
                        sources.uninstall(gameId);
                });
            } else if (a === "trash" && g.partial) {
                shell.dialogAsk({
                    message: "Delete " + title + "'s download?",
                    detail: sources.discardVia ? sources.discardVia + " removes it." : "What came down goes to the trash.",
                    buttons: ["Cancel", "Delete"],
                    danger: 1,
                    index: 0
                }, function (k) {
                    if (k === 1)
                        sources.trash(g.id);
                });
            } else if (a === "trash") {
                shell.dialogAsk({
                    message: "Delete " + title + "'s files?",
                    detail: (sources.uninstalls ? sourceName + " uninstalls it" : g.dir + " goes to the trash") + ". No game in your library uses it.",
                    buttons: ["Cancel", "Delete"],
                    danger: 1,
                    index: 0
                }, function (k) {
                    if (k === 1)
                        sources.trash(g.id);
                });
            } else if (a === "remove") {
                shell.dialogAsk({
                    message: "Remove " + title + " from the library?",
                    detail: "The entry is archived; the files are left where they are.",
                    buttons: ["Cancel", "Remove"],
                    danger: 1
                }, function (k) {
                    if (k === 1)
                        sources.remove(gameId);
                });
            }
        });
    }

    function railAction(id) {
        if (id === "search") {
            shell.prompt({
                title: "Search " + sourceName,
                value: sources.query
            }, function (q) {
                if (q === null)
                    return;
                sources.search(q);
                if (tab !== 0)
                    tabs.step(-1);
                focusMain();
            });
        } else if (id === "store") {
            shell.menu("Store", sources.stores.map(function (s) {
                return {
                    label: s.name,
                    act: s.id
                };
            }), function (store) {
                sources.pick(store);
                focusMain();
            });
        } else if (id === "signin") {
            shell.push("pages/FormPage.qml", {
                source: sources.source
            });
        } else if (id === "clear") {
            sources.search("");
        }
    }

    Connections {
        target: page.sources
        function onMessage(text) {
            page.shell.showToast(text);
        }
    }

    Keys.onPressed: function (event) {
        if (event.isAutoRepeat)
            return;
        if (api.keys.isFilters(event)) {
            event.accepted = true;
            Sound.play("ok");
            sources.refresh();
        } else if (api.keys.isDetails(event)) {
            event.accepted = true;
            page.cancel();
        } else if (api.keys.isPrevPage(event)) {
            event.accepted = true;
            tabs.step(-1);
        } else if (api.keys.isNextPage(event)) {
            event.accepted = true;
            tabs.step(1);
        } else if (api.keys.isCancel(event) && sources.query !== "") {
            event.accepted = true;
            Sound.play("back");
            sources.search("");
        }
    }

    PageHeader {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        icon: "shop"
        iconColor: Theme.barOrange
        title: page.sourceName
        trailing: page.libraryLine
    }

    Tabs {
        id: tabs
        anchors.top: header.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        names: ["Store", "Manage"]
        onChanged: function (i) {
            page.tab = i;
            page.focusMain();
        }
    }

    Rail {
        id: rail

        x: Theme.dp(38)
        y: page.contentY + Theme.dp(20)
        height: parent.height - y - Theme.dp(Theme.hintBarHeight)
        focus: page.zone === "rail"
        items: {
            var out = [
                {
                    id: "search",
                    icon: "search",
                    label: "Search"
                }
            ];
            if (page.sources.stores.length > 1)
                out.unshift({
                    id: "store",
                    icon: "shop",
                    label: page.sourceName
                });
            if (page.sources.query !== "")
                out.push({
                    id: "clear",
                    icon: "filter",
                    label: "Clear the search"
                });
            out.push({
                id: "signin",
                icon: "key",
                label: page.loggedIn ? "Signed in" : "Sign in"
            });
            return out;
        }

        onActivated: function (id) {
            page.railAction(id);
        }
        onEscapedRight: page.focusMain()
        onPointed: page.zone = "rail"
    }

    JobLine {
        id: jobLine
        x: page.gridX
        y: page.contentY
        width: page.gridW
        job: page.sources.job
    }

    TabSlide {
        id: tabSlide
        tab: page.tab
    }

    // Store
    FocusScope {
        id: grid

        x: page.gridX
        y: page.contentY + jobLine.height
        width: page.gridW
        height: parent.height - y - Theme.dp(Theme.hintBarHeight) - Theme.dp(10)
        focus: page.zone === "main" && page.tab === 0
        visible: page.tab === 0 || tabSlide.shown === 0
        opacity: tabSlide.shown === 0 ? tabSlide.fade : 0
        transform: Translate {
            x: tabSlide.shift * page.width
        }

        Keys.onLeftPressed: page.move(-1, 0)
        Keys.onRightPressed: page.move(1, 0)
        Keys.onUpPressed: page.move(0, -1)
        Keys.onDownPressed: page.move(0, 1)
        Keys.onPressed: function (event) {
            if (event.isAutoRepeat)
                return;
            if (api.keys.isAccept(event)) {
                event.accepted = true;
                page.current ? page.activate(page.current.game, page.current.row) : Sound.play("edge");
            }
        }

        Label {
            anchors.centerIn: parent
            visible: page.cells.length === 0
            text: page.sources.busy ? "Loading…" : !page.loggedIn ? "Sign in to see your games." : page.listed.length > 0 ? "Everything you own is installed." : "Nothing here yet."
            color: Theme.textMuted
        }

        Flickable {
            id: view

            objectName: "installGrid"

            anchors.fill: parent
            anchors.margins: -page.room
            contentWidth: width
            contentHeight: page.layout.height + page.room * 2 + Theme.dp(40)
            interactive: false
            clip: true

            function scrollToCurrent() {
                if (height <= 0 || page.index < 0 || page.index >= page.layout.cells.length)
                    return;
                var c = page.layout.cells[page.index];
                var top = c.y, bottom = c.y + c.h + page.room * 2;
                if (page.index > 0 && page.cells[page.index - 1].heading)
                    top -= page.headingH;
                Theme.reveal(view, top, bottom, height);
            }

            Behavior on contentY {
                id: storeEase
                Ease {}
            }

            Repeater {
                model: page.cells

                Loader {
                    id: cell

                    objectName: heading ? "" : "installTile"
                    readonly property int at: index

                    readonly property var row: modelData
                    readonly property var spot: page.layout.cells[index] || ({
                            x: 0,
                            y: 0,
                            w: 0,
                            h: 0
                        })
                    readonly property bool heading: row.heading === true
                    readonly property var entry: heading ? null : row.game
                    readonly property var libraryGame: entry && entry.game_id ? api.allGames.byId(entry.game_id) : null
                    readonly property bool focused: grid.activeFocus && index === page.index

                    x: page.room + spot.x
                    y: page.room + spot.y
                    width: spot.w
                    height: spot.h
                    z: focused ? 2 : 1
                    active: spot.y + spot.h > view.contentY - page.cellH && spot.y < view.contentY + view.height + page.cellH
                    sourceComponent: heading ? headingCell : gameCell

                    Kit.Touch {
                        visible: !cell.heading
                        current: cell.focused
                        onPicked: page.point(index)
                    }
                }
            }

            Component {
                id: headingCell

                Item {
                    readonly property Item cell: parent

                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.verticalCenterOffset: Theme.dp(-8)
                        text: cell.row.label
                    }

                    Label {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.verticalCenterOffset: Theme.dp(-8)
                        text: Format.plural(cell.row.count, "game", "games")
                        color: Theme.textSecondary
                        font.pixelSize: Theme.sp(Theme.fontSmall)
                    }

                    Hairline {
                        anchors.bottomMargin: Theme.dp(12)
                        color: Theme.hairline
                    }
                }
            }

            Component {
                id: gameCell

                Item {
                    readonly property Item cell: parent
                    readonly property var g: cell.entry
                    readonly property bool inProgress: g !== null && (g.busy || g.partial)
                    readonly property real fraction: !g ? 0 : g.busy && page.running && page.sources.job.game === g.id && page.sources.job.total > 0 ? page.sources.job.done / page.sources.job.total : g.disk_size > 0 ? g.partial_bytes / g.disk_size : 0

                    Tile {
                        id: art
                        width: page.cellW
                        height: page.artH
                        game: cell.libraryGame
                        focused: cell.focused
                        cornerRadius: Theme.dp(6)
                    }

                    Image {
                        id: storeImage
                        anchors.fill: art
                        z: 3
                        visible: cell.libraryGame === null && status === Image.Ready
                        source: cell.libraryGame === null && g ? g.image : ""
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        sourceSize.width: 400
                    }

                    Label {
                        anchors.centerIn: art
                        z: 3
                        width: art.width - Theme.dp(30)
                        visible: cell.libraryGame === null && !(g && g.image && storeImage.status === Image.Ready)
                        text: g ? g.title : ""
                        color: Theme.textSecondary
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        maximumLineCount: 3
                        elide: Text.ElideRight
                        font.pixelSize: Theme.sp(Theme.fontSmall)
                    }

                    // A download under way or paused: its state painted over the tile's foot.
                    Rectangle {
                        anchors.left: art.left
                        anchors.right: art.right
                        anchors.bottom: art.bottom
                        z: 4
                        height: Theme.dp(64)
                        visible: inProgress
                        color: Theme.stageBand

                        Label {
                            x: Theme.dp(14)
                            y: Theme.dp(8)
                            width: parent.width - Theme.dp(28)
                            text: !g ? "" : g.busy ? g.status : "Paused"
                            color: Theme.onArt
                            elide: Text.ElideRight
                            font.pixelSize: Theme.sp(20)
                        }

                        Rectangle {
                            x: Theme.dp(14)
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: Theme.dp(12)
                            width: parent.width - Theme.dp(28)
                            height: Theme.dp(6)
                            radius: height / 2
                            color: Theme.stageTrack

                            Rectangle {
                                width: parent.width * Math.min(1, fraction)
                                height: parent.height
                                radius: height / 2
                                color: Theme.onArt

                                Behavior on width {
                                    Ease {
                                        duration: Theme.durQuick
                                    }
                                }
                            }
                        }
                    }

                    Column {
                        anchors.top: art.bottom
                        anchors.topMargin: Theme.dp(Theme.ringRoom + 6)
                        width: art.width
                        spacing: Theme.dp(2)

                        Label {
                            width: parent.width
                            text: g ? g.title : ""
                            color: cell.focused ? Theme.accent : Theme.text
                            wrapMode: Text.WordWrap
                            maximumLineCount: 2
                            lineHeight: 1.2
                            elide: Text.ElideRight
                            font.pixelSize: Theme.sp(Theme.fontSmall)
                        }

                        Label {
                            width: parent.width
                            text: !g ? "" : inProgress ? g.status : g.sizeText ? g.sizeText + " to download" : g.status
                            color: g && (g.pending || g.busy) ? Theme.accent : Theme.textSecondary
                            wrapMode: Text.WordWrap
                            maximumLineCount: 2
                            lineHeight: 1.2
                            elide: Text.ElideRight
                            font.pixelSize: Theme.sp(Theme.fontTiny)
                        }
                    }
                }
            }
        }

        Kit.Swipe {
            flickable: view
            ease: storeEase
        }

        Base.WheelKeys {
            enabled: page.activeFocus
            onTurned: page.focusMain()
        }

        Scrollbar {
            anchors.right: parent.right
            anchors.rightMargin: -Theme.dp(40)
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            flickable: view
        }
    }

    // Manage
    FocusScope {
        id: manage

        x: page.gridX
        y: page.contentY + jobLine.height
        width: page.gridW
        height: parent.height - y - Theme.dp(Theme.hintBarHeight) - Theme.dp(10)
        focus: page.zone === "main" && page.tab === 1
        visible: page.tab === 1 || tabSlide.shown === 1
        opacity: tabSlide.shown === 1 ? tabSlide.fade : 0
        transform: Translate {
            x: tabSlide.shift * page.width
        }

        Keys.onUpPressed: page.stepLine(-1)
        Keys.onDownPressed: page.stepLine(1)
        Keys.onLeftPressed: page.toRail()
        Keys.onRightPressed: Sound.play("edge")
        Keys.onPressed: function (event) {
            if (event.isAutoRepeat)
                return;
            if (api.keys.isAccept(event)) {
                event.accepted = true;
                page.currentLine ? page.activate(page.currentLine.game, page.currentLine.row) : Sound.play("edge");
            }
        }

        // The install folder: what the installs take, what is left.
        Rectangle {
            id: disk
            width: parent.width
            height: Theme.dp(76)
            radius: Theme.dp(Theme.radiusRow)
            color: Theme.card
            border.width: 1
            border.color: Theme.hairlineSoft
            visible: page.gamesDir !== ""

            readonly property real total: page.onDisk + page.sources.freeSpace

            Glyph {
                id: diskGlyph
                x: Theme.dp(24)
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.dp(32)
                height: width
                kind: "folder"
                tint: Theme.artInk
            }

            Label {
                id: diskPath
                anchors.left: diskGlyph.right
                anchors.leftMargin: Theme.dp(20)
                anchors.verticalCenter: parent.verticalCenter
                text: page.gamesDir
                elide: Text.ElideMiddle
                width: Math.min(implicitWidth, parent.width * 0.4)
                font.pixelSize: Theme.sp(Theme.fontSmall)
            }

            Rectangle {
                anchors.left: diskPath.right
                anchors.leftMargin: Theme.dp(24)
                anchors.right: diskFree.left
                anchors.rightMargin: Theme.dp(24)
                anchors.verticalCenter: parent.verticalCenter
                height: Theme.dp(10)
                radius: height / 2
                color: Theme.hairlineSoft

                Rectangle {
                    width: disk.total > 0 ? parent.width * Math.min(1, page.onDisk / disk.total) : 0
                    height: parent.height
                    radius: height / 2
                    color: Theme.accentStrong
                }
            }

            Label {
                id: diskFree
                anchors.right: parent.right
                anchors.rightMargin: Theme.dp(24)
                anchors.verticalCenter: parent.verticalCenter
                text: (page.onDisk > 0 ? Format.bytes(page.onDisk) + " used" : "") + (page.sources.freeSpace > 0 ? (page.onDisk > 0 ? " · " : "") + Format.bytes(page.sources.freeSpace) + " free" : "")
                color: Theme.textSecondary
                font.pixelSize: Theme.sp(Theme.fontSmall)
            }
        }

        Label {
            anchors.centerIn: parent
            visible: page.lines.length <= 1
            text: page.sources.busy ? "Loading…" : "Nothing installed yet."
            color: Theme.textMuted
        }

        Flickable {
            id: list

            objectName: "installList"

            anchors.fill: parent
            anchors.topMargin: disk.visible ? disk.height + Theme.dp(10) : 0
            anchors.leftMargin: -page.room
            anchors.rightMargin: -page.room
            anchors.bottomMargin: -Math.min(page.room, Theme.dp(10))
            contentWidth: width
            contentHeight: page.linesHeight + page.room * 2 + Theme.dp(40)
            interactive: false
            clip: true

            function scrollToCurrent() {
                if (height <= 0 || page.rowIndex < 0 || page.rowIndex >= page.lines.length)
                    return;
                var top = page.lineY(page.rowIndex), bottom = top + page.lineH + page.room * 2;
                if (page.rowIndex > 0 && page.lines[page.rowIndex - 1].heading)
                    top -= page.headingH;
                Theme.reveal(list, top, bottom, height);
            }

            Behavior on contentY {
                id: manageEase
                Ease {}
            }

            Repeater {
                model: page.lines

                Item {
                    id: line

                    objectName: heading ? "" : "installLine"
                    readonly property int at: index

                    readonly property var entry: modelData
                    readonly property bool heading: entry.heading === true
                    readonly property var g: heading ? null : entry.game
                    readonly property var libraryGame: g && g.game_id ? api.allGames.byId(g.game_id) : null
                    readonly property bool focused: manage.activeFocus && index === page.rowIndex
                    readonly property bool live: g !== null && g.busy && page.running && page.sources.job.game === g.id
                    readonly property real fraction: !g ? 0 : live ? (page.sources.job.total > 0 ? page.sources.job.done / page.sources.job.total : 0) : g.partial && g.disk_size > 0 ? g.partial_bytes / g.disk_size : 0
                    readonly property string meta: !g ? "" : live ? page.sources.job.message.replace(page.sources.job.label + " · ", "") : g.partial ? g.status : g.pending ? "Update available" : [g.status, g.detail].filter(Boolean).join(" · ")

                    x: page.room
                    y: page.room + page.lineY(index)
                    width: list.width - page.room * 2
                    height: heading ? page.headingH : page.lineH

                    Item {
                        visible: line.heading
                        anchors.fill: parent

                        Label {
                            id: section
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.verticalCenterOffset: Theme.dp(4)
                            text: line.heading ? line.entry.label : ""
                        }

                        Label {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.verticalCenterOffset: Theme.dp(4)
                            width: Math.min(implicitWidth, parent.width - section.width - Theme.dp(28))
                            fontSizeMode: Text.HorizontalFit
                            minimumPixelSize: Theme.dp(14)
                            text: line.heading ? line.entry.meta : ""
                            color: Theme.textSecondary
                            font.pixelSize: Theme.sp(Theme.fontSmall)
                        }

                        Hairline {
                            anchors.bottomMargin: Theme.dp(12)
                            color: Theme.hairline
                        }
                    }

                    Item {
                        visible: !line.heading
                        anchors.fill: parent

                        FocusPill {
                            anchors.fill: parent
                            focused: line.focused
                        }

                        Hairline {
                            visible: !line.focused
                            color: Theme.hairlineSoft
                        }

                        Tile {
                            id: thumb
                            x: Theme.dp(24)
                            anchors.verticalCenter: parent.verticalCenter
                            width: Theme.dp(92)
                            height: width
                            game: line.libraryGame
                            focused: false
                            outlineShown: false
                            cornerRadius: Theme.dp(6)

                            Image {
                                anchors.fill: parent
                                z: 3
                                visible: line.libraryGame === null && status === Image.Ready
                                source: line.libraryGame === null && line.g ? line.g.image : ""
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                sourceSize.width: 200
                            }
                        }

                        Label {
                            id: title
                            anchors.left: thumb.right
                            anchors.leftMargin: Theme.dp(28)
                            anchors.right: size.left
                            anchors.rightMargin: Theme.dp(28)
                            y: Theme.dp(22)
                            text: line.g ? line.g.title : ""
                            color: line.focused ? Theme.accent : Theme.text
                            elide: Text.ElideRight
                            fontSizeMode: Text.HorizontalFit
                            minimumPixelSize: Theme.dp(14)
                        }

                        Label {
                            anchors.left: title.left
                            anchors.right: title.right
                            anchors.top: title.bottom
                            anchors.topMargin: Theme.dp(2)
                            text: line.meta
                            color: line.g && (line.g.busy || line.g.pending) ? Theme.accent : Theme.textSecondary
                            elide: Text.ElideRight
                            fontSizeMode: Text.HorizontalFit
                            minimumPixelSize: Theme.dp(14)
                            font.pixelSize: Theme.sp(Theme.fontTiny)
                        }

                        Rectangle {
                            anchors.left: title.left
                            anchors.right: title.right
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: Theme.dp(14)
                            height: Theme.dp(6)
                            radius: height / 2
                            visible: line.g !== null && (line.g.busy || line.g.partial)
                            color: Theme.hairlineSoft

                            Rectangle {
                                width: parent.width * Math.min(1, line.fraction)
                                height: parent.height
                                radius: height / 2
                                color: line.live ? Theme.accentStrong : Theme.textMuted

                                Behavior on width {
                                    Ease {
                                        duration: Theme.durQuick
                                    }
                                }
                            }
                        }

                        Label {
                            id: size
                            anchors.right: action.left
                            anchors.rightMargin: Theme.dp(28)
                            anchors.verticalCenter: parent.verticalCenter
                            width: Math.max(Theme.dp(180), implicitWidth)
                            horizontalAlignment: Text.AlignRight
                            text: line.g ? line.g.sizeText : ""
                            font.features: {
                                "tnum": 1
                            }
                        }

                        Label {
                            id: action
                            anchors.right: parent.right
                            anchors.rightMargin: Theme.dp(24)
                            anchors.verticalCenter: parent.verticalCenter
                            width: Theme.dp(240)
                            horizontalAlignment: Text.AlignRight
                            text: !line.g ? "" : line.g.busy ? "Cancel" : line.g.partial ? "Resume" : line.g.pending ? "Update" : "Options"
                            color: line.g && line.g.busy ? Theme.danger : line.focused ? Theme.accent : Theme.textSecondary
                            font.pixelSize: Theme.sp(Theme.fontSmall)
                        }
                    }

                    Kit.Touch {
                        visible: !line.heading
                        direct: true
                        onPicked: page.pointLine(index)
                    }
                }
            }
        }

        Kit.Swipe {
            flickable: list
            ease: manageEase
        }

        Base.WheelKeys {
            enabled: page.activeFocus
            onTurned: page.focusMain()
        }

        Scrollbar {
            anchors.right: parent.right
            anchors.rightMargin: -Theme.dp(40)
            anchors.top: list.top
            anchors.bottom: parent.bottom
            flickable: list
        }
    }
}
