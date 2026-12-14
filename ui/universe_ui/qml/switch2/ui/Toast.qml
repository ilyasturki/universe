import QtQuick
import "../../core" as Base
import "../core"

Item {
    id: toast

    readonly property bool shown: Base.Notices.current !== null

    // Clear of the profile avatar, which sits at the top left.
    x: Theme.dp(200)
    y: shown ? Theme.dp(40) : -height
    width: Math.min(label.implicitWidth + label.anchors.margins * 2, parent ? parent.width - Theme.dp(200) - Theme.dp(72) : 0)
    height: Theme.dp(84)
    visible: y > -height + 1

    Behavior on y {
        Ease {}
    }

    Rectangle {
        anchors.fill: parent
        radius: Theme.dp(8)
        color: Theme.card
        border.width: 1
        border.color: Base.Notices.error ? Theme.danger : Theme.hairline
    }

    Rectangle {
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.margins: 1
        width: Theme.dp(6)
        radius: Theme.dp(2)
        color: Theme.danger
        visible: Base.Notices.error
    }

    Label {
        id: label
        objectName: "notice"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: Theme.dp(32)
        anchors.verticalCenter: parent.verticalCenter
        text: Base.Notices.text
        font.pixelSize: Theme.sp(Theme.fontSmall)
        elide: Text.ElideRight
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: Theme.dp(14)
    }
}
