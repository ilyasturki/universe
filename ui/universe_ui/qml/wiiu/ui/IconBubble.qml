import QtQuick
import "../core"
import "Shade.js" as Shade

// The focused icon's name: under it on the top row, over it below, held on screen.
Item {
    id: bubble

    property string text: ""
    property point tip: Qt.point(0, 0)
    property bool below: true
    property real bounds: 1920
    property real margin: Theme.dp(24)

    readonly property real point: Theme.dp(40)
    readonly property real plateWidth: Math.min(Theme.dp(900), Math.ceil(label.implicitWidth) + Theme.dp(74))
    readonly property real plateHeight: Math.max(Theme.dp(150), label.height + Theme.dp(48))
    readonly property real tail: Math.round(tip.x - x)

    x: Math.round(Math.max(margin, Math.min(tip.x - plateWidth / 2, bounds - plateWidth - Theme.dp(24))))
    y: Math.round(below ? tip.y : tip.y - point - plateHeight)
    width: plateWidth
    height: plateHeight + point
    visible: text !== ""
    opacity: 0

    function appear() {
        arrive.restart();
    }
    NumberAnimation {
        id: arrive
        target: bubble
        property: "opacity"
        from: 0
        to: 1
        duration: 34
    }

    onTailChanged: plate.requestPaint()
    onBelowChanged: plate.requestPaint()

    // One outline for the plate and its tail, so one shadow lifts both off a white icon.
    Canvas {
        id: plate

        readonly property real room: Theme.dp(36)

        x: -room
        y: -room
        width: bubble.width + 2 * room
        height: bubble.height + 2 * room
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        // A Canvas paints even off screen, and these shadows are slow to draw.
        onVisibleChanged: requestPaint()
        onPaint: {
            if (!visible)
                return;
            var c = getContext("2d");
            var w = bubble.plateWidth, h = bubble.plateHeight, p = bubble.point, r = Theme.dp(40), half = Theme.dp(22);
            var top = bubble.below ? p : 0, bottom = top + h;
            var at = Math.max(r + half, Math.min(w - r - half, bubble.tail));
            c.reset();
            c.translate(room, room);
            function outline() {
                c.beginPath();
                c.moveTo(r, top);
                if (bubble.below) {
                    c.lineTo(at - half, top);
                    c.lineTo(at, 0);
                    c.lineTo(at + half, top);
                }
                c.arcTo(w, top, w, bottom, r);
                c.arcTo(w, bottom, 0, bottom, r);
                if (!bubble.below) {
                    c.lineTo(at + half, bottom);
                    c.lineTo(at, bottom + p);
                    c.lineTo(at - half, bottom);
                }
                c.arcTo(0, bottom, 0, top, r);
                c.arcTo(0, top, w, top, r);
                c.closePath();
            }
            Shade.cast(c, outline, "rgba(30, 55, 55, 0.024)", Theme.dp(28), 0, Theme.dp(7));
            outline();
            c.fillStyle = "rgba(249, 251, 251, 0.88)";
            c.fill();
        }
    }

    Text {
        id: label
        x: Math.round((bubble.plateWidth - width) / 2)
        y: Math.round((bubble.below ? bubble.point : 0) + (bubble.plateHeight - height) / 2)
        width: Math.min(implicitWidth, Theme.dp(826))
        text: bubble.text
        color: Theme.hc("#383b3a", "#101010", "#101010")
        font.family: Theme.sans
        font.weight: Font.Medium
        font.pixelSize: Theme.sp(58)
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        elide: Text.ElideRight
        maximumLineCount: 2
    }
}
