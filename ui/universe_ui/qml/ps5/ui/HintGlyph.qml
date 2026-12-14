import QtQuick
import "../core"
import "../../ui" as Pad
import "../../ui/PadNames.js" as Names

Item {
    id: root
    objectName: "hintGlyph"

    property string glyph: "A"
    property real unit: Theme.dp(34)
    property color fill: Theme.text
    property color ink: Theme.onLight
    property bool dim: false

    readonly property string family: Theme.padFamily
    readonly property string slot: Names.hintSlot(glyph, family)
    readonly property bool cross: slot.indexOf("dpad") === 0

    readonly property string keyName: glyph === "dpad" ? "↑↓←→" : (api.keys.labels[glyph] || "")
    readonly property bool keyed: api.keys.mode !== "pad" && keyName !== ""

    implicitWidth: keyed ? cap.width : Math.max(unit, back.implicitWidth)
    implicitHeight: unit
    opacity: dim ? 0.35 : 1.0

    Rectangle {
        id: cap

        anchors.centerIn: parent
        visible: root.keyed
        width: Math.max(root.unit, capText.implicitWidth + root.unit * 0.6)
        height: root.unit * 0.86
        radius: root.unit * 0.22
        color: "transparent"
        border.width: Math.max(1, root.unit * 0.05)
        border.color: root.fill

        Text {
            id: capText

            anchors.centerIn: parent
            text: root.keyName
            color: root.fill
            font.family: Theme.boldFamily
            font.weight: Font.DemiBold
            font.pixelSize: root.unit * 0.5
        }
    }

    Pad.PadGlyph {
        id: back

        anchors.centerIn: parent
        visible: !root.keyed
        unit: root.unit
        family: root.family
        slot: root.slot
        ink: root.cross ? root.fill : root.ink
        variant: "o"
    }

    Pad.PadGlyph {
        anchors.centerIn: parent
        visible: !root.cross && !root.keyed
        unit: root.unit
        family: root.family
        slot: root.slot
        ink: root.fill
        variant: "f"
    }
}
