import QtQuick
import "../core"
import "../../kit" as Kit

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

                        Kit.Touch {
                            objectName: "hint" + parent.modelData
                            anchors.topMargin: -Theme.dp(20)
                            anchors.bottomMargin: -Theme.dp(20)
                            direct: true
                            action: api.keys.actions[parent.modelData]
                        }
                    }
                }

                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: entry.modelData.label
                    color: entry.modelData.dim === true ? Theme.textDisabled : Theme.text
                    font.pixelSize: Theme.sp(Theme.fontSmall)

                    Kit.Touch {
                        anchors.topMargin: -Theme.dp(20)
                        anchors.bottomMargin: -Theme.dp(20)
                        direct: true
                        action: api.keys.actions[entry.modelData.glyph] || ""
                    }
                }
            }
        }
    }
}
