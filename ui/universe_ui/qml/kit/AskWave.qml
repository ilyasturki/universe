import QtQuick

// The voice while it is heard, then the same bars at rest with a light running over them while the answer is worked out.
Row {
    id: root

    required property color ink
    required property real tall
    property real level: 0
    property bool hearing: false
    property bool working: false

    readonly property var share: [0.42, 0.7, 1.0, 0.62, 0.86, 0.5, 0.34]
    property var jitter: share
    property real beat: 0
    property real works: working ? 1 : 0

    spacing: tall * 0.12
    height: tall

    onLevelChanged: jitter = share.map(s => s * (0.65 + 0.5 * Math.random()))

    Behavior on works {
        NumberAnimation {
            duration: 240
        }
    }
    Behavior on ink {
        ColorAnimation {
            duration: 240
        }
    }
    NumberAnimation on beat {
        running: root.working && root.visible
        loops: Animation.Infinite
        from: -1.5
        to: 8.5
        duration: 1300
    }

    Repeater {
        model: root.share.length

        Rectangle {
            required property int index

            anchors.verticalCenter: parent.verticalCenter
            width: root.tall * 0.14
            height: root.hearing ? Math.max(width, root.tall * Math.min(1, Math.pow(root.level, 0.6) * root.jitter[index] * 1.3)) : width
            radius: width / 2
            color: root.ink
            opacity: 1 - root.works * 0.7 * Math.min(1, Math.abs(root.beat - index) / 2)

            Behavior on height {
                NumberAnimation {
                    duration: 110
                    easing.type: Easing.OutQuad
                }
            }
        }
    }
}
