import QtQuick
import QtQuick.Effects
import "../core"

// The console's soft breathing light around the selected text; nothing under the software scenegraph.
MultiEffect {
    id: glow

    property bool breathing: true
    property real level: 0.9

    shadowEnabled: true
    shadowColor: "#ffffff"
    shadowBlur: 1.0
    blurMax: 24
    shadowOpacity: level
    shadowHorizontalOffset: 0
    shadowVerticalOffset: 0
    visible: !Theme.software

    SequentialAnimation on level {
        running: glow.visible && glow.breathing && !Theme.still && !Theme.covered
        loops: Animation.Infinite
        NumberAnimation {
            to: 0.25
            duration: Theme.breathe / 2
            easing.type: Easing.InOutSine
        }
        NumberAnimation {
            to: 0.95
            duration: Theme.breathe / 2
            easing.type: Easing.InOutSine
        }
    }
}
