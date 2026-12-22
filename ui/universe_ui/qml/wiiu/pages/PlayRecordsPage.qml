import QtQuick
import "../core"
import "../sound"
import "../ui"
import "../../core/Stats.js" as Stats

FocusScope {
    id: page

    objectName: "playRecordsPage"

    property var shell: null
    property var args: ({})
    readonly property string gameId: args && args.gameId ? args.gameId : ""
    readonly property var game: gameId !== "" ? api.gameIncludingHidden(gameId) : null
    readonly property var line: {
        var recap = gameId !== "" ? api.universe.stats("all", "", gameId) : null;
        return recap && recap.games && recap.games.length > 0 ? recap.games[0] : null;
    }
    readonly property var records: line ? Stats.records(line.record) : []
    readonly property var entries: records.map(function (r) {
        return {
            key: r.key,
            label: r.label,
            type: "static",
            display: r.key === "total" ? hours(line.record.total_s) : r.key === "average" || r.key === "longest" ? (line.record.sessions > 0 ? hours(line.record[r.key + "_s"]) : r.value) : r.value
        };
    })

    readonly property var hints: [
        {
            glyph: "B",
            label: "Back"
        }
    ]

    signal closeRequested

    focus: true

    function hours(seconds) {
        return Stats.spelled(seconds, "h");
    }

    PageHeader {
        id: header
        tone: "#199da4"
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        game: page.game
        title: "Play Records"
        subtitle: page.line ? page.line.title : ""
    }

    SettingsRows {
        id: list

        objectName: "playRecords"
        x: Theme.dp(530)
        y: Theme.dp(226)
        width: Math.min(Theme.dp(1150), parent.width - x - Theme.dp(240))
        height: parent.height - y - Theme.dp(Theme.hintBarHeight) - Theme.dp(20)
        focus: true
        model: page.entries

        onActivated: Sound.play("edge")
        onEscapedLeft: Sound.play("edge")
    }
}
