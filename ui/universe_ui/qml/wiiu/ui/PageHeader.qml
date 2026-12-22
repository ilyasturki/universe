import QtQuick
import "../core"

Item {
    id: header

    property string icon: ""
    property var game: null
    property string title: ""
    property string subtitle: ""
    property string trailing: ""
    property color iconColor: "white"
    property bool hairline: true
    // The colour of the console's title bar for this kind of screen.
    property color tone: Theme.barBlue

    // The titles are centred on the icon and the rule stays clear under them: the header grows when the text does.
    implicitHeight: Math.max(Theme.dp(Theme.headerHeight), titles.y + titles.height + Theme.dp(10))

    Rectangle {
        width: parent.width
        height: header.implicitHeight - Theme.dp(8)

        gradient: Gradient {
            GradientStop {
                position: 0
                color: Qt.lighter(header.tone, 1.12)
            }
            GradientStop {
                position: 1
                color: header.tone
            }
        }

        Rectangle {
            anchors.top: parent.bottom
            width: parent.width
            height: Theme.dp(6)
            color: Qt.rgba(0, 0, 0, 0.1)
        }
    }

    Glyph {
        id: glyph
        visible: header.icon !== ""
        x: Theme.dp(120)
        y: Theme.dp(50)
        width: Theme.dp(50)
        height: Theme.dp(50)
        kind: header.icon
        tint: header.iconColor
    }

    Tile {
        id: thumb
        visible: header.game !== null
        x: Theme.dp(120)
        y: Theme.dp(30)
        width: Theme.dp(84)
        height: Theme.dp(84)
        cornerRadius: Theme.dp(6)
        outlineShown: false
        game: header.game
    }

    Column {
        id: titles

        x: header.icon !== "" ? glyph.x + glyph.width + Theme.dp(18) : thumb.visible ? thumb.x + thumb.width + Theme.dp(24) : Theme.dp(120)
        y: Math.max(Theme.dp(22), glyph.y + glyph.height / 2 - height / 2)
        spacing: Theme.dp(2) * Math.max(1, Theme.textScale)

        Label {
            visible: header.subtitle !== ""
            text: header.subtitle
            color: "white"
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }

        Label {
            width: Math.min(implicitWidth, header.width - titles.x - Theme.dp(120))
            text: header.title
            elide: Text.ElideRight
            color: "white"
            font.weight: Font.Medium
            font.pixelSize: Theme.sp(Theme.fontTitle)
        }
    }

    Label {
        anchors.right: parent.right
        anchors.rightMargin: Theme.dp(120)
        anchors.verticalCenter: glyph.verticalCenter
        width: Math.max(0, Math.min(implicitWidth, header.width - anchors.rightMargin - titles.x - titles.width - Theme.dp(40)))
        text: header.trailing
        color: "white"
        elide: Text.ElideMiddle
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: Theme.dp(14)
        font.pixelSize: Theme.sp(26)
    }
}
