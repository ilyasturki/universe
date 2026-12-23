import QtQuick
import "../core"
import "../../kit" as Kit

// The way out for a finger or the mouse, over the pages that show no hints.
Rectangle {
    id: hint

    objectName: "backHint"
    width: row.implicitWidth + Theme.dp(36)
    height: Theme.dp(68)
    radius: Theme.dp(6)
    color: Qt.rgba(0, 0, 0, 0.72)

    Row {
        id: row

        anchors.centerIn: parent
        spacing: Theme.dp(12)

        HintGlyph {
            anchors.verticalCenter: parent.verticalCenter
            glyph: "B"
        }

        Label {
            anchors.verticalCenter: parent.verticalCenter
            text: "Back"
            bold: true
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }
    }

    Kit.HintTouch {
        glyph: "B"
    }
}
