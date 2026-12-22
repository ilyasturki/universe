import QtQuick
import "../core"
import "Shade.js" as Shade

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
        opacity: 0.6

        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        // A Canvas paints even off screen, and these shadows are slow to draw.
        onVisibleChanged: requestPaint()
        onPaint: {
            if (!visible)
                return;
            var c = getContext("2d");
            var u = Theme.dp(1);
            c.reset();
            function box(w, h, r) {
                c.roundedRect(-w * u / 2, -h * u / 2, w * u, h * u, r * u, r * u);
            }
            // Lit from above: a soft shadow, the white face, a shaded lip.
            function emboss(path) {
                Shade.cast(c, path, "rgba(40, 70, 70, 0.022)", 26 * u, 3 * u, 14 * u);
                path();
                var face = c.createLinearGradient(0, -70 * u, 0, 70 * u);
                face.addColorStop(0, "white");
                face.addColorStop(1, "#dde5e5");
                c.fillStyle = face;
                c.fill();
            }
            // Placed on a 1920 by 1080 field: a cross, a ring or a pill, turned.
            [[140, 330, 0, -35], [520, 80, 1, 2], [980, 930, 2, 39], [1500, 110, 0, -28], [1760, 760, 1, 9], [430, 800, 2, -24], [1200, 420, 1, 13], [760, 520, 0, -4], [1640, 420, 2, 33]].forEach(function (s) {
                c.save();
                c.translate(s[0] * width / 1920, s[1] * height / 1080);
                c.rotate(s[3] * Math.PI / 180);
                emboss(function () {
                    c.beginPath();
                    if (s[2] === 0) {
                        var a = 22 * u, b = 64 * u;
                        [[-a, -b], [a, -b], [a, -a], [b, -a], [b, a], [a, a], [a, b], [-a, b], [-a, a], [-b, a], [-b, -a], [-a, -a]].forEach(function (p, i) {
                            i ? c.lineTo(p[0], p[1]) : c.moveTo(p[0], p[1]);
                        });
                    } else if (s[2] === 1) {
                        c.arc(0, 0, 52 * u, 0, 2 * Math.PI, false);
                        c.moveTo(22 * u, 0);
                        c.arc(0, 0, 22 * u, 0, 2 * Math.PI, true);
                    } else {
                        box(180, 92, 40);
                    }
                    c.closePath();
                });
                c.restore();
            });
        }
    }
}
