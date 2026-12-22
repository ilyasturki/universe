import QtQuick
import "../core"
import "../ui"
import "../../kit" as Kit

Kit.GameSettingsPage {
    id: page

    paged: false
    list: list
    rows: rows
    ownDetails: ({
            favorite: "Kept in the Favourites group of All Software.",
            tags: "Comma-separated; each tag is a group in All Software."
        })

    function moreHints() {
        return [
            {
                glyph: "Start",
                label: "Options",
                dim: optionItems().length === 0
            }
        ];
    }

    PageHeader {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        game: page.game
        title: page.game ? page.game.title : ""
        subtitle: "Game Settings"
    }

    SectionList {
        id: list

        x: Theme.dp(130)
        y: header.height + Theme.dp(20)
        width: Theme.dp(470)
        height: parent.height - y - Theme.dp(Theme.hintBarHeight)
        sections: page.sections
        focus: page.zone === "list"

        onActivated: function (i) {
            page.section = i;
        }
        onPointed: page.zone = "list"
        onEscapedRight: page.toRows()
    }

    Rectangle {
        x: Theme.dp(639)
        y: header.height + Theme.dp(20)
        width: 1
        height: parent.height - y - Theme.dp(Theme.hintBarHeight) - Theme.dp(20)
        color: Theme.hairline
    }

    SettingsRows {
        id: rows

        shell: page.shell
        x: Theme.dp(705)
        y: header.height + Theme.dp(64)
        width: parent.width - x - Theme.dp(Theme.columnRight)
        height: parent.height - y - Theme.dp(Theme.hintBarHeight) - Theme.dp(20)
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
