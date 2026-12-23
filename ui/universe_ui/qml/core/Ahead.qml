import QtQuick

// What a first open or a first key would wait for: the pages compiled off the interface's thread once the first one is up.
Timer {
    id: ahead
    objectName: "ahead"

    property list<url> pages
    property var compiled: []

    interval: 1000
    onTriggered: compiled = pages.map(function (page) {
        return Qt.createComponent(page, Component.Asynchronous);
    })

    // PySide loads all its types, some 40 ms, at the first object it does not know: a key's event otherwise.
    Component.onCompleted: api.keys.isCancel(ahead)
}
