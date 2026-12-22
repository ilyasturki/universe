import QtQuick

// Art that is not square, kept whole over itself blown up.
Item {
    id: art

    property url source
    property int pixels: 512
    readonly property int status: whole.status

    Image {
        anchors.fill: parent
        visible: whole.status === Image.Ready
        source: art.source
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        sourceSize.width: 24
    }

    Image {
        id: whole
        anchors.fill: parent
        source: art.source
        fillMode: Image.PreserveAspectFit
        asynchronous: true
        mipmap: true
        sourceSize.height: art.pixels
    }
}
