import QtQuick
import "../core"

// The column a settings screen keeps its sections in, the darker gutter to its left, the ground of the pane to its right.
Item {
    id: panel

    property string title: ""
    property string subtitle: ""
    readonly property real headHeight: Theme.dp(Theme.topBarHeight) + (head.visible ? head.height + Theme.dp(36) : Theme.dp(8))

    width: parent.width
    height: parent.height - Theme.dp(Theme.hintBarHeight)

    Rectangle {
        width: Theme.dp(Theme.sidebarX)
        height: parent.height
        color: Theme.gutter
    }

    Rectangle {
        x: Theme.dp(Theme.sidebarX + Theme.sidebarWidth)
        width: parent.width - x
        height: parent.height
        gradient: Gradient {
            GradientStop {
                position: 0
                color: "#070b0f"
            }
            GradientStop {
                position: 1
                color: "#0c121a"
            }
        }
    }

    Rectangle {
        x: Theme.dp(Theme.sidebarX)
        width: Theme.dp(Theme.sidebarWidth)
        height: parent.height
        gradient: Gradient {
            GradientStop {
                position: 0
                color: "#202428"
            }
            GradientStop {
                position: 1
                color: "#272b31"
            }
        }
    }

    Column {
        id: head

        x: Theme.dp(Theme.sidebarX + 34)
        y: Theme.dp(Theme.topBarHeight + 20)
        width: Theme.dp(Theme.sidebarWidth - 68)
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
