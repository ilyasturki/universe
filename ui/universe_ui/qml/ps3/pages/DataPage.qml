import QtQuick
import "../core"
import "../sound"
import "../ui"
import "Entries.js" as Entries
import "../../kit" as Kit

Kit.DataPage {
    id: page

    rows: list
    asksOn: 0
    readonly property bool acts: list.acts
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

    readonly property var icons: ({
            retry: "refresh",
            reading: "clock",
            saves_status: "disk",
            saves_folder: "folder",
            cloud_status: "cloud",
            keep_local: "screen",
            keep_cloud: "cloud",
            backup: "down",
            restore: "refresh",
            export: "folder",
            prefix: "chip",
            move: "folder",
            winecfg: "sliders",
            winetricks: "puzzle",
            run: "play",
            kill: "stop",
            reset: "trash",
            install: "disk",
            universe: "camera",
            recordings: "film",
            logs: "book"
        })

    function iconOf(key) {
        return key.indexOf("restore:") === 0 ? "clock" : icons[key] || "";
    }

    Trail {
        icon: "pad"
        picture: page.game ? Entries.picture(page.game) : ""
    }

    Column {
        x: Theme.dp(96)
        y: Theme.dp(72)
        width: Theme.dp(420)
        spacing: Theme.dp(8)

        Label {
            width: parent.width
            text: page.game ? page.game.title : ""
            wrapMode: Text.WordWrap
            maximumLineCount: 3
            font.pixelSize: Theme.sp(Theme.fontRow)
        }

        Label {
            width: parent.width
            text: "Saved Data Utility" + (page.store.total !== "" ? "\n" + page.store.total + " in all" : "")
            wrapMode: Text.WordWrap
            color: Theme.textSecondary
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }
    }

    XRows {
        id: list

        anchors.fill: parent
        shell: page.shell
        focus: true
        entries: model.map(function (r) {
            var e = entryOf(r);
            if (r.heading && r.display)
                e.title += "   " + r.display;
            return e;
        })

        onActivatedRow: (i, row) => page.activate(i, row)
        onEscapedLeft: {
            Sound.play("back");
            page.closeRequested();
        }
    }
}
