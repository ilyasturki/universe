import QtQuick

// `source` is the look's AskSkin.qml. Its card is built once the skin is there, and again when the look changes.
Item {
    id: root

    property alias source: loader.source
    property real unit: 1
    property bool shows: true
    property var skin: null

    Loader {
        id: loader

        active: root.shows
        onLoaded: {
            root.skin = null;
            root.skin = item;
        }
    }

    Loader {
        anchors.fill: parent
        active: root.skin !== null
        sourceComponent: AskCard {
            skin: root.skin
            unit: root.unit
        }
    }
}
