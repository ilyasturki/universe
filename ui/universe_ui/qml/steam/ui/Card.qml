import QtQuick
import "../core"
import "../../kit" as Kit

// One entry of a feed row: a small label over a picture and a few lines.
Column {
    id: card

    // {label, art, icon, meta, title, sub, progress}
    property var entry: ({})
    property bool focused: false

    signal picked

    width: Theme.dp(Theme.cardWidth)
    spacing: Theme.dp(18)
    z: focused ? 2 : 1

    Label {
        text: card.entry.label
        color: Theme.newsLabel
        font.pixelSize: Theme.sp(Theme.fontTiny)
        font.weight: Font.ExtraBold
        font.capitalization: Font.AllUppercase
        font.letterSpacing: Theme.dp(1)
    }

    Rectangle {
        id: face

        width: parent.width
        height: body.y + body.height
        color: Theme.card
        scale: card.focused ? Theme.capsuleGrow : 1

        Behavior on scale {
            NumberAnimation {
                duration: card.focused ? Theme.durCardGrow : Theme.durCardShrink
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.curveOut
            }
        }

        Rectangle {
            width: parent.width
            height: Theme.dp(Theme.cardArtHeight)
            color: Theme.artShade

            Icon {
                anchors.centerIn: parent
                visible: picture.status !== Image.Ready
                width: Theme.dp(64)
                height: width
                kind: card.entry.icon || "journal"
                tint: Theme.textDisabled
            }

            Image {
                id: picture
                anchors.fill: parent
                source: card.entry.art || ""
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                sourceSize.width: 512
            }
        }

        Column {
            id: body

            x: Theme.dp(18)
            y: Theme.dp(Theme.cardArtHeight)
            width: parent.width - x * 2
            topPadding: Theme.dp(14)
            bottomPadding: Theme.dp(16)
            spacing: Theme.dp(4)

            Label {
                width: parent.width
                visible: text !== ""
                text: card.entry.meta || ""
                color: Theme.textMuted
                elide: Text.ElideRight
                font.pixelSize: Theme.sp(Theme.fontTiny)
            }

            Label {
                width: parent.width
                text: card.entry.title || ""
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
                font.pixelSize: Theme.sp(Theme.fontBody)
                font.weight: Font.DemiBold
            }

            Label {
                width: parent.width
                visible: text !== ""
                text: card.entry.sub || ""
                color: Theme.textSecondary
                elide: Text.ElideRight
                font.pixelSize: Theme.sp(Theme.fontSmall)
            }

            Rectangle {
                visible: card.entry.progress !== undefined
                width: parent.width
                height: Theme.dp(6)
                radius: height / 2
                color: Theme.toggleOff

                Rectangle {
                    width: parent.width * (card.entry.progress || 0)
                    height: parent.height
                    radius: parent.radius
                    color: Theme.accent
                }
            }
        }

        FocusOutline {
            target: face
            cornerRadius: 0
            shown: card.focused
        }

        Kit.Touch {
            current: card.focused
            action: ""
            onPicked: card.picked()
        }
    }
}
