import QtQuick
import "../../core" as Base
import "../core"

// The console's notification: a dark box top right, an icon and one line.
Item {
    id: toast

    readonly property bool shown: Base.Notices.current !== null
    readonly property string icon: {
        var key = Base.Notices.current ? String(Base.Notices.current.key || "") : "";
        return Base.Notices.error ? "info" : key === "stop" ? "pad" : key === "power" ? "power" : key === "bolt" ? "info" : key.indexOf("journal") === 0 ? "book" : key === "shot" ? "camera" : "bell";
    }

    x: parent ? parent.width - width - Theme.dp(60) : 0
    y: Theme.dp(150)
    width: Math.min(row.implicitWidth + Theme.dp(48), parent ? parent.width - Theme.dp(200) : 0)
    height: Theme.dp(76)
    opacity: shown ? 1.0 : 0.0
    visible: opacity > 0.01

    Behavior on opacity {
        NumberAnimation {
            duration: Theme.durFade
            easing.type: Easing.OutCubic
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: Theme.dp(8)
        color: Theme.alpha(Theme.panel, 0.92)
        border.width: Theme.dp(2)
        border.color: Base.Notices.error ? Theme.alpha(Theme.danger, 0.8) : Theme.hairline
    }

    Row {
        id: row

        anchors.left: parent.left
        anchors.leftMargin: Theme.dp(24)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.dp(18)

        XIcon {
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.dp(34)
            height: width
            kind: toast.icon
        }

        Label {
            objectName: "notice"
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, (toast.parent ? toast.parent.width : 1920) - Theme.dp(360))
            text: Base.Notices.text
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }
    }
}
