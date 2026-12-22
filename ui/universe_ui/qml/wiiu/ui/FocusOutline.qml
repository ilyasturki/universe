import QtQuick
import "../core"

// The cyan frame around what holds the cursor, inside a soft halo.
Item {
    id: ring

    property Item target: parent
    property real cornerRadius: Theme.dp(Theme.radiusTile)
    property real gap: Theme.dp(Theme.ringGap)
    property real lineWidth: Theme.dp(Theme.ringLine)
    property bool shown: true

    readonly property real pad: gap + lineWidth
    readonly property bool fading: fade.running

    objectName: "focusOutline"
    anchors.fill: target
    anchors.margins: -pad
    opacity: shown ? 1 : 0
    visible: opacity > 0
    z: 5

    onShownChanged: {
        if (shown) {
            fade.stop();
            opacity = 1;
        } else {
            fade.restart();
        }
    }

    NumberAnimation {
        id: fade
        target: ring
        property: "opacity"
        to: 0
        duration: Theme.durRingFade
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: -Theme.dp(Theme.ringHalo)
        radius: ring.cornerRadius + ring.pad + Theme.dp(Theme.ringHalo)
        color: "transparent"
        border.width: Theme.dp(Theme.ringHalo)
        border.color: Qt.alpha(Theme.focus, 0.3)
    }

    Rectangle {
        anchors.fill: parent
        radius: ring.cornerRadius + ring.pad
        color: "transparent"
        border.width: ring.lineWidth
        border.color: Theme.focus
    }
}
