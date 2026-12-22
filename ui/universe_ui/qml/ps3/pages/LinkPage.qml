import QtQuick
import "../core"
import "../ui"
import "../../ui" as Base

// A search no browser here can open: its address as a QR code, on the console's full screen.
FocusScope {
    id: page

    objectName: "linkPage"
    property var shell: null
    property var args: ({})
    readonly property var hints: [
        {
            glyph: "B",
            label: "Back"
        }
    ]
    readonly property var game: args && args.gameId ? api.allGames.byId(args.gameId) : null
    readonly property var site: args && args.site ? args.site : ({})

    signal closeRequested

    focus: true

    Frame {
        id: frame

        icon: "globe"
        title: "Search on " + (page.site.label || "")
    }

    Column {
        x: Theme.dp(160)
        y: frame.contentTop + Theme.dp(24)
        width: parent.width - 2 * x
        spacing: Theme.dp(18)

        Label {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: page.game ? page.game.title : ""
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            font.pixelSize: Theme.sp(Theme.fontTitle)
        }

        Label {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: "There is no browser here. Scan this with your phone to search on " + (page.site.label || "") + "."
            wrapMode: Text.WordWrap
        }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            width: Theme.dp(320)
            height: width
            color: "#ffffff"

            Base.QrCode {
                objectName: "linkQr"
                anchors.fill: parent
                anchors.margins: Theme.dp(12)
                matrix: api.screens.links.matrix(page.site.url || "")
                Accessible.role: Accessible.Graphic
                Accessible.name: "QR code of the search link"
            }
        }

        Label {
            objectName: "linkUrl"
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: page.site.url || ""
            color: Theme.textSecondary
            wrapMode: Text.WrapAnywhere
            maximumLineCount: 3
            elide: Text.ElideRight
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }
    }
}
