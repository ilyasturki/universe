import QtQuick
import "../core"
import "../ui"
import "../../kit" as Kit

// One game's own settings on the console's two columns: its cards left (the game's, then the modules'), their rows right.
Kit.GameSettingsPage {
    id: page

    list: list
    rows: rows
    ownDetails: ({
            favorite: "Kept in the Favourites gamelist of the Game Library.",
            tags: "Comma-separated; each tag is a gamelist in the Game Library."
        })
    readonly property bool strip: true

    Backdrop {
        anchors.fill: parent
    }

    PageTitle {
        id: header
        anchors.left: parent.left
        anchors.right: parent.right
        game: page.game
        title: "Game Settings"
    }

    SectionList {
        id: list

        x: Theme.dp(172)
        y: header.height + Theme.dp(10)
        width: Theme.dp(430)
        height: parent.height - y - Theme.dp(96)
        sections: page.sections
        focus: page.zone === "list"

        onActivated: function (i) {
            page.section = i;
        }
        onPointed: page.zone = "list"
        onEscapedRight: page.toRows()
    }

    SettingsRows {
        id: rows

        shell: page.shell
        x: Theme.dp(672)
        y: header.height + Theme.dp(24)
        width: parent.width - x - Theme.dp(Theme.columnRight + 16)
        height: parent.height - y - Theme.dp(96)
        model: page.content
        focus: page.zone === "rows"

        onActivated: function (index, row) {
            page.activate(index, row);
        }
        onEscapedDown: page.shell.play("edge")
        onPointed: page.zone = "rows"
        onEscapedLeft: page.toList()
    }
}
