import QtQuick
import "../core"
import "../../kit" as Kit

// The black footer: MENU on the left, the screen's own actions on the right, in capitals.
Rectangle {
    id: bar

    property var hints: []
    property string key: ""
    property bool hairline: false
    // What the left button opens; empty where no menu opens.
    property string menuLabel: "Menu"
    property color ink: Theme.text
    property color muted: Theme.textDisabled
    property color glyphFill: Theme.glyphFill
    property color glyphInk: Theme.glyphInk
    readonly property real textSize: Theme.sp(Theme.fontTab)

    signal menuTapped

    implicitHeight: Theme.dp(Theme.hintBarHeight)
    color: Theme.footer

    onHintsChanged: {
        var k = JSON.stringify(hints);
        if (k !== key) {
            key = k;
            rep.model = ordered(hints);
        }
    }

    // Steam's footer always ends on A then B.
    function ordered(list) {
        var rank = function (h) {
            return h.glyph === "A" ? 1 : h.glyph === "B" ? 2 : 0;
        };
        return list.slice().sort(function (a, b) {
            return rank(a) - rank(b);
        });
    }

    Item {
        anchors.left: parent.left
        anchors.leftMargin: Theme.dp(Theme.edgeMargin)
        anchors.verticalCenter: parent.verticalCenter
        width: menuRow.width
        height: bar.height
        visible: bar.menuLabel !== ""

        Row {
            id: menuRow
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.dp(12)

            HintGlyph {
                anchors.verticalCenter: parent.verticalCenter
                glyph: "guide"
                visible: api.keys.mode === "pad"
                unit: Theme.dp(31)
                fill: bar.glyphFill
                ink: bar.glyphInk
            }

            Label {
                anchors.verticalCenter: parent.verticalCenter
                text: bar.menuLabel.toUpperCase()
                color: bar.ink
                font.pixelSize: bar.textSize
                font.weight: Font.Bold
                font.letterSpacing: Theme.dp(1)
            }
        }

        Kit.Touch {
            direct: true
            action: ""
            onPicked: bar.menuTapped()
        }
    }

    Row {
        anchors.right: parent.right
        anchors.rightMargin: Theme.dp(44)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.dp(34)

        Repeater {
            id: rep

            Row {
                spacing: Theme.dp(12)

                readonly property var hint: modelData

                Repeater {
                    model: String(hint.glyph).split(" ")

                    HintGlyph {
                        anchors.verticalCenter: parent.verticalCenter
                        glyph: modelData
                        unit: Theme.dp(31)
                        dim: hint.dim === true
                        fill: bar.glyphFill
                        ink: bar.glyphInk

                        Kit.HintTouch {
                            anchors.topMargin: -Theme.dp(20)
                            anchors.bottomMargin: -Theme.dp(20)
                            glyph: modelData
                            of: hint
                        }
                    }
                }

                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData.label.toUpperCase()
                    color: modelData.dim === true ? bar.muted : bar.ink
                    font.pixelSize: bar.textSize
                    font.weight: Font.Bold
                    font.letterSpacing: Theme.dp(1)

                    Kit.HintTouch {
                        anchors.topMargin: -Theme.dp(20)
                        anchors.bottomMargin: -Theme.dp(20)
                        glyph: hint.glyph
                        of: hint
                    }
                }
            }
        }
    }
}
