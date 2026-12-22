import QtQuick
import "../core"
import "../../kit" as Kit

Kit.Scrollbar {
    width: Theme.dp(3)
    shortest: Theme.dp(40)
    color: Qt.rgba(1, 1, 1, 0.5)
    track: Qt.rgba(1, 1, 1, 0.08)
    slideMs: Theme.durFocus
}
