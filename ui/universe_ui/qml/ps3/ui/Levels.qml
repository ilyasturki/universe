import QtQuick
import "../core"

// Two levels of the cross entered from its column: sub-sections, then the rows of the one picked, each with the icon left
// behind and the arrow back. A page with one sub-section shows its rows alone.
Item {
    id: levels

    property string icon: ""
    property string badge: ""
    property string picture: ""
    property bool inRows: false
    property alias list: list
    property alias rows: rows

    readonly property bool single: list.count === 1

    signal listActivated
    signal wentBack
    signal pointedList
    signal pointedRows

    anchors.fill: parent

    Trail {
        icon: levels.inRows && !levels.single ? "wrench" : levels.icon
        picture: levels.inRows && !levels.single ? "" : levels.picture
        badge: levels.inRows && !levels.single ? "" : levels.badge
    }

    component Level: Item {
        property bool shown: false
        property real away: 0

        width: levels.width
        height: levels.height
        x: shown ? 0 : away
        opacity: shown ? 1 : 0
        visible: opacity > 0.01

        Behavior on x {
            NumberAnimation {
                duration: Theme.durSlide
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.slide
            }
        }
        Behavior on opacity {
            NumberAnimation {
                duration: Theme.durSlide
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.slide
            }
        }
    }

    Level {
        shown: !levels.inRows
        away: -Theme.dp(120)

        XColumn {
            id: list

            objectName: "partList"
            anchors.fill: parent
            anchorX: Theme.dp(565)
            restIcon: 22
            onIcon: 44
            titleGap: 60
            aboveY: Theme.dp(330)
            valueRight: Math.min(width - Theme.dp(120), Theme.dp(1440))
            menuKeys: false

            onActivated: levels.listActivated()
            onEscapedRight: levels.listActivated()
            onEscapedLeft: levels.wentBack()
            onPointed: levels.pointedList()
        }
    }

    Level {
        shown: levels.inRows
        away: Theme.dp(120)

        XRows {
            id: rows

            anchors.fill: parent

            onEscapedLeft: levels.wentBack()
            onPointed: levels.pointedRows()
        }
    }
}
