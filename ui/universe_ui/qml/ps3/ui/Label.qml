import QtQuick
import "../core"

Text {
    property bool bold: false

    color: Theme.text
    font.family: bold ? Theme.mediumFamily : Theme.family
    font.pixelSize: Theme.sp(Theme.fontBody)
    textFormat: Text.PlainText
    elide: Text.ElideRight
    style: Text.Raised
    styleColor: "#59000000"
}
