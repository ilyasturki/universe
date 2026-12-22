import QtQuick
import "../core"

// The console sets Latin text in two weights only, SST Light and SST Bold.
Text {
    textFormat: Text.PlainText
    property bool bold: false

    color: Theme.text
    font.family: Theme.face(text, bold)
    font.weight: bold ? Font.DemiBold : Font.Light
    font.pixelSize: Theme.sp(Theme.fontBody)
}
