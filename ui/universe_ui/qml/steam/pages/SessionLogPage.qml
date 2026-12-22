import QtQuick
import "../core"
import "../ui"
import "../../kit" as Kit

Kit.SessionLogPage {
    id: page

    flick: flick
    step: Theme.dp(260)
    textSize: Theme.sp(Theme.fontTiny)
    readonly property var hints: [
        {
            glyph: "B",
            label: "Back"
        }
    ]

    readonly property real columnX: Theme.dp(Theme.textScale > 1 ? 180 : 253)
    readonly property real columnWidth: Math.min(Theme.dp(1667 - 253), page.width - columnX * 2)

    PageHeader {
        id: header
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        title: page.title
        subtitle: page.game ? page.game.title : ""
        trailing: page.when
    }

    Label {
        anchors.centerIn: parent
        text: page.status
        color: Theme.textMuted
    }

    Flickable {
        id: flick

        x: page.columnX
        anchors.top: header.bottom
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.dp(Theme.hintBarHeight)
        width: page.columnWidth
        contentWidth: width
        contentHeight: lines.height + Theme.dp(96)
        interactive: false
        clip: true
        visible: page.log.length > 0 && !page.store.logLoading

        Behavior on contentY {
            id: scrollEase
            Ease {}
        }

        Column {
            id: lines
            y: Theme.dp(48)
            width: flick.width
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
                        color: modelData.error ? Theme.danger : modelData.warning ? Theme.barOrange : Theme.textSecondary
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
        anchors.right: parent.right
        anchors.rightMargin: Theme.dp(60)
        anchors.top: flick.top
        anchors.bottom: flick.bottom
        flickable: flick
    }
}
