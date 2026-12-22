import QtQuick
import "../../ui/universe_ui/qml/wiiu/core"
import "../../ui/universe_ui/qml/wiiu/ui" as Wii

Rectangle {
    id: bench

    width: 1920
    height: 1080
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

    Component.onCompleted: Theme.vscale = height / 1080

    function art(n) {
        var hue = (n * 67) % 360;
        return "data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='256' height='256'><rect width='256' height='256' fill='%23" + String(Qt.hsla(hue / 360, 0.65, 0.48, 1)).slice(1) + "'/><circle cx='" + (70 + n * 23 % 120) + "' cy='" + (90 + n * 41 % 90) + "' r='62' fill='%23" + String(Qt.hsla((hue + 40) % 360 / 360, 0.8, 0.7, 1)).slice(1) + "'/></svg>";
    }

    Wii.IconGrid {
        anchors.fill: parent
        focus: true
        entries: {
            var names = ["Mii Maker", "System Settings", "Hulu", "Daily Log", "A Very Long Game Title That Wraps Onto Two Lines", "Ys", "Celeste", "Hades"];
            var all = [];
            for (var i = 0; i < 38; i++)
                all.push(i === 7 ? null : {
                    title: names[i % names.length],
                    assets: {
                        square: bench.art(i),
                        boxFront: ""
                    }
                });
            return all;
        }
    }
}
