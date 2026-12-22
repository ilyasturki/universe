import QtQuick
import "../core"

Item {
    id: header

    property string icon: ""
    property var game: null
    property string title: ""
    property string subtitle: ""
    property string trailing: ""
    property color iconColor: Theme.text
    property bool hairline: false

    // Under the status bar: a plain bold title, the header growing when the text does.
    implicitHeight: Math.max(Theme.dp(Theme.headerHeight), titles.y + titles.height + Theme.dp(18))

    Tile {
        id: thumb
        visible: header.game !== null
        x: Theme.dp(Theme.edgeMargin)
        y: Theme.dp(Theme.topBarHeight + 16)
        width: Theme.dp(64)
        height: Theme.dp(64)
        cornerRadius: Theme.dp(3)
        outlineShown: false
        game: header.game
    }

    Column {
        id: titles

        x: thumb.visible ? thumb.x + thumb.width + Theme.dp(20) : Theme.dp(Theme.edgeMargin)
        y: Theme.dp(Theme.topBarHeight + 18)
        spacing: Theme.dp(2) * Math.max(1, Theme.textScale)

        Label {
            visible: header.subtitle !== ""
            text: header.subtitle.toUpperCase()
            color: Theme.textMuted
            font.pixelSize: Theme.sp(Theme.fontTiny)
            font.weight: Font.ExtraBold
            font.letterSpacing: Theme.dp(1)
        }

        Label {
            width: Math.min(implicitWidth, header.width - titles.x - Theme.dp(Theme.edgeMargin))
            text: header.title
            elide: Text.ElideRight
            font.pixelSize: Theme.sp(Theme.fontTitle)
            font.weight: Font.Bold
        }
    }

    Label {
        anchors.right: parent.right
        anchors.rightMargin: Theme.dp(Theme.edgeMargin)
        anchors.bottom: titles.bottom
        anchors.bottomMargin: Theme.dp(6)
        width: Math.max(0, Math.min(implicitWidth, header.width - anchors.rightMargin - titles.x - titles.width - Theme.dp(40)))
        text: header.trailing
        color: Theme.textMuted
        elide: Text.ElideMiddle
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: Theme.dp(14)
        font.pixelSize: Theme.sp(Theme.fontSmall)
    }

    Hairline {
        visible: header.hairline
        color: Theme.hairline
    }
}
