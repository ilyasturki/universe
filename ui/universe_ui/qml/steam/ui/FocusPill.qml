import QtQuick
import "../core"

// A list row under the cursor: a light band that flashes brighter, then settles.
Rectangle {
    id: pill

    property bool focused: false

    radius: Theme.dp(Theme.radiusRow)
    color: focused ? Theme.rowFocus : "transparent"
    visible: focused

    onFocusedChanged: if (focused)
        flash.restart()

    ColorAnimation {
        id: flash
        target: pill
        property: "color"
        from: Theme.rowFlash
        to: Theme.rowFocus
        duration: Theme.durFlash
    }
}
