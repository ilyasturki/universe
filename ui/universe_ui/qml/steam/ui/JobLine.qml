import QtQuick
import "../core"
import "../../kit" as Kit

Kit.JobLine {
    id: line

    height: shown ? Theme.dp(90) : 0

    Label {
        width: parent.width - (closer.visible ? closer.width + Theme.dp(12) : 0)
        text: line.text
        elide: Text.ElideRight
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: Theme.dp(14)
        font.pixelSize: Theme.sp(Theme.fontSmall)
    }

    Item {
        id: closer
        objectName: "hideJob"

        anchors.right: parent.right
        width: Theme.dp(40)
        height: width
        visible: line.closable

        Glyph {
            anchors.centerIn: parent
            width: Theme.dp(24)
            height: width
            kind: "cross"
        }

        Kit.Touch {
            direct: true
            action: ""
            onPicked: line.closeRequested()
        }
    }

    Rectangle {
        y: Theme.dp(50)
        width: parent.width
        height: Theme.dp(8)
        radius: height / 2
        color: Theme.hairlineSoft

        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: parent.width * line.fraction
            radius: height / 2
            color: Theme.accentStrong

            Behavior on width {
                Ease {
                    duration: Theme.durQuick
                }
            }
        }
    }
}
