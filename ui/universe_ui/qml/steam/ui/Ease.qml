import QtQuick
import "../core"

NumberAnimation {
    duration: Theme.durFocus
    easing.type: Easing.BezierSpline
    easing.bezierCurve: Theme.curve
}
