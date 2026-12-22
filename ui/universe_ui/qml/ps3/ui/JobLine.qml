import QtQuick
import "../core"
import "../../kit" as Kit

// A job under way, at the top left: clear of the column, whose items pass above and below the cursor.
Kit.JobLine {
    id: line

    height: shown ? Theme.dp(96) : 0

    Label {
        id: label

        width: parent.width - (closer.visible ? closer.width + Theme.dp(12) : 0)
        text: line.text
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: Theme.dp(14)
        font.pixelSize: Theme.sp(Theme.fontSmall)
    }

    Item {
        id: closer
        objectName: "hideJob"

        anchors.right: parent.right
        anchors.verticalCenter: label.verticalCenter
        width: Theme.dp(44)
        height: width
        visible: line.closable

        Label {
            anchors.centerIn: parent
            text: "✕"
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Kit.Touch {
            direct: true
            action: ""
            onPicked: line.closeRequested()
        }
    }

    Rectangle {
        anchors.top: label.bottom
        anchors.topMargin: Theme.dp(8)
        width: parent.width
        height: Theme.dp(8)
        radius: height / 2
        color: Theme.well

        Rectangle {
            width: parent.width * line.fraction
            height: parent.height
            radius: height / 2
            color: line.job && line.job.ok === false ? Theme.danger : Theme.text
        }
    }
}
