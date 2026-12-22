import QtQuick
import "../core"

Item {
    id: row

    property var categories: []
    property real pos: 0
    property real drill: 0
    property real wording: 1

    signal picked(int index)

    function xAt(o) {
        var a = Math.abs(o);
        var reach = a <= 1 ? a * Theme.catNear : Theme.catNear + (a - 1) * Theme.catStep;
        return Theme.dp(Theme.catX) + Theme.dp(o < 0 ? -reach : reach);
    }

    Accessible.role: Accessible.PageTabList
    Accessible.name: "Categories"

    Repeater {
        model: row.categories

        Item {
            required property var modelData
            required property int index
            readonly property real o: index - row.pos
            readonly property real weight: Math.max(0, 1 - Math.abs(o))
            readonly property real side: Theme.dp(Theme.catIcon + (Theme.catIconOn - Theme.catIcon) * weight)

            x: row.xAt(o) - Theme.dp(o < -0.5 ? 25 : o > 0.5 ? 70 : 298) * row.drill
            y: Theme.dp(Theme.catY)

            Accessible.role: Accessible.PageTab
            Accessible.name: modelData.title
            Accessible.focusable: true
            Accessible.focused: index === Math.round(row.pos)
            Accessible.onPressAction: row.picked(index)

            XIcon {
                x: -width / 2
                y: -height / 2
                width: parent.side
                height: parent.side
                kind: parent.modelData.icon
                opacity: (Theme.hc(0.55, 0.8) + Theme.hc(0.45, 0.2) * parent.weight) * (1 - 0.78 * row.drill)
                glow: parent.weight * 0.35
            }

            Label {
                x: -width / 2
                y: Theme.dp(Theme.catLabelY - Theme.catY) - height / 2
                opacity: parent.weight * row.wording
                visible: opacity > 0.01
                text: parent.modelData.title
                font.pixelSize: Theme.sp(Theme.fontCat)
            }

            MouseArea {
                x: -parent.side / 2
                y: -parent.side / 2
                width: parent.side
                height: parent.side
                onClicked: row.picked(parent.index)
            }
        }
    }
}
