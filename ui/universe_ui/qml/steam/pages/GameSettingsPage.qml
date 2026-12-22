import QtQuick
import "../core"
import "../ui"
import "../../kit" as Kit

Kit.GameSettingsPage {
    id: page

    list: list
    rows: rows
    ownDetails: ({
            favorite: "Kept in the Favourites collection of your library.",
            tags: "Comma-separated; each tag is a collection in your library."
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

    SidePanel {
        id: side
        title: page.game ? page.game.title : ""
        subtitle: "Game Settings"
    }

    PaneSwap {
        section: page.section

        Label {
            id: paneTitle
            x: Theme.dp(Theme.paneX)
            y: Theme.dp(Theme.topBarHeight + 33)
            width: parent.width - x - Theme.dp(Theme.paneRight)
            text: page.sections.length > 0 ? page.sections[Math.min(page.section, page.sections.length - 1)].label : ""
            elide: Text.ElideRight
            font.pixelSize: Theme.sp(Theme.fontTitle)
            font.weight: Font.Bold
        }
    }

    SectionList {
        id: list

        x: Theme.dp(Theme.sidebarX)
        y: side.y + side.headHeight
        width: Theme.dp(Theme.sidebarWidth)
        height: side.y + side.height - y
        sections: page.sections
        focus: page.zone === "list"

        onActivated: function (i) {
            page.section = i;
        }
        onPointed: page.zone = "list"
        onEscapedRight: page.toRows()
    }

    PaneSwap {
        section: page.section

        SettingsRows {
            id: rows

            shell: page.shell
            x: Theme.dp(Theme.paneX) - inset
            y: paneTitle.y + paneTitle.height + Theme.dp(32)
            width: parent.width - x - Theme.dp(Theme.paneRight)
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
}
