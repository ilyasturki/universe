import QtQuick
import "../core"
import "../ui"
import "../../kit" as Kit

// One slot's choices: what shows now, the default under a pick of yours, then the stores' and catalogues' candidates; A uses one.
Kit.ArtworkSlotPage {
    id: page

    grid: grid
    property alias cellIndex: grid.index
    usesFromOptions: true
    readonly property bool strip: true

    readonly property int columns: aspect > 1.5 ? 4 : aspect > 0.9 ? 6 : 7
    readonly property real gap: Theme.dp(24)
    // Two lines of caption: the key cell's says what a key brings.
    readonly property real captionHeight: Theme.dp(72)
    readonly property real cellWidth: Math.floor((width - Theme.dp(Theme.edge + Theme.columnRight) - gap * (columns - 1)) / columns)
    readonly property real artHeight: Math.round(cellWidth / aspect)

    Backdrop {
        anchors.fill: parent
    }

    PageTitle {
        id: header
        anchors.left: parent.left
        anchors.right: parent.right
        game: page.game
        title: page.current ? page.current.label : "Artwork"
        trailing: page.found
    }

    Label {
        anchors.centerIn: grid
        visible: page.cells.length <= 1 && !page.form.candidatesBusy
        text: "Nothing else for this slot."
        color: Theme.textMuted
        font.pixelSize: Theme.sp(Theme.fontSmall)
    }

    GameCellGrid {
        id: grid

        x: Theme.dp(Theme.edge)
        y: header.height + Theme.dp(20)
        height: parent.height - y - Theme.dp(90)
        focus: true
        model: page.cells
        columns: page.columns
        cellWidth: page.cellWidth
        cellHeight: page.artHeight + page.captionHeight
        gap: page.gap

        onEscapedLeft: page.shell.play("edge")
        onEscapedUp: page.shell.play("edge")
        onActivated: page.activate()
        onOptionsRequested: page.options()

        delegate: Item {
            Rectangle {
                id: body
                width: parent.width
                height: page.artHeight
                radius: Theme.dp(8)
                readonly property bool action: entry.kind === "more" || entry.kind === "key"
                color: action ? Qt.rgba(1, 1, 1, 0.06) : page.slot === "logo" ? Qt.rgba(0.2, 0.22, 0.27, 0.9) : Qt.rgba(0.06, 0.07, 0.09, 0.9)
                border.width: action ? Theme.dp(2) : 1
                border.color: action ? Qt.rgba(1, 1, 1, 0.18) : Theme.glassEdge
                opacity: entry.kind === "under" ? 0.6 : 1.0
                clip: true

                Image {
                    anchors.fill: parent
                    anchors.margins: page.slot === "logo" ? Theme.dp(10) : 1
                    source: entry.url
                    fillMode: page.slot === "logo" ? Image.PreserveAspectFit : Image.PreserveAspectCrop
                    asynchronous: true
                    sourceSize.width: 640
                }

                Glyph {
                    anchors.centerIn: parent
                    visible: body.action
                    width: Theme.dp(44)
                    height: width
                    kind: "plus"
                    tint: Theme.textSecondary
                }
            }

            Rectangle {
                anchors.right: body.right
                anchors.top: body.top
                anchors.margins: Theme.dp(10)
                width: nowText.implicitWidth + Theme.dp(18)
                height: nowText.implicitHeight + Theme.dp(8)
                radius: Theme.dp(4)
                visible: entry.kind === "now"
                color: page.picked ? Theme.accent : Qt.rgba(0, 0, 0, 0.6)

                Label {
                    id: nowText
                    anchors.centerIn: parent
                    text: page.picked ? "Your pick" : "Shown"
                    font.pixelSize: Theme.sp(Theme.fontTiny)
                }
            }

            FocusFrame {
                target: body
                shown: focused
                radius: body.radius
                gap: Theme.dp(3)
                line: Theme.dp(3)
            }

            Label {
                anchors.top: body.bottom
                anchors.topMargin: Theme.dp(10)
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: entry.caption
                color: entry.kind === "now" && page.picked ? Theme.accent : Theme.textSecondary
                font.pixelSize: Theme.sp(Theme.fontTiny)
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }
        }
    }
}
