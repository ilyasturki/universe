import QtQuick
import "../core"

Rectangle {
    id: hint

    property string text: "Switch Tabs"

    objectName: "tabHint"
    anchors.right: parent.right
    anchors.rightMargin: Theme.dp(46)
    anchors.bottom: parent.bottom
    anchors.bottomMargin: Theme.dp(26)
    width: row.implicitWidth + Theme.dp(28)
    height: Theme.dp(52)
    radius: Theme.dp(6)
    color: Qt.rgba(0, 0, 0, 0.45)

    Row {
        id: row

        anchors.centerIn: parent
        spacing: Theme.dp(8)

        HintGlyph {
            anchors.verticalCenter: parent.verticalCenter
            glyph: "LB"
            unit: Theme.dp(30)
        }

        Label {
            anchors.verticalCenter: parent.verticalCenter
            text: "/"
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        HintGlyph {
            anchors.verticalCenter: parent.verticalCenter
            glyph: "RB"
            unit: Theme.dp(30)
        }

        Label {
            anchors.verticalCenter: parent.verticalCenter
            leftPadding: Theme.dp(6)
            text: hint.text
            bold: true
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }
    }
}
