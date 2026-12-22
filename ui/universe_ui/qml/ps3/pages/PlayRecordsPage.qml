import QtQuick
import "../core"
import "../sound"
import "../ui"
import "Entries.js" as Entries
import "../../core/Stats.js" as Stats

// One game's all-time records as the console's Information screen.
FocusScope {
    id: page

    objectName: "playRecordsPage"
    property var shell: null
    property var args: ({})
    readonly property var hints: [
        {
            glyph: "B",
            label: "Back"
        }
    ]
    signal closeRequested
    focus: true

    readonly property string gameId: args && args.gameId ? args.gameId : ""
    readonly property var game: gameId !== "" ? api.gameIncludingHidden(gameId) : null
    readonly property var line: {
        var recap = gameId !== "" ? api.universe.stats("all", "", gameId) : null;
        return recap && recap.games && recap.games.length > 0 ? recap.games[0] : null;
    }
    readonly property var entries: line ? Stats.records(line.record).map(function (r) {
        var timed = r.key === "total" || (line.record.sessions > 0 && (r.key === "average" || r.key === "longest"));
        return {
            key: r.key,
            label: r.label,
            value: timed ? Stats.spelled(line.record[r.key + "_s"], "h") : r.value
        };
    }) : []

    Keys.onPressed: function (event) {
        if (event.key === Qt.Key_Left) {
            event.accepted = true;
            Sound.play("back");
            shell.pop();
        } else if (api.keys.isAccept(event) || event.key === Qt.Key_Up || event.key === Qt.Key_Down || event.key === Qt.Key_Right) {
            event.accepted = true;
            Sound.play("edge");
        }
    }

    Frame {
        id: frame

        icon: "clock"
        title: "Play Records"
    }

    Column {
        objectName: "playRecords"
        y: frame.contentTop + Theme.dp(40)
        width: parent.width
        spacing: Theme.dp(20)

        XIcon {
            anchors.horizontalCenter: parent.horizontalCenter
            width: Theme.dp(Theme.gameW)
            height: Theme.dp(Theme.gameH)
            kind: "pad"
            picture: page.game ? Entries.picture(page.game) : ""
        }

        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(implicitWidth, parent.width - Theme.dp(192))
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            text: page.line ? page.line.title : page.game ? page.game.title : ""
            font.pixelSize: Theme.sp(Theme.fontTitle)
        }

        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            visible: page.entries.length === 0
            text: "Not played yet"
            color: Theme.textSecondary
        }

        Column {
            width: parent.width
            spacing: Theme.dp(6)

            Repeater {
                model: page.entries

                Item {
                    required property var modelData

                    width: parent.width
                    height: fact.height

                    Label {
                        width: parent.width / 2 - Theme.dp(20)
                        horizontalAlignment: Text.AlignRight
                        text: parent.modelData.label
                        color: Theme.textSecondary
                        font.pixelSize: Theme.sp(Theme.fontRow)
                    }

                    Label {
                        id: fact

                        x: parent.width / 2 + Theme.dp(18)
                        width: parent.width - x - Theme.dp(96)
                        text: parent.modelData.value
                        font.pixelSize: Theme.sp(Theme.fontRow)
                    }
                }
            }
        }
    }
}
