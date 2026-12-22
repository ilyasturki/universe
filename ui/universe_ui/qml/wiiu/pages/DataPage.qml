import QtQuick
import "../core"
import "../ui"
import "../../kit" as Kit

Kit.DataPage {
    id: page

    rows: list
    readonly property var hints: [
        {
            glyph: "B",
            label: "Back"
        },
        {
            glyph: "A",
            label: "OK"
        }
    ]

    PageHeader {
        id: header
        tone: Theme.barGrey
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        title: "Data Management"
        subtitle: page.game ? page.game.title : ""
        trailing: page.store.total
    }

    SettingsRows {
        id: list

        x: Theme.dp(530)
        y: Theme.dp(226)
        width: Math.min(Theme.dp(1150), parent.width - x - Theme.dp(240))
        height: parent.height - y - Theme.dp(Theme.hintBarHeight) - Theme.dp(20)
        focus: true
        shell: page.shell

        onActivated: function (index, row) {
            page.activate(index, row);
        }
        onEscapedLeft: page.shell.play("edge")
    }
}
