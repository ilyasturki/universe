import QtQuick
import Universe
import "../core"
import "../sound"
import "../ui"
import "../../ui" as Base
import "../../kit" as Kit
import "Layout.js" as Layout

// The console's menu: the grid of icons, the dock under it, the user's button, and folders opened over it all.
FocusScope {
    id: page

    objectName: "homePage"
    property var shell: null

    // "grid", "dock" or "user".
    property string zone: "grid"
    // The one screen shown, "grid" or "plaza"; `screen` follows it halfway through the exchange.
    property string view: api.memory.get("wiiu.view") === "plaza" ? "plaza" : "grid"
    property string screen: "grid"
    property var plazaGames: []
    readonly property bool inPlaza: screen === "plaza"
    property int dockIndex: 0
    property var slots: []
    // The open folder's slot, -1 on the menu itself; `folderShown` lags it while the screen changes.
    property int openFolder: -1
    property int folderShown: -1
    property int menuIndex: 0
    // The slot an icon was picked up from, -1 when none; its page's folder is `folderShown`.
    property int carriedFrom: -1
    readonly property bool carrying: carriedFrom >= 0
    readonly property bool inFolder: folderShown >= 0
    readonly property bool moving: folderChange.running || toPlaza.running || toGrid.running
    readonly property var folderEntry: inFolder ? slots[folderShown] || null : null

    readonly property var session: api.universe.currentSession
    readonly property string playingId: session && session.id !== undefined ? session.id : ""
    readonly property var arriving: api.screens.sources.arriving
    readonly property bool empty: api.allGames.count === 0
    // Raised when the library's objects change, so the slots resolve again.
    property int revision: 0

    readonly property var apps: (empty ? ["add"] : []).concat(["library", "news", "controllers", "settings", "power"])
    readonly property var appTable: ({
            add: {
                title: "Add a game",
                source: "pages/AddGamePage.qml"
            },
            library: {
                title: "All Software",
                source: "pages/AllSoftwarePage.qml"
            },
            news: {
                title: "Journal",
                source: "pages/NewsPage.qml"
            },
            controllers: {
                title: "Controllers",
                source: "pages/ControllersPage.qml"
            },
            settings: {
                title: "System Settings",
                source: "pages/SettingsPage.qml"
            },
            power: {
                title: "Power",
                source: ""
            }
        })
    readonly property var dockItems: [
        {
            id: "achievements",
            icon: "trophy",
            label: "Achievements",
            source: "pages/AchievementsPage.qml",
            args: {}
        },
        {
            id: "album",
            icon: "camera",
            label: "Album",
            source: "pages/AlbumPage.qml",
            args: {}
        },
        {
            id: "store",
            icon: "bag",
            label: empty ? "Add a store" : "Store",
            source: empty ? "pages/AddGamePage.qml" : "pages/InstallPage.qml",
            args: empty ? {
                start: "store"
            } : {}
        },
        {
            id: "search",
            icon: "search",
            label: "Search",
            source: "pages/AllSoftwarePage.qml",
            args: {
                search: true
            }
        },
        {
            id: "activity",
            icon: "journal",
            label: "Daily Log",
            source: "pages/UserPage.qml",
            args: {}
        },
        {
            id: "downloads",
            icon: "download",
            label: "Downloads",
            source: "pages/InstallPage.qml",
            args: {
                tab: 1
            }
        }
    ]
    readonly property var folderColors: ["#2aa7bd", "#f4892f", "#3fae29", "#8e5bd0", "#e0533c", "#8d9493"]

    // What the grid draws, one object or null per slot.
    readonly property var entries: {
        revision;
        var list = inFolder ? (folderEntry ? folderEntry.items : []) : slots;
        var out = list.map(resolve);
        if (carrying && carriedFrom < out.length)
            out[carriedFrom] = null;
        // A folder shows its pages whole, and a carried icon may land one page further.
        var least = inFolder ? Layout.PER_PAGE : Math.max(Layout.PER_PAGE, out.length);
        if (carrying)
            least = (Math.ceil(Math.max(1, out.length) / Layout.PER_PAGE) + 1) * Layout.PER_PAGE;
        while (out.length < Math.ceil(Math.max(least, out.length) / Layout.PER_PAGE) * Layout.PER_PAGE)
            out.push(null);
        return out;
    }
    readonly property var carried: {
        if (!carrying)
            return null;
        var list = inFolder ? (folderEntry ? folderEntry.items : []) : slots;
        return resolve(list[carriedFrom]);
    }

    readonly property var focusedEntry: inPlaza ? plaza.current : zone === "grid" ? entries[grid.index] || null : null
    readonly property var currentGame: focusedEntry && focusedEntry.kind === undefined ? focusedEntry : null

    // Shown as a bar only where the console's menu has no dock to speak for it.
    readonly property bool showHints: carrying || inFolder
    readonly property var hints: {
        if (carrying)
            return (inFolder ? [
                    {
                        glyph: "Y",
                        label: "Take Out"
                    }
                ] : []).concat([
                {
                    glyph: "B",
                    label: "Cancel"
                },
                {
                    glyph: "A",
                    label: "Place"
                }
            ]);
        var out = [];
        if (inPlaza)
            out.push({
                glyph: "X",
                label: "Menu"
            });
        if (currentGame) {
            if (currentGame.id === playingId)
                out.push({
                    glyph: "Y",
                    label: "Close"
                });
            out.push({
                glyph: "Start",
                label: "Options"
            });
        } else if (focusedEntry && focusedEntry.kind === "folder") {
            out.push({
                glyph: "Start",
                label: "Folder Settings"
            });
        }
        if (inFolder)
            out.push({
                glyph: "B",
                label: "Back"
            });
        out.push({
            glyph: "A",
            label: "OK"
        });
        return out;
    }

    focus: true

    function resolve(entry) {
        if (!entry)
            return null;
        if (entry.game !== undefined)
            return arriving && arriving.id === entry.game ? arriving : api.allGames.byId(entry.game) || null;
        if (entry.app !== undefined) {
            var app = appTable[entry.app];
            return !app ? null : {
                kind: "app",
                id: entry.app,
                title: app.title,
                icon: Qt.resolvedUrl("../assets/icons/" + (entry.app === "settings" ? "wrench" : entry.app === "controllers" ? "pad" : entry.app) + ".svg"),
                assets: {
                    square: "",
                    boxFront: ""
                }
            };
        }
        var minis = [];
        entry.items.forEach(function (item) {
            var game = item && item.game !== undefined ? api.allGames.byId(item.game) : null;
            if (game)
                minis.push(String(game.assets.square) || String(game.assets.boxFront));
            else if (item && item.app !== undefined)
                minis.push(resolve(item).icon);
        });
        return {
            kind: "folder",
            title: entry.folder,
            color: folderColors[entry.color % folderColors.length],
            minis: minis,
            assets: {
                square: "",
                boxFront: ""
            }
        };
    }

    function saved() {
        try {
            return JSON.parse(api.memory.get("wiiu.grid") || "[]");
        } catch (e) {
            return [];
        }
    }

    function keep(next) {
        slots = next;
        api.memory.set("wiiu.grid", JSON.stringify(next));
    }

    function reconcile() {
        var ids = [];
        for (var i = 0; i < shown.count; i++)
            if (ids.indexOf(shown.get(i).id) < 0)
                ids.push(shown.get(i).id);
        revision++;
        // An empty library may be one still loading: it places nothing and forgets nothing.
        if (ids.length === 0)
            slots = Layout.reconcile([], [], apps);
        else if (settingUp && saved().length === 0)
            // The first games arrive while the setup runs: the menu takes its places once all are there.
            slots = Layout.reconcile([], ids, apps);
        else
            keep(Layout.reconcile(saved(), ids, apps));
        if (inPlaza)
            gatherPlaza();
    }

    // An empty library has no plaza: the menu, with its way to add a game, shows until a game is back.
    function rest() {
        toPlaza.stop();
        toGrid.stop();
        plaza.people = 1;
        screen = empty ? "grid" : view;
        if (screen === "plaza")
            gatherPlaza();
        menuGone = dockGone = screen === "plaza" ? 1 : 0;
        plazaGone = 1 - menuGone;
    }

    readonly property bool settingUp: shell.settingUp
    onSettingUpChanged: {
        if (!settingUp) {
            Qt.callLater(reconcile);
            Qt.callLater(grid.jump, 0);
        }
    }

    function open() {
        var entry = focusedEntry;
        if (!entry) {
            if (inFolder)
                Sound.play("edge");
            else
                newFolder(grid.index);
            return;
        }
        if (entry.kind === "folder") {
            Sound.play("folder-open");
            enterFolder(grid.index);
        } else if (entry.kind === "app") {
            Sound.play("ok");
            var app = appTable[entry.id];
            if (app.source === "")
                shell.askPower();
            else
                shell.push(app.source, {});
        } else if (entry.installing) {
            Sound.play("ok");
            shell.push("pages/InstallPage.qml", {
                tab: 1
            });
        } else if (entry.id === playingId) {
            shell.resume();
        } else {
            shell.launch(entry, inPlaza ? null : grid.currentTile);
        }
    }

    function openDock() {
        Sound.play("ok");
        var item = dockItems[dockIndex];
        shell.push(item.source, item.args);
    }

    // The games standing on the plaza: the latest played, and the focused one among them.
    function gatherPlaza() {
        var front = inPlaza ? plaza.current : currentGame;
        // By id: the game in front may have just left the library.
        var focus = front ? api.allGames.byId(front.id) || null : null;
        var out = [], found = false;
        for (var i = 0; i < recent.count && out.length < 9; i++) {
            var game = recent.get(i);
            found = found || (focus !== null && game.id === focus.id);
            out.push(game);
        }
        if (focus && !found && out.length > 0)
            out[out.length - 1] = focus;
        if (out.length !== plazaGames.length || out.some((g, n) => g !== plazaGames[n]))
            plazaGames = out;
        var at = focus ? out.indexOf(focus) : 0;
        plaza.index = Math.max(0, at);
    }

    // Built before it is asked for: building it under the exchange stalls the grid's drop.
    Timer {
        interval: 1000
        running: page.view === "grid"
        onTriggered: page.gatherPlaza()
    }

    function swap() {
        if (carrying || inFolder || moving || empty) {
            Sound.play("edge");
            return;
        }
        Sound.play("swap");
        if (view === "grid")
            gatherPlaza();
        view = view === "grid" ? "plaza" : "grid";
        api.memory.set("wiiu.view", view);
        if (view === "plaza")
            toPlaza.restart();
        else
            toGrid.restart();
    }

    // Back on the grid, the cursor goes to the game the plaza had in front, when it shows on the grid itself.
    function followPlaza() {
        if (plaza.current)
            follow(plaza.current.id);
    }

    function follow(id) {
        var list = inFolder ? (folderEntry ? folderEntry.items : []) : slots;
        for (var i = 0; i < list.length; i++)
            if (list[i] && list[i].game === id) {
                grid.jump(i);
                return;
            }
    }

    // Out of a game, the cursor is on its icon, as on the console.
    property string lastPlayed: ""
    onPlayingIdChanged: {
        if (playingId === "" && lastPlayed !== "" && !carrying)
            follow(lastPlayed);
        lastPlayed = playingId;
    }

    function accept() {
        if (inPlaza)
            open();
        else if (zone === "dock")
            openDock();
        else if (zone === "user") {
            Sound.play("ok");
            shell.push("pages/UserPage.qml", {});
        } else
            open();
    }

    function enterFolder(slot) {
        menuIndex = slot;
        openFolder = slot;
    }

    function leaveFolder() {
        Sound.play("folder-close");
        openFolder = -1;
    }

    function newFolder(slot) {
        Sound.play("ok");
        shell.prompt({
            title: "Create a folder",
            value: "",
            max: 24
        }, function (name) {
            if (name !== null && name.trim() !== "")
                keep(Layout.withFolder(slots, slot, name.trim(), folderCount() % folderColors.length));
        });
    }

    function folderCount() {
        return slots.filter(function (s) {
            return s && s.folder !== undefined;
        }).length;
    }

    function folderMenu(slot) {
        var folder = slots[slot];
        Sound.play("ok");
        shell.menu(folder.folder, [
            {
                label: "Rename",
                act: "rename"
            },
            {
                label: "Change Colour",
                act: "color"
            },
            {
                label: "Delete Folder",
                act: "delete"
            }
        ], function (act) {
            if (act === "delete") {
                keep(Layout.withoutFolder(slots, slot));
                return;
            }
            var out = slots.slice();
            if (act === "color") {
                out[slot] = {
                    folder: folder.folder,
                    color: (folder.color + 1) % folderColors.length,
                    items: folder.items
                };
                keep(out);
                return;
            }
            shell.prompt({
                title: "Rename the folder",
                value: folder.folder,
                max: 24
            }, function (name) {
                if (name === null || name.trim() === "")
                    return;
                out[slot] = {
                    folder: name.trim(),
                    color: folder.color,
                    items: folder.items
                };
                keep(out);
            });
        });
    }

    function pickUp() {
        var entry = focusedEntry;
        if (zone !== "grid" || !entry || entry.installing) {
            Sound.play("edge");
            return;
        }
        Sound.play("pickup");
        carriedFrom = grid.index;
    }

    // The slots of the page being looked at, written back into the whole.
    function withList(change) {
        if (!inFolder)
            return change(slots);
        var folder = slots[folderShown];
        var out = slots.slice();
        out[folderShown] = {
            folder: folder.folder,
            color: folder.color,
            items: change(folder.items)
        };
        return out;
    }

    function place() {
        var from = carriedFrom, to = grid.index;
        var target = entries[to];
        var files = !inFolder && target && target.kind === "folder" && slots[from] && slots[from].folder === undefined;
        Sound.play("drop");
        carriedFrom = -1;
        if (from !== to)
            keep(files ? Layout.file(slots, from, to) : withList(function (list) {
                return Layout.swap(list, from, to);
            }));
    }

    function cancelCarry() {
        Sound.play("back");
        var from = carriedFrom;
        carriedFrom = -1;
        grid.jump(from);
    }

    function takeOut() {
        var from = carriedFrom;
        Sound.play("drop");
        carriedFrom = -1;
        keep(Layout.unfile(slots, folderShown, from));
        leaveFolder();
    }

    function back() {
        if (carrying) {
            cancelCarry();
        } else if (inFolder) {
            leaveFolder();
        } else if (zone !== "grid") {
            Sound.play("back");
            zone = "grid";
        } else {
            return false;
        }
        return true;
    }

    property double stepped: 0

    // `held` is a repeat of the pad's: it walks at the console's pace and never leaves its zone.
    function step(dx, dy, held) {
        if (held && (Date.now() - stepped < 140 || !grid.settled))
            return;
        stepped = Date.now();
        if (zone === "grid") {
            grid.step(dx, dy, held);
        } else if (zone === "dock") {
            if (dx && dockIndex + dx >= 0 && dockIndex + dx < dockItems.length) {
                Sound.play("tick-tile");
                dockIndex += dx;
            } else if (held) {
                return;
            } else if (dy < 0) {
                Sound.play("tick");
                zone = "grid";
            } else {
                Sound.play("edge");
            }
        } else if (held) {
            return;
        } else if (dy > 0 || dx > 0) {
            Sound.play("tick");
            zone = "grid";
        } else {
            Sound.play("edge");
        }
    }

    // The order a new menu is filled in: the recent games first, then the newest releases, as every look's home.
    HomeRowGames {
        id: recent
        sourceModel: api.allGames
        playingId: page.playingId
        limit: 1000000
    }

    HeadedGames {
        id: shown
        source: recent
        head: page.arriving
    }

    Component.onCompleted: {
        reconcile();
        // Set, not bound: a binding would jump to the end as soon as `view` changes, under the exchange.
        rest();
    }
    onArrivingChanged: Qt.callLater(reconcile)
    onEmptyChanged: {
        Qt.callLater(reconcile);
        Qt.callLater(rest);
    }

    Connections {
        target: api.allGames
        function onCountChanged() {
            Qt.callLater(page.reconcile);
        }
        function onModelReset() {
            Qt.callLater(page.reconcile);
        }
    }

    Keys.onPressed: function (event) {
        var isAccept = api.keys.isAccept(event);
        var dx = event.key === Qt.Key_Left ? -1 : event.key === Qt.Key_Right ? 1 : 0;
        var dy = event.key === Qt.Key_Up ? -1 : event.key === Qt.Key_Down ? 1 : 0;
        if (moving) {
            event.accepted = true;
            return;
        }
        if (inPlaza && (dx || dy)) {
            event.accepted = true;
            hold.stop();
            if (dx && (!event.isAutoRepeat || plaza.settled))
                plaza.step(dx);
            else if (dy)
                Sound.play("edge");
            return;
        }
        if (api.keys.isDetails(event)) {
            event.accepted = true;
            if (!event.isAutoRepeat)
                swap();
            return;
        }
        if (dx || dy) {
            event.accepted = true;
            hold.stop();
            step(dx, dy, event.isAutoRepeat);
            return;
        }
        if (api.keys.isCancel(event)) {
            if (!event.isAutoRepeat && back())
                event.accepted = true;
            return;
        }
        if (event.isAutoRepeat) {
            event.accepted = isAccept;
            return;
        }
        if (isAccept) {
            event.accepted = true;
            if (carrying)
                place();
            else if (inPlaza || zone !== "grid")
                accept();
            else
                hold.restart();
        } else if (api.keys.isMenu(event)) {
            if (currentGame && !carrying && !currentGame.installing) {
                event.accepted = true;
                Sound.play("ok");
                shell.push("pages/SoftwareOptionsPage.qml", {
                    gameId: currentGame.id
                });
            } else if (zone === "grid" && !carrying && focusedEntry && focusedEntry.kind === "folder") {
                event.accepted = true;
                folderMenu(grid.index);
            }
        } else if (api.keys.isFilters(event)) {
            event.accepted = true;
            if (carrying && inFolder)
                takeOut();
            else if (currentGame && currentGame.id === playingId)
                shell.closeSoftware(currentGame);
            else
                Sound.play("edge");
        }
    }

    // A tap opens at the release; A held picks the icon up, as on the console.
    Keys.onReleased: function (event) {
        if (!event.isAutoRepeat && api.keys.isAccept(event) && hold.running) {
            event.accepted = true;
            hold.stop();
            accept();
        }
    }

    onActiveFocusChanged: if (!activeFocus)
        hold.stop()

    Timer {
        id: hold
        interval: 500
        onTriggered: page.pickUp()
    }

    // The console's exchange: one screen drops out, the bare ground holds, the other rises; the cursor comes last.
    property real menuGone: 0
    property real dockGone: 0
    property real plazaGone: 1

    SequentialAnimation {
        id: toPlaza

        ParallelAnimation {
            NumberAnimation {
                target: page
                property: "dockGone"
                to: 1
                duration: 120
                easing.type: Easing.InQuad
            }
            SequentialAnimation {
                PauseAnimation {
                    duration: 40
                }
                NumberAnimation {
                    target: page
                    property: "menuGone"
                    to: 1
                    duration: 150
                    easing.type: Easing.InQuad
                }
            }
        }
        ScriptAction {
            script: {
                page.screen = "plaza";
                plaza.people = 1;
            }
        }
        // The first plaza frame costs about as long again: together the console's 130 ms.
        PauseAnimation {
            duration: 60
        }
        NumberAnimation {
            target: page
            property: "plazaGone"
            to: 0
            duration: 330
            easing.type: Easing.OutSine
        }
    }

    SequentialAnimation {
        id: toGrid

        NumberAnimation {
            target: plaza
            property: "people"
            to: 0
            duration: 33
        }
        NumberAnimation {
            target: page
            property: "plazaGone"
            to: 1
            duration: 100
            easing.type: Easing.InQuad
        }
        ScriptAction {
            script: {
                page.screen = "grid";
                page.followPlaza();
            }
        }
        PauseAnimation {
            duration: 100
        }
        ParallelAnimation {
            NumberAnimation {
                target: page
                property: "menuGone"
                to: 0
                duration: 133
                easing.type: Easing.OutQuad
            }
            SequentialAnimation {
                PauseAnimation {
                    duration: 60
                }
                NumberAnimation {
                    target: page
                    property: "dockGone"
                    to: 0
                    duration: 130
                    easing.type: Easing.OutQuad
                }
            }
        }
        PauseAnimation {
            duration: 130
        }
    }

    Plaza {
        id: plaza

        objectName: "plaza"
        width: parent.width
        height: parent.height
        // The lean shortens it: without the second term nothing shows for the first third of the rise.
        readonly property real lean: Theme.software ? 0 : page.plazaGone * 50
        y: height * (page.plazaGone - 1 + Math.cos(lean * Math.PI / 180))
        visible: page.plazaGone < 1
        opacity: Math.min(1, (1 - page.plazaGone) * 6)
        // The camera tilts: the floor comes up leaning away.
        transform: Rotation {
            origin.x: plaza.width / 2
            origin.y: plaza.height
            axis {
                x: 1
                y: 0
                z: 0
            }
            angle: plaza.lean
        }
        games: page.plazaGames
        active: page.inPlaza && page.activeFocus && !page.moving && !(page.shell && page.shell.launching)
        running: visible && page.visible && !Theme.covered && page.playingId === "" && !(page.shell && page.shell.launching)
        property bool settled: true

        onIndexChanged: {
            settled = false;
            settle.restart();
        }
        onPointed: function (i) {
            page.forceActiveFocus();
            index = i;
        }

        Timer {
            id: settle
            interval: 170
            onTriggered: plaza.settled = true
        }
    }

    // 0 the menu, 1 gone: the icons sink, the dock drops and the user's button lifts off.
    property real away: 0
    property real gridDrop: 0
    property real gridFade: 1

    onOpenFolderChanged: {
        if (openFolder >= 0 && !inFolder) {
            swell.color = folderColors[slots[openFolder].color % folderColors.length];
            swell.x = grid.centreX - swell.width / 2;
            swell.y = grid.centreY - swell.height / 2;
            swelling.restart();
        }
        folderChange.restart();
    }

    SequentialAnimation {
        id: folderChange

        ParallelAnimation {
            NumberAnimation {
                target: page
                property: "away"
                to: 1
                duration: 180
                easing.type: Easing.InQuad
            }
            NumberAnimation {
                target: page
                property: "gridFade"
                to: 0
                duration: 180
            }
        }
        ScriptAction {
            script: {
                var into = page.openFolder;
                var at = into >= 0 ? page.menuIndex % Layout.PER_PAGE : page.menuIndex;
                page.folderShown = into;
                grid.jump(at);
                page.gridDrop = 1;
            }
        }
        PauseAnimation {
            duration: 50
        }
        ParallelAnimation {
            NumberAnimation {
                target: page
                property: "away"
                to: 0
                duration: 200
                easing.type: Easing.OutQuad
            }
            NumberAnimation {
                target: page
                property: "gridDrop"
                to: 0
                duration: 200
                easing.type: Easing.OutQuad
            }
            NumberAnimation {
                target: page
                property: "gridFade"
                to: 1
                duration: 200
            }
        }
    }

    readonly property color folderTint: folderEntry ? folderColors[folderEntry.color % folderColors.length] : "transparent"

    Rectangle {
        anchors.fill: parent
        visible: page.inFolder
        opacity: page.gridFade
        gradient: Gradient {
            GradientStop {
                position: 0
                color: Qt.alpha(page.folderTint, page.folderTint.a * 0.14)
            }
            GradientStop {
                position: 0.45
                color: Qt.alpha(page.folderTint, page.folderTint.a * 0.26)
            }
            GradientStop {
                position: 1
                color: Qt.alpha(page.folderTint, page.folderTint.a * 0.4)
            }
        }
    }

    IconGrid {
        id: grid

        objectName: "homeGrid"
        width: parent.width
        height: parent.height
        entries: page.entries
        carried: page.carried
        held: user.visible ? Qt.point(user.x + user.width + Theme.dp(12), user.y + user.height) : Qt.point(0, 0)
        active: !page.inPlaza && page.zone === "grid" && page.activeFocus && !page.moving && !folderChange.running && !(page.shell && page.shell.launching)
        playingId: page.playingId
        opacity: page.gridFade
        visible: page.menuGone < 1
        tint: page.folderTint
        transform: Translate {
            y: page.gridDrop * Theme.dp(330) + page.menuGone * page.height
        }

        onMoved: Sound.play(carried ? "tick" : "tick-tile")
        onEdgeSide: Sound.play("edge")
        onEdgeDown: {
            if (page.inFolder || page.carrying) {
                Sound.play("edge");
                return;
            }
            Sound.play("tick");
            page.dockIndex = Math.min(page.dockItems.length - 1, grid.column + (grid.column > 2 ? 1 : 0));
            page.zone = "dock";
        }
        onEdgeUp: {
            if (page.inFolder || page.carrying) {
                Sound.play("edge");
                return;
            }
            Sound.play("tick");
            page.zone = "user";
        }
        onPointed: function (slot) {
            if (page.moving)
                return;
            page.zone = "grid";
            page.forceActiveFocus();
            grid.go(slot);
        }
    }

    Rectangle {
        id: swell

        width: Theme.dp(220)
        height: width
        radius: Theme.dp(34)
        visible: opacity > 0
        opacity: 0

        SequentialAnimation {
            id: swelling

            PropertyAction {
                target: swell
                property: "opacity"
                value: 0.75
            }
            ParallelAnimation {
                NumberAnimation {
                    target: swell
                    property: "scale"
                    from: 1.1
                    to: 1.55
                    duration: 230
                    easing.type: Easing.OutQuad
                }
                NumberAnimation {
                    target: swell
                    property: "opacity"
                    to: 0
                    duration: 230
                    easing.type: Easing.InQuad
                }
            }
        }
    }

    Item {
        id: user

        objectName: "userButton"
        x: grid.originX + Theme.dp(57)
        y: Theme.dp(54) - page.away * Theme.dp(260) + page.menuGone * page.height
        width: Theme.dp(165)
        height: width
        visible: !page.inFolder && page.menuGone < 1

        Accessible.role: Accessible.Button
        Accessible.name: "Daily Log"
        Accessible.focusable: true
        Accessible.focused: page.zone === "user" && page.activeFocus

        Rectangle {
            anchors.fill: parent
            radius: Theme.dp(34)
            color: Theme.disc
            border.width: Theme.dp(3)
            border.color: "white"

            Image {
                anchors.fill: parent
                anchors.margins: Theme.dp(12)
                source: Qt.resolvedUrl("../assets/icons/avatar.svg")
                sourceSize: Qt.size(192, 192)
                mipmap: true
            }
        }

        Cursor {
            anchors.centerIn: parent
            visible: page.zone === "user" && page.activeFocus
            body: user.width
        }

        Kit.Touch {
            current: page.zone === "user" && page.activeFocus
            onPicked: {
                page.zone = "user";
                page.forceActiveFocus();
            }
        }
    }

    Row {
        anchors.right: parent.right
        anchors.rightMargin: Theme.dp(64)
        y: Theme.dp(62) - height / 2
        height: clockLabel.height
        spacing: Theme.dp(26)
        visible: !page.inFolder

        Base.JournalMark {
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.dp(32)
            tint: Theme.textSecondary
        }

        Label {
            id: clockLabel
            text: Theme.clock
            color: Theme.textSecondary
            font.family: Theme.clockSans
            font.pixelSize: Theme.dp(Theme.fontClock)
        }

        Glyph {
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.dp(34)
            height: width
            visible: api.network.kind !== ""
            Accessible.role: Accessible.Indicator
            Accessible.name: "Network"
            kind: api.network.kind
            level: api.network.bars
            stroke: 2.2
            tint: Theme.textSecondary
        }

        Battery {
            readonly property var source: api.power.sources.find(function (s) {
                return s.kind === "system";
            }) || null
            anchors.verticalCenter: parent.verticalCenter
            visible: source !== null
            Accessible.role: Accessible.Indicator
            Accessible.name: "Battery"
            Accessible.description: percent + " percent" + (charging ? ", charging" : "")
            percent: source ? source.percent : 0
            charging: source ? source.charging : false
        }
    }

    Item {
        anchors.fill: parent
        Accessible.role: Accessible.ToolBar
        Accessible.name: "Shortcuts"

        Repeater {
            model: page.dockItems

            DockIcon {
                required property int index
                required property var modelData

                objectName: "dock-" + modelData.id
                x: grid.originX + Theme.dp([341, 591, 840, 1082, 1332, 1576][index]) - width / 2
                y: Theme.dp(990) - height / 2 + (page.away + page.dockGone) * Theme.dp(260)
                visible: !page.inFolder && page.dockGone < 1
                source: Qt.resolvedUrl("../assets/icons/" + modelData.icon + ".svg")
                label: modelData.label
                focused: !page.inPlaza && page.zone === "dock" && page.activeFocus && index === page.dockIndex
                onPicked: {
                    page.zone = "dock";
                    page.dockIndex = index;
                    page.forceActiveFocus();
                }
            }
        }
    }

    IconBubble {
        z: 4
        text: !page.activeFocus || page.inPlaza || page.moving ? "" : page.zone === "dock" ? page.dockItems[page.dockIndex].label : page.zone === "user" ? "Daily Log" : ""
        below: page.zone === "user"
        bounds: page.width
        tip: page.zone === "user" ? Qt.point(user.x + user.width / 2, user.y + user.height + Theme.dp(8)) : Qt.point(grid.originX + Theme.dp([341, 591, 840, 1082, 1332, 1576][page.dockIndex]), Theme.dp(990 - 80))
        onTextChanged: if (text !== "")
            appear()
    }

    // The round button that exchanges the two screens, mostly off the corner.
    Rectangle {
        id: swapButton

        x: parent.width - Theme.dp(1920 - 1690)
        y: parent.height - Theme.dp(1080 - 892) + page.away * Theme.dp(260)
        width: Theme.dp(256)
        height: width
        radius: width / 2
        visible: !page.inFolder && !page.carrying && !page.empty
        border.width: Theme.dp(10)
        border.color: Qt.rgba(1, 1, 1, 0.6)
        gradient: Gradient {
            GradientStop {
                position: 0
                color: "#ffffff"
            }
            GradientStop {
                position: 1
                color: "#d2dad9"
            }
        }

        Accessible.role: Accessible.Button
        Accessible.name: page.view === "grid" ? "Show the plaza" : "Show the menu"
        Accessible.onPressAction: page.swap()

        Image {
            x: Theme.dp(46)
            y: Theme.dp(34)
            width: Theme.dp(132)
            height: width
            source: Qt.resolvedUrl("../assets/icons/swap.svg")
            sourceSize: Qt.size(192, 192)
            mipmap: true
        }

        HintGlyph {
            x: -Theme.dp(6)
            y: Theme.dp(18)
            glyph: "X"
        }

        TapHandler {
            onTapped: page.swap()
        }
    }

    // The folder's name, and its settings.
    Item {
        anchors.horizontalCenter: parent.horizontalCenter
        y: Theme.dp(898) + page.away * Theme.dp(200)
        width: Theme.dp(970)
        height: Theme.dp(86)
        visible: page.inFolder && !page.carrying

        Rectangle {
            anchors.fill: parent
            radius: Theme.dp(30)
            color: Qt.rgba(1, 1, 1, 0.7)
            border.width: Theme.dp(2)
            border.color: Theme.hairline

            Text {
                anchors.centerIn: parent
                width: Math.min(implicitWidth, parent.width - Theme.dp(60))
                elide: Text.ElideRight
                text: page.folderEntry ? page.folderEntry.folder : ""
                color: Theme.text
                font.family: Theme.sans
                font.weight: Font.Medium
                font.pixelSize: Theme.sp(48)
            }
        }

        Raised {
            id: folderSettings

            x: parent.width + Theme.dp(56)
            width: Theme.dp(90)
            height: width

            Accessible.role: Accessible.Button
            Accessible.name: "Folder Settings"
            Accessible.onPressAction: page.folderMenu(page.folderShown)

            Image {
                anchors.fill: parent
                anchors.margins: Theme.dp(20)
                source: Qt.resolvedUrl("../assets/icons/wrench.svg")
                sourceSize: Qt.size(96, 96)
                mipmap: true
            }

            TapHandler {
                onTapped: page.folderMenu(page.folderShown)
            }
        }
    }
}
