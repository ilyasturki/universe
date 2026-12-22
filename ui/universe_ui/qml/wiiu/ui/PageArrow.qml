import QtQuick
import "../core"
import "Shade.js" as Shade

// The white wedge beside the grid: a hollow back, a crease across it, lifted off the peeking page.
Canvas {
    id: arrow

    property bool pointsLeft: false

    width: Theme.dp(200)
    height: Theme.dp(330)
    onWidthChanged: requestPaint()
    // A Canvas paints even off screen, and these shadows are slow to draw.
    onVisibleChanged: requestPaint()
    onPaint: {
        if (!visible)
            return;
        var c = getContext("2d");
        var u = width / 200;
        c.reset();
        if (pointsLeft) {
            c.translate(width, 0);
            c.scale(-1, 1);
        }
        c.scale(u, u);
        function wedge() {
            c.beginPath();
            c.moveTo(34, 22);
            c.quadraticCurveTo(45, 15, 54, 23);
            c.lineTo(182, 156);
            c.quadraticCurveTo(190, 165, 181, 173);
            c.lineTo(54, 308);
            c.quadraticCurveTo(44, 318, 33, 310);
            c.quadraticCurveTo(24, 303, 30, 290);
            c.bezierCurveTo(62, 222, 62, 108, 30, 40);
            c.quadraticCurveTo(24, 29, 34, 22);
            c.closePath();
        }
        var face = c.createLinearGradient(0, 20, 0, 310);
        face.addColorStop(0, "#ffffff");
        face.addColorStop(1, "#eef1f1");
        // Offsets are in the path's own units, mirrored with it.
        Shade.cast(c, wedge, "rgba(35, 60, 60, 0.024)", 22, -5, 8);
        wedge();
        c.fillStyle = face;
        c.fill();
        c.save();
        wedge();
        c.clip();
        c.beginPath();
        c.moveTo(40, 200);
        c.quadraticCurveTo(120, 190, 190, 162);
        c.lineTo(190, 320);
        c.lineTo(20, 320);
        c.closePath();
        c.fillStyle = "rgba(60, 90, 90, 0.055)";
        c.fill();
        c.restore();
        wedge();
        c.lineWidth = 2.5;
        c.strokeStyle = "#c6cecd";
        c.stroke();
    }
}
