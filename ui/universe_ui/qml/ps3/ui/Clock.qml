import QtQuick
import "../core"
import "../../ui" as Base

// The date and time in their glass strip, top right, running off the screen's edge.
Item {
    id: clock

    property bool journal: false

    x: parent.width - Theme.dp(591)
    y: Theme.dp(74)
    width: Theme.dp(591)
    height: Theme.dp(58)

    Rectangle {
        anchors.fill: parent
        anchors.rightMargin: -Theme.dp(8)
        radius: Theme.dp(6)
        border.width: Theme.dp(2)
        border.color: Qt.rgba(1, 1, 1, 0.3)
        gradient: Gradient {
            GradientStop {
                position: 0
                color: Qt.rgba(1, 1, 1, 0.12)
            }
            GradientStop {
                position: 1
                color: Qt.rgba(1, 1, 1, 0.02)
            }
        }
    }

    Loader {
        active: clock.journal
        anchors.right: time.left
        anchors.rightMargin: Theme.dp(18)
        anchors.verticalCenter: parent.verticalCenter
        sourceComponent: Base.JournalMark {
            width: Theme.dp(30)
            tint: Theme.textSecondary
        }
    }

    Label {
        id: time

        anchors.right: face.left
        anchors.rightMargin: Theme.dp(12)
        anchors.verticalCenter: parent.verticalCenter
        text: Theme.date + " " + Theme.clock
        font.pixelSize: Theme.sp(27)
    }

    XIcon {
        id: face

        anchors.right: parent.right
        anchors.rightMargin: Theme.dp(112)
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.dp(36)
        height: width
        kind: "clock"
    }
}
