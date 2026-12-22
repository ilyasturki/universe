import QtQuick
import "../core"
import "../../kit" as Kit

// The console's answers side by side, the one under the cursor underlined.
Row {
    id: choices

    property var buttons: []
    property int index: 0
    property bool shown: true
    property int dangerIndex: -1

    signal pointed(int index)

    spacing: Theme.dp(80)

    Repeater {
        model: choices.buttons

        Item {
            id: choice

            required property var modelData
            required property int index
            readonly property bool focused: choices.shown && index === choices.index

            visible: modelData !== ""
            width: Math.max(Theme.dp(160), word.implicitWidth + Theme.dp(20))
            height: Theme.dp(60)

            Loader {
                anchors.fill: word
                active: choice.focused && !Theme.software
                sourceComponent: Glow {
                    source: word
                }
            }

            Label {
                id: word
                anchors.centerIn: parent
                text: choice.modelData
                color: choice.index === choices.dangerIndex ? Theme.danger : choice.focused ? Theme.text : Theme.textMuted
                font.pixelSize: Theme.sp(Theme.fontTitle)
            }

            Rectangle {
                anchors.top: word.bottom
                anchors.horizontalCenter: parent.horizontalCenter
                width: word.width
                height: Theme.dp(3)
                color: word.color
                visible: choice.focused
            }

            Kit.Touch {
                direct: true
                onPicked: choices.pointed(choice.index)
            }
        }
    }
}
