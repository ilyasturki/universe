import QtQuick
import "../core"
import "../sound"
import "../ui"
import "../../kit" as Kit

// Add a Game as a column of the cross: a file on this machine, a store, or what Lutris already has.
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
            label: !currentRow || currentRow.heading ? "Enter" : currentRow.action || "Select"
        }
    ]

    Trail {
        icon: "plus"
    }

    TrailCaption {
        title: "Add a Game"
        detail: page.form.busy ? "Reading the Lutris library…" : api.allGames.count === 0 ? "Your first game: a file on this machine, a store, or what Lutris already has." : ""
    }

    XRows {
        id: rows

        anchors.fill: parent
        focus: true
        shell: page.shell
        mark: "plus"
        model: page.content.map(function (r) {
            var icon = ({
                    pick_file: "folder",
                    store: "bag",
                    lutris: "down"
                })[r.key];
            return icon ? Object.assign({}, r, {
                icon: icon
            }) : r;
        })

        onActivatedRow: function (index, row) {
            page.activate(index, row);
        }
        onEscapedLeft: page.closeRequested()
    }
}
