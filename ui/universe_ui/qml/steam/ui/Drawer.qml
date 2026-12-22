import QtQuick
import "../core"

// A side menu sliding in from an edge of the screen.
FocusScope {
    id: drawer

    property bool open: false
    property bool fromRight: false
    default property alias content: panel.data

    // Animated apart from x, so a resize moves a closed drawer at once instead of sliding it past the edge.
    property real slide: open ? 1 : 0

    height: parent ? parent.height : 0
    visible: slide > 0

    Behavior on slide {
        NumberAnimation {
            duration: Theme.durDrawer
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.curveOut
        }
    }

    TapHandler {
        gesturePolicy: TapHandler.ReleaseWithinBounds
    }

    Rectangle {
        id: panel

        width: parent.width
        height: parent.height
        color: Theme.drawer
        x: (drawer.fromRight ? drawer.width : -drawer.width) * (1 - drawer.slide)
    }
}
