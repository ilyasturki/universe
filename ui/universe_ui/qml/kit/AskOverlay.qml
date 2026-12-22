import QtQuick

// `source` is the look's AskSkin.qml. Its card is built once the skin is there, and again when the look changes.
Item {
    id: root

    property alias source: loader.source
    property real unit: 1
    property bool shows: true
    property var skin: null
    readonly property real fromBottom: card.item ? card.item.fromBottom : 0
    readonly property real fromRight: card.item ? card.item.fromRight : 0

    Loader {
        id: loader

        active: root.shows
        onLoaded: {
            root.skin = null;
            root.skin = item;
        }
    }

    Loader {
        id: card

        anchors.fill: parent
        active: root.skin !== null
        sourceComponent: AskCard {
            skin: root.skin
            unit: root.unit
        }
    }
}
