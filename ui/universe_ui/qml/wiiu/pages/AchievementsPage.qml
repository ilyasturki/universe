import QtQuick
import Universe
import "../core"
import "../sound"
import "../ui"

FocusScope {
    id: page

    objectName: "achievementsPage"
    property var shell: null
    property var args: ({})
    readonly property var game: args && args.gameId ? api.allGames.byId(args.gameId) : null
    readonly property var store: api.screens.achievements
    readonly property var rows: store.rows
    // Without a game, the page lists the games that have achievements.
    readonly property bool picking: !(args && args.gameId)

    readonly property var hints: picking ? [
        {
            glyph: "B",
            label: "Back"
        },
        {
            glyph: "A",
            label: "OK"
        }
    ] : [
        {
            glyph: "B",
            label: "Back"
        },
        {
            glyph: "X",
            label: "Ask the store again" + (store.fetchedText !== "" ? " · updated " + store.fetchedText : "")
        }
    ]

    signal closeRequested

    focus: true

    Component.onDestruction: store.unload()

    onArgsChanged: {
        if (args && args.gameId)
            store.load(args.gameId);
    }

    Keys.onPressed: function (event) {
        if (page.picking || !api.keys.isDetails(event))
            return;
        event.accepted = true;
        if (store.loading) {
            Sound.play("edge");
        } else {
            Sound.play("ok");
            store.refresh();
        }
    }

    RecentFirstGames {
        id: recent
        sourceModel: api.allGames
    }

    readonly property var tallies: {
        var out = [];
        for (var i = 0; i < recent.count; i++) {
            var g = recent.get(i);
            if (g.achievementsTotal > 0)
                out.push({
                    key: g.id,
                    label: g.title,
                    type: "action",
                    display: g.achievementsUnlocked + " / " + g.achievementsTotal
                });
        }
        return out;
    }

    readonly property var entries: picking ? tallies : rows.map(function (r) {
        return {
            key: r.key,
            label: r.name,
            secondary: r.description,
            type: "static",
            dim: !r.unlocked,
            icon: r.icon,
            iconSlot: true,
            display: [r.grade ? r.grade.charAt(0).toUpperCase() + r.grade.slice(1) : "", r.hardcore ? "Hardcore" : "", r.unlocked ? r.dateText : r.rarityText].filter(Boolean).join("  ·  ")
        };
    })

    PageHeader {
        id: header
        tone: Theme.barOrange
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        title: "Achievements"
        subtitle: page.game ? page.game.title : ""
        trailing: !page.picking && page.store.total > 0 ? page.store.unlocked + " / " + page.store.total : ""
    }

    SettingsRows {
        id: list

        objectName: "achievements"
        x: Theme.dp(120)
        y: Theme.dp(160)
        width: parent.width - x * 2
        height: parent.height - y - Theme.dp(Theme.hintBarHeight) - Theme.dp(20)
        focus: true
        model: page.entries
        emptyText: page.picking ? "No software in the library lists achievements yet." : page.store.loading ? "Checking with the store…" : page.store.error !== "" ? page.store.error : "This software lists no achievements."

        onActivated: function (i) {
            if (!page.picking) {
                Sound.play("edge");
                return;
            }
            Sound.play("ok");
            page.shell.push("pages/AchievementsPage.qml", {
                gameId: page.entries[i].key
            });
        }
        onEscapedLeft: Sound.play("edge")
    }
}
