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
        // By count: a label that changes keeps its delegate, the one under the click.
        model: choices.buttons.length

        Item {
            id: choice

            required property int index
            readonly property string label: choices.buttons[index] || ""
            readonly property bool focused: choices.shown && index === choices.index

            visible: label !== ""
            width: Math.max(Theme.dp(160), word.implicitWidth + Theme.dp(20))
            height: Math.max(Theme.dp(60), word.height + Theme.dp(18))

            Accessible.role: Accessible.Button
            Accessible.name: label
            Accessible.focusable: true
            Accessible.focused: focused
            Accessible.onPressAction: {
                choices.pointed(index);
                api.keys.press("Accept");
            }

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
                text: choice.label
                color: choice.index === choices.dangerIndex ? Theme.danger : choice.focused ? Theme.text : Theme.textMuted
                font.pixelSize: Theme.sp(Theme.fontTitle)
            }

            Rectangle {
                anchors.top: word.bottom
                anchors.topMargin: Theme.dp(4)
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
