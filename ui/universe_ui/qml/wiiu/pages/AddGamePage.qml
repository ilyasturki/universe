import QtQuick
import "../core"
import "../ui"
import "../../kit" as Kit

Kit.AddGamePage {
    id: page

    rows: rows
    readonly property var hints: [
        {
            glyph: "B",
            label: "Back"
        },
        {
            glyph: "A",
            label: !currentRow || currentRow.heading ? "OK" : currentRow.action || "Select"
        }
    ]

    PageHeader {
        id: header
        tone: Theme.barGreen
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        icon: "plus"
        title: "Add a game"
        subtitle: api.allGames.count === 0 ? "Your first game" : "Library"
    }

    Label {
        id: intro
        x: Theme.dp(120)
        y: header.height + Theme.dp(24)
        width: parent.width - x - Theme.dp(120)
        text: page.form.busy ? "Reading the Lutris library…" : "A file on this machine, a store, or what Lutris already has."
        color: Theme.textSecondary
        elide: Text.ElideRight
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: Theme.dp(14)
        font.pixelSize: Theme.sp(Theme.fontSmall)
    }

    SettingsRows {
        id: rows

        shell: page.shell
        x: Theme.dp(120)
        y: Math.max(header.height + Theme.dp(84), intro.y + intro.height + Theme.dp(28))
        width: parent.width - x - Theme.dp(120)
        height: parent.height - y - Theme.dp(Theme.hintBarHeight) - Theme.dp(20)
        model: page.content
        focus: true

        onActivated: function (index, row) {
            page.activate(index, row);
        }
        onEscapedLeft: page.shell.play("edge")
        onEscapedDown: page.shell.play("edge")
    }
}
