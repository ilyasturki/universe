import QtQuick
import "../core"

// The capsule focus: a light outline, and one sweep of shine across the art as it takes the cursor.
Item {
    id: ring

    property Item target: parent
    property real cornerRadius: Theme.dp(Theme.radiusTile)
    property real gap: Theme.dp(Theme.ringGap)
    property real lineWidth: Theme.dp(Theme.ringLine)
    property bool shown: true
    // False where a sweep would mean nothing: a round disc, a text field.
    property bool shine: true

    readonly property real pad: gap + lineWidth
    // Extra width the ring arrives with and sheds.
    property real spread: 0
    readonly property bool fading: fade.running

    objectName: "focusOutline"
    anchors.fill: target
    anchors.margins: -(pad + spread)
    opacity: shown ? 1 : 0
    visible: opacity > 0
    z: 5

    onShownChanged: {
        if (shown) {
            fade.stop();
            opacity = 1;
            arrive.restart();
            if (shine && !Theme.software)
                sweep.restart();
        } else {
            sweep.stop();
            arrive.stop();
            fade.restart();
        }
    }
    Component.onCompleted: if (shown) {
        arrive.start();
        if (shine && !Theme.software)
            sweep.start();
    }

    SequentialAnimation {
        id: arrive

        ScriptAction {
            script: edge.opacity = 1
        }
        ParallelAnimation {
            NumberAnimation {
                target: ring
                property: "spread"
                from: Theme.dp(15)
                to: 0
                duration: Theme.durRingIn
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.curveEase
            }
            NumberAnimation {
                target: edge
                property: "opacity"
                from: 0
                to: 1
                duration: Theme.durRingIn
            }
        }
        SequentialAnimation {
            loops: Theme.software ? 0 : 20

            NumberAnimation {
                target: edge
                property: "opacity"
                to: 0.4
                duration: 600
                easing.type: Easing.InOutSine
            }
            NumberAnimation {
                target: edge
                property: "opacity"
                to: 1
                duration: 600
                easing.type: Easing.InOutSine
            }
        }
    }

    NumberAnimation {
        id: fade
        target: ring
        property: "opacity"
        to: 0
        duration: Theme.durRingFade
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Theme.curve
    }

    Item {
        anchors.fill: parent
        anchors.margins: ring.pad + ring.spread
        clip: true
        visible: sweep.running

        Rectangle {
            id: glint

            width: parent.width * 0.45
            height: parent.height * 1.8
            y: -parent.height * 0.4
            x: -width * 1.4
            rotation: 25
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop {
                    position: 0.0
                    color: "#00ffffff"
                }
                GradientStop {
                    position: 0.5
                    color: "#42ffffff"
                }
                GradientStop {
                    position: 1.0
                    color: "#00ffffff"
                }
            }

            NumberAnimation {
                id: sweep
                target: glint
                property: "x"
                from: -glint.width * 1.4
                to: glint.parent.width + glint.width * 0.4
                duration: Theme.durSweep
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.curveOut
            }
        }
    }

    Rectangle {
        id: edge

        anchors.fill: parent
        // A card's outline keeps square corners; a round target's stays round.
        radius: (ring.cornerRadius > Theme.dp(12) ? ring.cornerRadius + ring.pad : ring.cornerRadius) + ring.spread
        color: "transparent"
        border.width: ring.lineWidth + ring.spread
        border.color: Theme.ringInk
    }
}
