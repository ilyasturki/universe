import QtQuick
import "../core"
import "../ui"
import "../../kit" as Kit

Kit.ArtworkSlotPage {
    id: page

    grid: grid
    property alias cellIndex: grid.index

    readonly property int columns: aspect > 1.5 ? 4 : 6
    readonly property real gap: Theme.dp(22)
    // Two lines of caption: the key cell's says what a key brings.
    readonly property real captionHeight: Theme.dp(72) * Math.max(1, Theme.textScale)
    readonly property real cellWidth: Math.floor((Math.min(Theme.dp(1600), width - Theme.dp(160 * 2)) - gap * (columns - 1)) / columns)
    readonly property real artHeight: Math.round(cellWidth / aspect)

    PageHeader {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        icon: "album"
        title: page.current ? page.current.label : ""
        subtitle: "Artwork · " + (page.game ? page.game.title : "")
        trailing: page.found
    }

    CellGrid {
        id: grid

        x: Theme.dp(160)
        y: Theme.dp(200)
        height: parent.height - y - Theme.dp(Theme.hintBarHeight) - Theme.dp(20)
        focus: true
        model: page.cells
        columns: page.columns
        cellWidth: page.cellWidth
        cellHeight: page.artHeight + page.captionHeight
        gap: page.gap

        onEscapedLeft: page.shell.play("edge")
        onActivated: page.activate()
        onOptionsRequested: page.options()

        delegate: Item {
            Rectangle {
                id: body
                width: parent.width
                height: page.artHeight
                radius: Theme.dp(4)
                color: entry.kind === "more" || entry.kind === "key" ? Theme.slot : page.slot === "logo" ? Theme.artShade : Theme.thumb
                border.width: entry.kind === "more" || entry.kind === "key" ? 2 : 0
                border.color: Theme.hairline
                opacity: entry.kind === "under" ? 0.6 : 1.0

                Image {
                    anchors.fill: parent
                    source: entry.url
                    fillMode: page.slot === "logo" ? Image.PreserveAspectFit : Image.PreserveAspectCrop
                    asynchronous: true
                    sourceSize.width: 640
                }

                Label {
                    anchors.centerIn: parent
                    visible: entry.kind === "more" || entry.kind === "key"
                    text: "+"
                    font.pixelSize: Theme.sp(Theme.fontTitle)
                    color: Theme.textSecondary
                }
            }

            FocusOutline {
                target: body
                cornerRadius: body.radius
                shown: focused
            }

            Label {
                anchors.top: body.bottom
                anchors.topMargin: Theme.dp(Theme.ringRoom) + Theme.dp(4)
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: entry.caption
                color: entry.kind === "now" && page.picked ? Theme.accent : Theme.textSecondary
                font.pixelSize: Theme.sp(Theme.fontTiny)
                lineHeight: 1.2
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }
        }
    }
}
