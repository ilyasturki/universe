import QtQuick
import "../core"

Item {
    id: preview

    property url picture

    x: parent.width - width - Theme.dp(96)
    y: Theme.dp(230)
    width: Math.min(Theme.dp(420), parent.width * 0.22)
    height: parent.height - y - Theme.dp(180)

    Image {
        anchors.fill: parent
        source: preview.picture
        fillMode: Image.PreserveAspectFit
        verticalAlignment: Image.AlignVCenter
        asynchronous: true
        mipmap: true
        sourceSize.width: 720
    }
}
