import QtQuick
import "../core"

// A settings section's pane: the old one goes at once, the new one slides in from the way the cursor went.
Item {
    id: pane

    property int section: 0
    property int from: 0
    property real shift: 0
    property bool ready: false

    anchors.fill: parent
    transform: Translate {
        y: pane.shift
    }

    Component.onCompleted: Qt.callLater(function () {
        pane.from = pane.section;
        pane.ready = true;
    })
    onSectionChanged: {
        if (!ready)
            return;
        start.value = (section > from ? 1 : -1) * height * 0.12;
        from = section;
        swap.restart();
    }

    SequentialAnimation {
        id: swap

        PropertyAction {
            target: pane
            property: "opacity"
            value: 0
        }
        PropertyAction {
            id: start
            target: pane
            property: "shift"
        }
        PauseAnimation {
            duration: 80
        }
        ParallelAnimation {
            NumberAnimation {
                target: pane
                property: "shift"
                to: 0
                duration: Theme.durFade
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.curvePageIn
            }
            NumberAnimation {
                target: pane
                property: "opacity"
                to: 1
                duration: Theme.durFade
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.curvePageIn
            }
        }
    }
}
