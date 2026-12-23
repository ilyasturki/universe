import QtQuick

// Over a player's picture, under its controls: a tap brings them up.
Item {
    id: touch

    signal woke

    objectName: "pictureTouch"
    anchors.fill: parent

    TapHandler {
        acceptedDevices: PointerDevice.TouchScreen | PointerDevice.Mouse
        gesturePolicy: TapHandler.ReleaseWithinBounds
        onTapped: touch.woke()
    }
}
