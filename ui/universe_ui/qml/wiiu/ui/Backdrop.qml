import QtQuick
import "../core"

// The ground of every screen; the HOME menu's has faint pad shapes lying about.
Rectangle {
    id: ground

    gradient: Gradient {
        GradientStop {
            position: 0
            color: Theme.groundTop
        }
        GradientStop {
            position: 1
            color: Theme.groundBottom
        }
    }

    property bool shapes: false

    // One canvas, not a Rectangle each: it draws once, and the layout check takes a ring for a focus frame.
    Canvas {
        anchors.fill: parent
        visible: ground.shapes
        opacity: 0.55

        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onPaint: {
            var c = getContext("2d");
            var u = Theme.dp(1);
            c.reset();
            c.fillStyle = c.strokeStyle = "white";
            c.lineWidth = 30 * u;
            function pill(w, h, r) {
                c.beginPath();
                c.roundedRect(-w * u / 2, -h * u / 2, w * u, h * u, r * u, r * u);
                c.fill();
            }
            // Placed on a 1920 by 1080 field: a cross, a ring or a pill, turned.
            [[140, 330, 0, -35], [520, 80, 1, 2], [980, 930, 2, 39], [1500, 110, 0, -28], [1760, 760, 1, 9], [430, 800, 2, -24], [1200, 420, 1, 13], [760, 520, 0, -4], [1640, 420, 2, 33]].forEach(function (s) {
                c.save();
                c.translate(s[0] * width / 1920, s[1] * height / 1080);
                c.rotate(s[3] * Math.PI / 180);
                if (s[2] === 0) {
                    pill(128, 44, 8);
                    pill(44, 128, 8);
                } else if (s[2] === 1) {
                    c.beginPath();
                    c.arc(0, 0, 37 * u, 0, 2 * Math.PI);
                    c.stroke();
                } else {
                    pill(180, 92, 40);
                }
                c.restore();
            });
        }
    }
}
