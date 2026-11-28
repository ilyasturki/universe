import QtQuick
import "../core"
import "../sound"
import "../ui"
import "../../core/Stats.js" as Stats

// One game's play time across all time: total, sessions, average and longest, first and last played.
FocusScope {
    id: page

    objectName: "playRecordsPage"
    property var shell: null
    property var args: ({})
    readonly property var hints: []
    readonly property bool strip: false
    readonly property string gameId: args && args.gameId ? args.gameId : ""
    readonly property var game: gameId !== "" ? api.allGames.byId(gameId) : null
    readonly property var line: {
        var recap = gameId !== "" ? api.universe.stats("all", "", gameId) : null;
        return recap && recap.games && recap.games.length > 0 ? recap.games[0] : null;
    }
    readonly property var entries: line ? Stats.records(line.record).map(function (r) {
        var timed = r.key === "total" || (line.record.sessions > 0 && (r.key === "average" || r.key === "longest"));
        return {
            key: r.key,
            label: r.label,
            type: "static",
            display: timed ? hours(line.record[r.key + "_s"]) : r.value
        };
    }) : []

    signal closeRequested

    focus: true

    function hours(seconds) {
        return Stats.spelled(seconds, "h");
    }

    Backdrop {
        anchors.fill: parent
    }

    PageTitle {
        id: header
        anchors.left: parent.left
        anchors.right: parent.right
        game: page.game
        title: page.line ? page.line.title : ""
        trailing: "Play Records"
    }

    SettingsRows {
        id: list

        objectName: "playRecords"
        shell: page.shell
        x: Theme.dp(Theme.edge)
        y: header.height + Theme.dp(20)
        width: parent.width - x - Theme.dp(Theme.columnRight + 16)
        height: parent.height - y - Theme.dp(40)
        focus: true
        model: page.entries

        onActivated: Sound.play("edge")
        onEscapedLeft: Sound.play("edge")
        onEscapedDown: Sound.play("edge")
    }
}
