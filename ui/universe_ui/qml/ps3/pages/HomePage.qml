import QtQuick
import Universe
import "../core"
import "../sound"
import "../ui"
import "Entries.js" as Entries
import "Sections.js" as Sections

// The cross: the categories in a row, the column of the one picked under and above it.
FocusScope {
    id: home

    objectName: "homePage"
    property var shell: null

    readonly property var categories: [
        {
            key: "users",
            icon: "users",
            title: "Users"
        },
        {
            key: "settings",
            icon: "tools",
            title: "Settings"
        },
        {
            key: "photo",
            icon: "camera",
            title: "Photo"
        },
        {
            key: "video",
            icon: "film",
            title: "Video"
        },
        {
            key: "game",
            icon: "pad",
            title: "Game"
        },
        {
            key: "network",
            icon: "globe",
            title: "Network"
        }
    ]
    readonly property int gameCategory: 4
    property int cat: gameCategory
    property string category: categories[cat].key

    property real catPos: cat
    Behavior on catPos {
        id: catEase
        NumberAnimation {
            duration: Theme.durSlide
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.slide
        }
    }

    // The key of the item each category was left on.
    property var memory: ({})
    property var games: []

    readonly property var currentColumn: {
        var slot = columns.count > cat ? columns.itemAt(cat) : null;
        return slot ? slot.item : null;
    }
    readonly property var currentEntry: currentColumn ? currentColumn.current : null
    readonly property var currentGame: currentEntry && currentEntry.gameId ? api.allGames.byId(currentEntry.gameId) : null
    readonly property var hints: []

    HomeRowGames {
        id: recent
        sourceModel: api.allGames
        playingId: home.shell ? home.shell.playingId : ""
        limit: 12
    }

    HeadedGames {
        id: headed
        source: recent
        head: api.screens.sources.arriving
    }

    Connections {
        target: headed
        function onCountChanged() {
            Qt.callLater(home.buildGames);
        }
        function onModelReset() {
            Qt.callLater(home.buildGames);
        }
        function onRowsMoved() {
            Qt.callLater(home.buildGames);
        }
        function onLayoutChanged() {
            Qt.callLater(home.buildGames);
        }
        function onDataChanged() {
            Qt.callLater(home.buildGames);
        }
    }

    readonly property string playingId: shell ? shell.playingId : ""
    property string lastPlaying: ""
    onPlayingIdChanged: {
        if (playingId !== "")
            lastPlaying = playingId;
        else if (lastPlaying !== "")
            Qt.callLater(landPlayed);
    }
    function landPlayed() {
        memory.game = "game:" + lastPlaying;
        if (category === "game" && currentColumn)
            currentColumn.jumpTo(startOf("game"));
    }

    onShellChanged: Qt.callLater(buildGames)
    Component.onCompleted: {
        api.screens.media.load();
        buildGames();
    }

    function buildGames() {
        var out = [];
        for (var i = 0; i < headed.count; i++) {
            var g = headed.get(i);
            if (g)
                out.push(g);
        }
        games = out;
    }

    readonly property var entries: ({
            users: Entries.users(api, games.length),
            settings: Sections.entries(api.system),
            photo: (api.screens.thumbs.version, Entries.media(api, api.screens.media.rows, "shot")),
            video: Entries.media(api, api.screens.media.rows, "recording"),
            game: Entries.game(games, shell ? shell.playingId : "", api.allGames.count),
            network: Entries.network(api)
        })

    // Where a category's column starts: the key it was left on, else its own first pick (the latest game).
    function startOf(key) {
        var list = entries[key];
        var want = memory[key];
        for (var i = 0; i < list.length; i++)
            if (list[i].key === want)
                return i;
        for (i = 0; i < list.length; i++)
            if (list[i].first === true)
                return i;
        return 0;
    }

    function remember() {
        if (currentEntry)
            memory[category] = currentEntry.key;
    }

    function move(d, held) {
        var next = Math.max(0, Math.min(categories.length - 1, cat + d));
        if (next === cat) {
            if (!held)
                Sound.play("edge");
            return;
        }
        remember();
        Sound.play("tick");
        cat = next;
        Qt.callLater(focusColumn);
    }

    function focusColumn() {
        if (currentColumn && activeFocus)
            currentColumn.forceActiveFocus();
    }

    onActiveFocusChanged: if (activeFocus)
        Qt.callLater(focusColumn)

    function land(key, entry, animated) {
        var i = categories.findIndex(function (c) {
            return c.key === key;
        });
        if (i < 0)
            return;
        remember();
        catEase.enabled = animated === true;
        cat = i;
        catEase.enabled = true;
        if (entry !== "") {
            memory[key] = entry;
            if (currentColumn)
                currentColumn.jumpTo(startOf(key));
        }
        Qt.callLater(focusColumn);
    }

    // The shell's HOME: the latest game.
    function reset() {
        memory = {};
        land("game", "", false);
        if (currentColumn)
            currentColumn.jumpTo(startOf("game"));
    }
    function back() {
        return false;
    }
    function focusGame(id) {
        if (!games.some(g => g.id === id))
            return land("game", "library", false);
        land("game", "game:" + id, false);
    }

    // Back from a game: the cross comes in over the wave.
    function blank() {
        cross.opacity = 0;
        remember();
        if (shell && shell.playingId !== "")
            memory.game = "game:" + shell.playingId;
    }
    function rebuild() {
        cross.opacity = 0;
        buildGames();
        if (currentColumn)
            currentColumn.jumpTo(startOf(category));
        arrive.restart();
    }
    function finishRebuild() {
        arrive.complete();
    }

    SequentialAnimation {
        id: arrive

        PauseAnimation {
            duration: 330
        }
        NumberAnimation {
            target: cross
            property: "opacity"
            to: 1
            duration: 250
        }
    }

    function activate(entry) {
        if (!entry)
            return;
        var act = entry.act || "";
        if (entry.gameId) {
            var g = api.allGames.byId(entry.gameId);
            if (g && g.installing)
                Sound.play("edge");
            else
                shell.launch(g);
            return;
        }
        if (act === "") {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        shell.run(act, entry);
    }

    function options(entry) {
        if (entry && entry.gameId)
            shell.gameMenu(entry.gameId);
        else
            Sound.play("edge");
    }

    Item {
        id: cross

        anchors.fill: parent

        Repeater {
            id: columns

            model: home.categories.length

            Loader {
                id: slot

                required property int index
                readonly property real o: index - home.catPos

                anchors.fill: parent
                active: Math.abs(o) < 1.5 || index === home.cat
                opacity: Math.max(0, 1 - Math.abs(o))
                focus: index === home.cat

                sourceComponent: KeptColumn {
                    readonly property string key: home.categories[slot.index].key

                    focus: true
                    list: home.entries[key]
                    stepY: Theme.rowStep(Theme.itemStep)
                    aboveY: Theme.dp(Theme.itemAbove)
                    anchorX: crossRow.xAt(slot.o)
                    restTitles: key !== "game" && key !== "photo" && key !== "video"
                    lit: slot.index === home.cat
                    menued: lit && home.shell !== null && home.shell.menuUp
                    empty: key === "photo" ? "There are no pictures." : key === "video" ? "There are no videos." : ""
                    Component.onCompleted: jumpTo(home.startOf(key))
                    onActivated: (i, entry) => home.activate(entry)
                    onOptions: (i, entry) => home.options(entry)
                    onInfo: (i, entry) => entry && entry.gameId ? home.shell.openInfo(entry.gameId) : Sound.play("edge")
                    onEscapedLeft: home.move(-1, false)
                    onEscapedRight: home.move(1, false)
                    onIndexChanged: if (slot.index === home.cat)
                        Qt.callLater(home.remember)
                }
            }
        }

        CrossRow {
            id: crossRow

            anchors.fill: parent
            categories: home.categories
            pos: home.catPos
            onPicked: index => home.move(index - home.cat, false)
        }

        Clock {
            journal: true
        }
    }
}
