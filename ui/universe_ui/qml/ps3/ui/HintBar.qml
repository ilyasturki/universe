import QtQuick
import "../core"

// The console names its buttons in a line at the bottom right, only on the screens that need it.
Item {
    id: bar

    property var hints: []
    property string key: ""

    implicitHeight: Theme.dp(80)

    onHintsChanged: {
        var k = JSON.stringify(hints);
        if (k !== key) {
            key = k;
            rep.model = hints;
        }
    }

    Row {
        anchors.right: parent.right
        anchors.rightMargin: Theme.dp(96)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.dp(40)

        Repeater {
            id: rep

            Row {
                id: entry

                required property var modelData

                spacing: Theme.dp(10)

                Repeater {
                    model: String(entry.modelData.glyph).split(" ")

                    HintGlyph {
                        required property string modelData

                        anchors.verticalCenter: parent.verticalCenter
                        glyph: modelData
                        dim: entry.modelData.dim === true
                    }
                }

                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: entry.modelData.label
                    color: entry.modelData.dim === true ? Theme.textDisabled : Theme.text
                    font.pixelSize: Theme.sp(Theme.fontSmall)
                }
            }
        }
    }
}
