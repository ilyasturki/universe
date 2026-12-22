import QtQuick
import "../core"

Rectangle {
    id: root

    property string label: "Play"
    property string icon: "play"
    // A pad button that does it from anywhere, drawn in place of the icon.
    property string glyph: ""
    property bool ghost: false
    property bool focused: false
    property bool dimmed: false

    signal picked

    Accessible.role: Accessible.Button
    Accessible.name: root.label
    Accessible.focusable: true
    Accessible.focused: root.focused
    Accessible.onPressAction: root.picked()

    readonly property color ink: root.ghost ? Theme.text : Theme.onLight

    height: Theme.dp(78)
    width: content.width + Theme.dp(root.ghost ? 76 : 92)
    radius: height / 2
    color: root.ghost ? Theme.surface : Theme.text
    border.width: root.ghost ? Math.max(1, Theme.dp(2)) : 0
    border.color: Theme.surfaceBorder

    opacity: root.dimmed ? 0.5 : 1.0
    scale: root.focused ? 1.04 : 1.0

    Behavior on opacity {
        Ease {
            duration: Theme.durQuick
        }
    }
    Behavior on scale {
        Ease {
            easing.type: Easing.OutQuint
        }
    }

    Pointer {
        current: root.focused
        direct: true
        radius: root.radius
        onPicked: root.picked()
    }

    Loader {
        anchors.fill: parent
        active: root.focused
        sourceComponent: FocusRing {
            cornerRadius: root.radius
            gapWidth: Theme.dp(Theme.ringGap)
        }
    }

    Row {
        id: content
        anchors.centerIn: parent
        spacing: Theme.dp(16)

        ButtonGlyph {
            visible: root.glyph !== ""
            anchors.verticalCenter: parent.verticalCenter
            glyph: root.glyph || "A"
            ink: root.ink
            onLight: !root.ghost
        }

        MenuGlyph {
            visible: root.icon !== "" && root.glyph === ""
            width: Theme.dp(26)
            height: Theme.dp(26)
            anchors.verticalCenter: parent.verticalCenter
            kind: root.icon
            tint: root.ink
        }

        Text {
            textFormat: Text.PlainText
            text: root.label
            color: root.ink
            font.family: Theme.sans
            font.weight: root.ghost ? Font.Medium : Font.DemiBold
            font.pixelSize: Theme.sp(root.ghost ? 25 : 27)
            anchors.verticalCenter: parent.verticalCenter
        }
    }
}
