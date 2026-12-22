import QtQuick
import "../core"
import "../ui"
import "../../kit" as Kit

Kit.DataPage {
    id: page

    rows: list
    asksOn: 0
    readonly property var hints: []
    readonly property bool strip: false

    readonly property var icons: ({
            retry: "refresh",
            saves_status: "file",
            saves_folder: "folder",
            cloud_status: "cloud",
            keep_local: "display",
            keep_cloud: "cloud",
            backup: "download",
            restore: "restart",
            export: "folder",
            prefix: "cube",
            move: "folder",
            winecfg: "sliders",
            winetricks: "puzzle",
            run: "play",
            kill: "stop",
            reset: "trash",
            install: "storage",
            universe: "image",
            recordings: "film",
            logs: "terminal"
        })

    function iconOf(key) {
        return key.indexOf("restore:") === 0 ? "clock" : icons[key] || "";
    }

    Backdrop {
        anchors.fill: parent
    }

    PageTitle {
        id: header
        anchors.left: parent.left
        anchors.right: parent.right
        game: page.game
        title: "Saved Data and Storage"
        trailing: page.store.total
    }

    SettingsRows {
        id: list

        shell: page.shell
        x: Theme.dp(Theme.edge)
        y: header.height + Theme.dp(20)
        width: parent.width - x - Theme.dp(Theme.columnRight + 16)
        height: parent.height - y - Theme.dp(40)
        focus: true

        onActivated: function (index, row) {
            page.activate(index, row);
        }
        onEscapedLeft: page.shell.play("edge")
        onEscapedDown: page.shell.play("edge")
    }
}
