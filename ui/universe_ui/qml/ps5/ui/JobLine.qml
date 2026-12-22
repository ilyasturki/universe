import QtQuick
import "../core"
import "../../kit" as Kit

Kit.JobLine {
    id: line

    height: shown ? Theme.dp(78) : 0

    Label {
        id: label

        width: parent.width - (closer.visible ? closer.width + Theme.dp(12) : 0)
        text: line.text
        elide: Text.ElideRight
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: Theme.dp(14)
        color: Theme.textSecondary
        font.pixelSize: Theme.sp(Theme.fontSmall)
    }

    Item {
        id: closer
        objectName: "hideJob"

        anchors.right: parent.right
        anchors.verticalCenter: label.verticalCenter
        width: Theme.dp(40)
        height: width
        visible: line.closable

        Glyph {
            anchors.centerIn: parent
            width: Theme.dp(24)
            height: width
            kind: "cross"
            tint: Theme.textSecondary
        }

        Kit.Touch {
            direct: true
            action: ""
            onPicked: line.closeRequested()
        }
    }

    Rectangle {
        y: Theme.dp(44)
        width: parent.width
        height: Theme.dp(6)
        radius: height / 2
        color: Qt.rgba(1, 1, 1, 0.14)

        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: parent.width * line.fraction
            radius: height / 2
            color: line.job && line.job.ok === false ? Theme.danger : Theme.accent

            Behavior on width {
                NumberAnimation {
                    duration: Theme.durScroll
                    easing.type: Easing.OutCubic
                }
            }
        }
    }
}
