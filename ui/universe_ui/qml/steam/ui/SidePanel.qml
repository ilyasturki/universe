import QtQuick
import "../core"

// The darker column a settings screen keeps its sections in, under the status bar.
Rectangle {
    id: panel

    property string title: ""
    property string subtitle: ""
    readonly property real headHeight: head.visible ? head.height + Theme.dp(36) : Theme.dp(8)

    y: Theme.dp(Theme.topBarHeight)
    width: Theme.dp(Theme.sidebarWidth)
    height: parent.height - y - Theme.dp(Theme.hintBarHeight)
    color: Theme.bar

    Column {
        id: head

        x: Theme.dp(34)
        y: Theme.dp(20)
        width: parent.width - x * 2
        visible: panel.title !== ""
        spacing: Theme.dp(4)

        Label {
            width: parent.width
            visible: panel.subtitle !== ""
            text: panel.subtitle.toUpperCase()
            color: Theme.textMuted
            elide: Text.ElideRight
            font.pixelSize: Theme.sp(Theme.fontTiny)
            font.weight: Font.ExtraBold
            font.letterSpacing: Theme.dp(1)
        }

        Label {
            width: parent.width
            text: panel.title
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
            font.weight: Font.Bold
        }
    }
}
