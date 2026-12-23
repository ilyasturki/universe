import QtQuick

// Over a player's thin bar, taller than it for a finger: a tap goes to that `fraction` of the recording.
Item {
    id: touch

    signal picked(real fraction)

    objectName: "barTouch"
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.verticalCenter: parent.verticalCenter

    TapHandler {
        acceptedDevices: PointerDevice.TouchScreen | PointerDevice.Mouse
        gesturePolicy: TapHandler.ReleaseWithinBounds
        onTapped: point => touch.picked(Math.max(0, Math.min(1, point.position.x / touch.width)))
    }
}
