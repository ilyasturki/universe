import QtQuick
import "../core"

// The four corners around the focused icon; they jump there, and only follow its growth.
Item {
    id: cursor

    property real body: 220
    readonly property real span: Math.round(body + Theme.dp(25))
    readonly property real arm: Theme.dp(42)

    width: span
    height: span

    Repeater {
        model: 4

        Canvas {
            required property int index
            width: cursor.arm
            height: cursor.arm
            x: index % 3 === 0 ? 0 : cursor.width - width
            y: index < 2 ? 0 : cursor.height - height
            rotation: index * 90
            property color ink: Theme.focus
            onInkChanged: requestPaint()
            onWidthChanged: requestPaint()
            onPaint: {
                var c = getContext("2d");
                var w = width, k = w / 42;
                c.reset();
                c.beginPath();
                c.moveTo(0, 22 * k);
                c.arcTo(0, 0, 22 * k, 0, 22 * k);
                c.lineTo(36 * k, 0);
                c.arcTo(42 * k, 0, 42 * k, 7 * k, 6 * k);
                c.arcTo(42 * k, 15 * k, 36 * k, 15 * k, 6 * k);
                c.lineTo(24 * k, 15 * k);
                c.arcTo(15 * k, 15 * k, 15 * k, 24 * k, 9 * k);
                c.lineTo(15 * k, 36 * k);
                c.arcTo(15 * k, 42 * k, 7 * k, 42 * k, 6 * k);
                c.arcTo(0, 42 * k, 0, 36 * k, 6 * k);
                c.closePath();
                c.fillStyle = ink;
                c.fill();
            }
        }
    }
}
