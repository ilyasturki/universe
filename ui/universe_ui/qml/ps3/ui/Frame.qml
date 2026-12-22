import QtQuick
import "../core"

// The console's full screen: its name over a hairline at the top, another at the foot, the content between.
Item {
    id: frame

    property string icon: ""
    property string title: ""

    readonly property real contentTop: Theme.dp(200)
    readonly property real contentBottom: height - Theme.dp(200)

    anchors.fill: parent

    XIcon {
        x: Theme.dp(110)
        y: Theme.dp(177) - height / 2
        width: Theme.dp(40)
        height: width
        kind: frame.icon
    }

    Label {
        x: Theme.dp(163)
        y: Theme.dp(177) - height / 2
        width: parent.width - x - Theme.dp(96)
        text: frame.title
        font.pixelSize: Theme.sp(Theme.fontRow)
    }

    Rectangle {
        y: frame.contentTop
        width: parent.width
        height: Math.max(1, Theme.dp(1.5))
        color: Theme.hairline
    }

    Rectangle {
        y: frame.contentBottom
        width: parent.width
        height: Math.max(1, Theme.dp(1.5))
        color: Theme.hairline
    }
}
