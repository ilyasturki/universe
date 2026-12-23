import QtQuick
import QtQuick.Window
import "core"
import "kit" as Kit
import "ui"

Window {
    id: overlay
    objectName: "homeOverlay"

    readonly property real unit: Math.max(0.66, height / 1080)

    color: "transparent"
    flags: Qt.FramelessWindowHint
    title: "Universe home"
    visible: false

    Loader {
        anchors.fill: parent
        source: api.theme.overlay
        focus: true
    }

    // Alone over the game, and for an installed theme whose QML cannot open it, HOME is answered here: the overlay opens and closes.
    Connections {
        target: api.home
        enabled: api.home.overlayOnly || api.theme.installed
        function onPressed() {
            if (api.home.open)
                api.home.closeDock();
            else if (api.home.shown !== "game")
                return;
            else if (api.theme.holdMs > 0)
                api.home.toLauncher();
            else
                api.home.openDock();
        }
    }

    // An unlock over the game, whichever look: Home keeps the window painted (and the game's input) while it shows.
    Column {
        id: unlocks
        objectName: "unlocks"

        readonly property real s: overlay.height > 0 ? overlay.height / 1080 : 1

        readonly property var look: api.theme.card

        anchors.top: api.theme.unlockTop ? parent.top : undefined
        anchors.bottom: api.theme.unlockTop ? undefined : parent.bottom
        anchors.topMargin: 36 * s
        anchors.bottomMargin: 36 * s + ask.fromBottom
        anchors.right: parent.right
        anchors.rightMargin: 36 * s + ask.fromRight
        spacing: 12 * s
        z: 5

        Repeater {
            objectName: "unlockCards"

            model: ListModel {
                id: shown
            }

            Rectangle {
                id: card

                readonly property string own: api.theme.unlockCard

                width: 560 * unlocks.s
                height: 104 * unlocks.s
                radius: 20 * unlocks.s
                color: own === "" ? unlocks.look.fill || "#1b1d24" : "transparent"
                border.width: own === "" ? 1 : 0
                border.color: unlocks.look.edge || Qt.rgba(1, 1, 1, 0.16)
                opacity: 0

                Component.onCompleted: life.start()

                SequentialAnimation {
                    id: life
                    NumberAnimation {
                        target: card
                        property: "opacity"
                        to: 1
                        duration: 220
                        easing.type: Easing.OutCubic
                    }
                    // The fades and a margin: the whole card sits inside the overlay's lift.
                    PauseAnimation {
                        duration: api.home.bannerMs - 700
                    }
                    NumberAnimation {
                        target: card
                        property: "opacity"
                        to: 0
                        duration: 300
                    }
                    ScriptAction {
                        // Removing the card ends this script: the word goes first.
                        script: {
                            api.home.bannerDone();
                            shown.remove(0);
                        }
                    }
                }

                Loader {
                    anchors.fill: parent
                    source: card.own
                    onLoaded: {
                        item.name = model.name;
                        item.description = model.description;
                        item.icon = model.icon;
                        item.rarityText = model.rarityText;
                        if ("grade" in item)
                            item.grade = model.grade || "";
                        item.unit = Qt.binding(() => unlocks.s);
                        item.shown = Qt.binding(() => card.opacity);
                    }
                }

                AchievementBadge {
                    id: badge
                    visible: card.own === ""
                    anchors.left: parent.left
                    anchors.leftMargin: 18 * unlocks.s
                    anchors.verticalCenter: parent.verticalCenter
                    width: 68 * unlocks.s
                    height: width
                    icon: model.icon
                    color: Qt.alpha(unlocks.look.ink || "white", 0.1)
                    tint: unlocks.look.ink || Theme.text
                }

                Column {
                    visible: card.own === ""
                    anchors.left: badge.right
                    anchors.leftMargin: 18 * unlocks.s
                    anchors.right: parent.right
                    anchors.rightMargin: 22 * unlocks.s
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4 * unlocks.s

                    Text {
                        text: api.theme.unlocked + (model.rarityText !== "" ? "  ·  " + model.rarityText : "")
                        color: unlocks.look.muted || Qt.rgba(0.949, 0.953, 0.961, 0.6)
                        font.family: unlocks.look.family || Theme.sans
                        font.weight: Font.DemiBold
                        font.letterSpacing: 1.5 * unlocks.s
                        font.pixelSize: 15 * unlocks.s
                    }

                    Text {
                        width: parent.width
                        text: model.name
                        color: unlocks.look.ink || "#f2f3f5"
                        font.family: unlocks.look.family || Theme.sans
                        font.weight: Font.DemiBold
                        font.pixelSize: 26 * unlocks.s
                        elide: Text.ElideRight
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: Theme.dp(14)
                    }

                    Text {
                        width: parent.width
                        visible: text !== ""
                        text: model.description
                        color: unlocks.look.muted || Qt.rgba(0.949, 0.953, 0.961, 0.66)
                        font.family: unlocks.look.family || Theme.sans
                        font.pixelSize: 18 * unlocks.s
                        elide: Text.ElideRight
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: Theme.dp(14)
                    }
                }
            }
        }

        Rectangle {
            anchors.right: parent.right
            visible: api.home.bannersWaiting > 0
            width: moreText.implicitWidth + 44 * unlocks.s
            height: 48 * unlocks.s
            radius: height / 2
            color: unlocks.look.fill || "#1b1d24"
            border.width: 1
            border.color: unlocks.look.edge || Qt.rgba(1, 1, 1, 0.16)

            Text {
                id: moreText
                anchors.centerIn: parent
                text: "+" + api.home.bannersWaiting + " more unlocked"
                color: unlocks.look.ink || Qt.rgba(0.949, 0.953, 0.961, 0.8)
                font.family: unlocks.look.family || Theme.sans
                font.weight: Font.DemiBold
                font.pixelSize: 18 * unlocks.s
            }
        }

        Connections {
            target: api.home
            function onAchievementUnlocked(item) {
                shown.append({
                    name: item.name,
                    description: item.description,
                    icon: item.icon,
                    rarityText: item.rarityText
                });
            }
        }
    }

    // The look's own volume level, at the window's scale: Theme.dp follows only the Universe look's root.
    Loader {
        id: osd
        objectName: "volumeOsd"

        anchors.fill: parent
        // A level says how high above its floor it rests, when not 120.
        anchors.bottomMargin: Math.max(0, ask.fromBottom + 24 * overlay.unit - (osd.item?.rest ?? 120 * overlay.unit))
        anchors.rightMargin: ask.fromRight
        source: api.theme.osd
        z: 5
        onLoaded: item.unit = Qt.binding(() => overlay.unit)
    }

    Kit.AskOverlay {
        id: ask

        anchors.fill: parent
        source: Qt.resolvedUrl(api.theme.ask)
        unit: overlay.unit
        z: 4
    }

    Rectangle {
        id: flash

        anchors.fill: parent
        color: "white"
        opacity: 0.0
        z: 10

        SequentialAnimation {
            id: flashAnim
            NumberAnimation {
                target: flash
                property: "opacity"
                to: 0.85
                duration: 40
            }
            NumberAnimation {
                target: flash
                property: "opacity"
                to: 0.0
                duration: 320
                easing.type: Easing.OutQuad
            }
        }

        Connections {
            target: api.home
            function onScreenshotGrabbed() {
                flashAnim.restart();
            }
        }
    }

    // A shot lost after its shutter, said over the game while Home holds the window up; an open dock says it in its own row.
    Item {
        objectName: "lostShot"

        readonly property real s: overlay.height > 0 ? overlay.height / 1080 : 1

        anchors.horizontalCenter: parent.horizontalCenter
        anchors.horizontalCenterOffset: -ask.fromRight / 2
        anchors.top: parent.top
        anchors.topMargin: 36 * s
        width: lostPill.width
        height: lostPill.height
        visible: !api.home.open && Notices.current !== null && Notices.current.key === "shotLost"
        z: 6

        NoticePill {
            id: lostPill
            maxWidth: (overlay.width - ask.fromRight) / 2
        }

        Connections {
            target: api.home
            function onScreenshotLost() {
                if (!api.home.open)
                    Notices.fail("Screenshot not saved", "shotLost");
            }
        }
    }
}
