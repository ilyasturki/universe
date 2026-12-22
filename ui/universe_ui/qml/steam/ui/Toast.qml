import QtQuick
import "../../core" as Base
import "../core"

// A notice slides in from the right edge above the footer and fades out where it stands.
Item {
    id: toast

    readonly property bool shown: Base.Notices.current !== null

    property real slide: Theme.dp(450)

    x: parent ? parent.width - width - Theme.dp(24) + slide : 0
    y: parent ? parent.height - Theme.dp(Theme.hintBarHeight) - height - Theme.dp(16) : 0
    opacity: 0
    width: Math.min(label.implicitWidth + Theme.dp(64), parent ? parent.width - Theme.dp(48) : 0)
    height: Math.max(Theme.dp(76), label.height + Theme.dp(36))
    visible: parent !== null && opacity > 0.01

    onShownChanged: shown ? enter.restart() : leave.restart()

    ParallelAnimation {
        id: enter

        PropertyAction {
            target: toast
            property: "opacity"
            value: 1
        }
        NumberAnimation {
            target: toast
            property: "slide"
            from: Theme.dp(450)
            to: 0
            duration: Theme.durToast
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.curveToast
        }
    }
    NumberAnimation {
        id: leave
        target: toast
        property: "opacity"
        to: 0
        duration: Theme.durToast
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Theme.curveToast
    }

    Rectangle {
        anchors.fill: parent
        radius: Theme.dp(4)
        color: Theme.dialog
        border.width: 1
        border.color: Base.Notices.error ? Theme.danger : Theme.hairline
    }

    Rectangle {
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.margins: 1
        width: Theme.dp(6)
        color: Base.Notices.error ? Theme.danger : Theme.accent
    }

    Label {
        id: label
        objectName: "notice"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: Theme.dp(32)
        anchors.verticalCenter: parent.verticalCenter
        text: Base.Notices.text
        font.pixelSize: Theme.sp(Theme.fontSmall)
        font.weight: Font.DemiBold
        elide: Text.ElideRight
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: Theme.dp(14)
    }
}
