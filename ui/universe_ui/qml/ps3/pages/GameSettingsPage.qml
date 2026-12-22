import QtQuick
import "../core"
import "../ui"
import "../../kit" as Kit
import "Entries.js" as Entries

// One game's own settings, entered in the cross: the game's cards, then the modules'.
Kit.GameSettingsPage {
    id: page

    list: view.list
    rows: view.rows
    ownDetails: ({
            favorite: "Kept in the Favorites group of the Game column.",
            tags: "Comma-separated; each tag is a group in the Game column."
        })

    function toList() {
        view.back();
    }

    Label {
        x: Theme.dp(96)
        y: Theme.dp(72)
        width: Theme.dp(420)
        text: page.game ? page.game.title : ""
        wrapMode: Text.WordWrap
        maximumLineCount: 3
        font.pixelSize: Theme.sp(Theme.fontRow)
    }

    FormView {
        id: view

        form: page
        icon: "pad"
        picture: page.game ? Entries.picture(page.game) : ""
    }
}
