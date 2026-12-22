import QtQuick
import "../core"

// A side menu sliding in from an edge of the screen.
FocusScope {
    id: drawer

    property bool open: false
    property bool fromRight: false
    default property alias content: panel.data

    height: parent ? parent.height : 0
    visible: open || panel.x !== panel.away

    TapHandler {
        gesturePolicy: TapHandler.ReleaseWithinBounds
    }

    Rectangle {
        id: panel

        readonly property real away: drawer.fromRight ? drawer.width : -drawer.width

        width: parent.width
        height: parent.height
        color: Theme.drawer
        x: drawer.open ? 0 : away

        Behavior on x {
            NumberAnimation {
                duration: Theme.durDrawer
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.curveOut
            }
        }
    }
}
