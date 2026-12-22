import QtQuick
import "../core"
import "../ui"
import "../../kit" as Kit

// What the game and its runner wrote during one session, the last lines in view.
Kit.SessionLogPage {
    id: page

    flick: flick
    lineWidth: lines.width
    step: Theme.dp(260)
    textSize: Theme.sp(Theme.fontTiny)
    readonly property bool strip: true
    readonly property var hints: [
        {
            glyph: "LT RT",
            label: "Page"
        },
        {
            glyph: "B",
            label: "Back"
        }
    ]

    Backdrop {
        anchors.fill: parent
    }

    PageTitle {
        id: header
        anchors.left: parent.left
        anchors.right: parent.right
        game: page.game
        title: page.title
        trailing: page.when
    }

    Label {
        anchors.centerIn: parent
        text: page.status
        color: page.store.logError !== "" ? Theme.danger : Theme.textMuted
    }

    Rectangle {
        x: Theme.dp(Theme.edge) - Theme.dp(24)
        y: header.height + Theme.dp(4)
        width: parent.width - x - Theme.dp(Theme.columnRight) + Theme.dp(24)
        height: parent.height - y - Theme.dp(96)
        radius: Theme.dp(Theme.radiusCard)
        color: Qt.rgba(0.04, 0.045, 0.06, 0.72)
        border.width: 1
        border.color: Theme.glassEdge
        visible: flick.visible
    }

    Flickable {
        id: flick

        x: Theme.dp(Theme.edge)
        y: header.height + Theme.dp(4)
        width: parent.width - x - Theme.dp(Theme.columnRight)
        height: parent.height - y - Theme.dp(96)
        contentWidth: width
        contentHeight: lines.height + Theme.dp(48)
        interactive: false
        clip: true
        visible: page.log.length > 0 && !page.store.logLoading

        Behavior on contentY {
            id: scrollEase
            NumberAnimation {
                duration: Theme.durScroll
                easing.type: Easing.OutCubic
            }
        }

        Column {
            id: lines
            y: Theme.dp(24)
            width: flick.width - Theme.dp(24)
            spacing: Theme.dp(6)

            Repeater {
                model: page.log

                Row {
                    width: lines.width
                    spacing: Theme.dp(16)

                    Label {
                        width: Theme.sp(110)
                        text: modelData.time
                        color: Theme.textMuted
                        font.family: "monospace"
                        font.pixelSize: Theme.sp(Theme.fontTiny)
                    }

                    Label {
                        width: page.sourceWidth
                        text: modelData.source
                        color: modelData.error ? Theme.danger : modelData.warning ? "#f0a64a" : Theme.textSecondary
                        font.family: "monospace"
                        font.pixelSize: Theme.sp(Theme.fontTiny)
                        elide: Text.ElideRight
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: Theme.dp(14)
                    }

                    Label {
                        width: parent.width - Theme.sp(110) - Theme.dp(32) - page.sourceWidth
                        text: modelData.message
                        color: modelData.error ? Theme.danger : Theme.text
                        font.family: "monospace"
                        font.pixelSize: Theme.sp(Theme.fontTiny)
                        wrapMode: Text.WrapAnywhere
                    }
                }
            }
        }
    }

    Kit.Swipe {
        flickable: flick
        ease: scrollEase
    }

    Scrollbar {
        anchors.left: flick.right
        anchors.leftMargin: Theme.dp(20)
        anchors.top: flick.top
        anchors.bottom: flick.bottom
        flickable: flick
    }
}
