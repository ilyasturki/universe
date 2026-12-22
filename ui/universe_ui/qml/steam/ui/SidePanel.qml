import QtQuick
import "../core"

// The column a settings screen keeps its sections in, on the left edge, the ground of the pane to its right.
Item {
    id: panel

    property string title: ""
    property string subtitle: ""
    readonly property real headHeight: Theme.dp(Theme.topBarHeight) + (head.visible ? head.height + Theme.dp(36) : Theme.dp(8))

    width: parent.width
    height: parent.height - Theme.dp(Theme.hintBarHeight)

    Rectangle {
        x: Theme.dp(Theme.sidebarWidth)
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

        x: Theme.dp(34)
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
