import QtQuick
import "../core"
import "../../kit" as Kit

// The console has no legend: the way back is a white tab in the bottom left corner, the other actions pills on the right.
Item {
    id: bar

    property var hints: []
    property string key: ""
    property bool hairline: false
    property color ink: Theme.text
    property color muted: Theme.textDisabled
    property color glyphFill: Theme.glyphFill
    property color glyphInk: Theme.glyphInk
    property color plate: "white"
    property color plateEdge: Theme.hairline

    implicitHeight: Theme.dp(Theme.hintBarHeight)

    onHintsChanged: {
        var k = JSON.stringify(hints);
        if (k !== key) {
            key = k;
            back.model = hints.filter(function (h) {
                return h.glyph === "B";
            });
            rep.model = hints.filter(function (h) {
                return h.glyph !== "B";
            });
        }
    }

    component Chip: Row {
        property var hint: ({})

        spacing: Theme.dp(14)

        Repeater {
            model: String(hint.glyph || "").split(" ")

            HintGlyph {
                anchors.verticalCenter: parent.verticalCenter
                glyph: modelData
                unit: Theme.dp(38)
                dim: hint.dim === true
                fill: bar.glyphFill
                ink: bar.glyphInk

                // One glyph alone is the whole tab's or pill's tap.
                Kit.HintTouch {
                    anchors.topMargin: -Theme.dp(14)
                    anchors.bottomMargin: -Theme.dp(14)
                    glyph: String(hint.glyph).indexOf(" ") > 0 ? modelData : ""
                }
            }
        }

        Label {
            anchors.verticalCenter: parent.verticalCenter
            text: hint.label || ""
            color: hint.dim === true ? bar.muted : bar.ink
        }
    }

    readonly property real tabWidth: back.count > 0 && back.itemAt(0) ? back.itemAt(0).width : 0

    Repeater {
        id: back

        Item {
            id: tab

            // The console's way back is its arrow alone; another word (Cancel) is spelt out.
            readonly property bool arrow: modelData.label === "Back"

            anchors.bottom: parent.bottom
            width: arrow ? Theme.dp(236) : chip.width + Theme.dp(120)
            height: parent.height - Theme.dp(6)

            Accessible.role: Accessible.StaticText
            Accessible.name: modelData.label

            Rectangle {
                x: -radius
                width: parent.width + radius
                height: parent.height + radius
                radius: parent.height * 0.95
                color: bar.plate
                border.width: Theme.dp(2)
                border.color: bar.plateEdge
            }

            Image {
                visible: tab.arrow
                x: Theme.dp(34)
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: Theme.dp(6)
                width: Theme.dp(72)
                height: width
                source: Qt.resolvedUrl("../assets/icons/back.svg")
                sourceSize: Qt.size(144, 144)
                mipmap: true
            }

            HintGlyph {
                visible: tab.arrow
                x: Theme.dp(128)
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: Theme.dp(10)
                glyph: modelData.glyph
                unit: Theme.dp(38)
                dim: modelData.dim === true
                fill: bar.glyphFill
                ink: bar.glyphInk
            }

            Chip {
                id: chip
                visible: !tab.arrow
                x: Theme.dp(44)
                anchors.verticalCenter: parent.verticalCenter
                hint: modelData
            }

            Kit.HintTouch {
                glyph: modelData.glyph
                of: modelData
            }
        }
    }

    Row {
        anchors.right: parent.right
        anchors.rightMargin: Theme.dp(48)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.dp(18)

        Repeater {
            id: rep

            Rectangle {
                width: pill.width + Theme.dp(48)
                height: Theme.dp(62)
                radius: height / 2
                color: Qt.alpha(bar.plate, bar.plate.a * 0.92)
                border.width: Theme.dp(2)
                border.color: bar.plateEdge

                Chip {
                    id: pill
                    anchors.centerIn: parent
                    hint: modelData
                }

                Kit.HintTouch {
                    glyph: modelData.glyph
                    of: modelData
                }
            }
        }
    }
}
