import QtQuick
import "../core"

// A page leaves at once; the next waits it out, then arrives.
SequentialAnimation {
    id: swap

    property bool entering: true

    PauseAnimation {
        duration: swap.entering ? Theme.durPageOut : 0
    }
    NumberAnimation {
        duration: swap.entering ? Theme.durPageIn : Theme.durPageOut
        easing.type: Easing.BezierSpline
        easing.bezierCurve: swap.entering ? Theme.curvePageIn : Theme.curvePageOut
    }
}
