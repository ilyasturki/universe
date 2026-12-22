import QtQuick
import "Months.js" as Months

// The background: the month's colour, lighter at the foot. The wave itself is drawn over it.
Item {
    id: wave

    readonly property int month: new Date().getMonth()

    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            GradientStop {
                position: 0
                color: "#" + Months.colours[wave.month][1]
            }
            GradientStop {
                position: 1
                color: "#" + Months.colours[wave.month][0]
            }
        }
    }
    Rectangle {
        anchors.fill: parent
        color: "black"
        opacity: 0.35
    }
}
