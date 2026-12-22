import QtQuick
import "../core"
import "../../ui" as Base
import "../../kit" as Kit
import "Trophy.js" as Trophy

// One trophy of the list: its icon, its name over what it asks, and at the right when it was earned and how rare it is.
Item {
    id: card

    // An api.screens.achievements row.
    property var trophy: ({})
    property bool focused: false

    signal picked

    readonly property bool unlocked: trophy.unlocked === true
    readonly property int hidden: trophy.hidden || 0
    readonly property string grade: hidden > 0 ? "" : trophy.grade || ""
    readonly property color gradeColor: grade === "platinum" ? Theme.trophyPlatinum : grade === "gold" ? Theme.trophyGold : grade === "silver" ? Theme.trophySilver : Theme.trophyBronze

    Rectangle {
        anchors.fill: parent
        radius: Theme.dp(Theme.radiusCard)
        color: card.unlocked ? Qt.rgba(0.1, 0.11, 0.14, 0.9) : Qt.rgba(0.07, 0.075, 0.095, 0.86)
        border.width: 1
        border.color: Theme.glassEdge
    }

    Base.AchievementBadge {
        id: badge
        x: Theme.dp(20)
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.dp(64)
        height: width
        icon: card.trophy.icon || ""
        unlocked: card.unlocked
        checked: card.unlocked
        tint: Theme.text
    }

    Column {
        anchors.left: badge.right
        anchors.leftMargin: Theme.dp(22)
        anchors.right: side.left
        anchors.rightMargin: Theme.dp(20)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.dp(4)

        Label {
            width: parent.width
            text: card.hidden > 0 ? card.hidden + (card.hidden === 1 ? " hidden trophy" : " hidden trophies") : card.trophy.name || ""
            color: card.unlocked ? Theme.text : Theme.textSecondary
            elide: Text.ElideRight
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: Theme.dp(14)
            bold: true
            font.pixelSize: Theme.sp(26)
        }

        Label {
            width: parent.width
            visible: text !== ""
            text: card.trophy.description || ""
            color: Theme.textMuted
            elide: Text.ElideRight
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: Theme.dp(14)
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }
    }

    Base.MenuGlyph {
        id: cup
        objectName: "trophyGrade"
        property string grade: card.grade
        anchors.right: parent.right
        anchors.rightMargin: Theme.dp(22)
        anchors.verticalCenter: parent.verticalCenter
        width: Theme.dp(40)
        height: width
        visible: card.grade !== ""
        kind: "trophy"
        tint: card.gradeColor
        opacity: card.unlocked ? 1 : 0.4
    }

    Column {
        id: side
        anchors.right: cup.visible ? cup.left : parent.right
        anchors.rightMargin: cup.visible ? Theme.dp(18) : Theme.dp(22)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Theme.dp(4)

        Label {
            objectName: "trophyEarned"
            anchors.right: parent.right
            visible: card.unlocked
            text: Trophy.earned(card.trophy.unlockedAt, card.trophy.dateText)
            font.pixelSize: Theme.sp(Theme.fontTiny)
        }

        Label {
            anchors.right: parent.right
            visible: text !== ""
            text: [card.trophy.hardcore ? "Hardcore" : "", Trophy.rarity(card.trophy.rarity)].filter(Boolean).join("  ·  ")
            color: Theme.textMuted
            font.pixelSize: Theme.sp(Theme.fontTiny)
        }
    }

    FocusFrame {
        target: card
        shown: card.focused
        radius: Theme.dp(Theme.radiusCard)
        gap: Theme.dp(3)
        line: Theme.dp(3)
    }

    Kit.Touch {
        current: card.focused
        onPicked: card.picked()
    }
}
