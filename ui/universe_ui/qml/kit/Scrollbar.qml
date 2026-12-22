import QtQuick

Item {
    id: bar

    property Flickable flickable: null
    required property color color
    property color track: "transparent"
    required property real shortest
    required property int slideMs

    readonly property real span: flickable ? flickable.contentHeight : 0
    readonly property bool needed: flickable !== null && span > flickable.height + 1

    visible: needed

    Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: bar.track
    }

    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        y: bar.needed ? (bar.height - height) * bar.flickable.contentY / (bar.span - bar.flickable.height) : 0
        height: bar.needed ? Math.max(bar.shortest, bar.height * bar.flickable.height / bar.span) : 0
        radius: width / 2
        color: bar.color

        Behavior on y {
            NumberAnimation {
                duration: bar.slideMs
                easing.type: Easing.OutCubic
            }
        }
    }
}
