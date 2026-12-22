import QtQuick
import "../ui" as Pad
import "../ui/PadNames.js" as Names

// `fill` and `ink` are the key's two colours, `face` its label's font. None is required: a delegate with a required property loses its modelData.
Item {
    id: root

    objectName: "hintGlyph"

    property string glyph: "A"
    property real unit: 42
    property color fill: "white"
    property color ink: "black"
    property font face
    property bool dim: false
    property string family: api.screens.controller.family

    readonly property string slot: Names.hintSlot(glyph, family)
    readonly property bool cross: slot.indexOf("dpad") === 0

    readonly property string keyName: glyph === "dpad" ? "↑↓←→" : (api.keys.labels[glyph] || (glyph === "Tab" ? glyph : ""))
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
            font.family: root.face.family
            font.weight: root.face.weight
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
