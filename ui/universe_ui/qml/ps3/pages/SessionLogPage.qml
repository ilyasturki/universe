import QtQuick
import "../core"
import "../sound"
import "../ui"
import "../../kit" as Kit

// What the game and its runner wrote during one session, on the console's full screen.
Kit.SessionLogPage {
    id: page

    flick: flick
    lineWidth: lines.width
    step: Theme.dp(260)
    textSize: Theme.sp(Theme.fontTiny)
    readonly property bool failed: store.logError !== "" && !store.logLoading
    readonly property var hints: (failed ? [
            {
                glyph: "A",
                label: "Try Again"
            }
        ] : [
            {
                glyph: "LT RT",
                label: "Page"
            }
        ]).concat([
        {
            glyph: "B",
            label: "Back"
        }
    ])

    Keys.onPressed: function (event) {
        if (event.key === Qt.Key_Left) {
            event.accepted = true;
            Sound.play("back");
            shell.pop();
        } else if (failed && !event.isAutoRepeat && api.keys.isAccept(event)) {
            event.accepted = true;
            Sound.play("ok");
            store.openLog(session);
        }
    }

    Frame {
        id: frame

        icon: "clock"
        title: page.when !== "" && page.when !== page.title ? page.title + "  ·  " + page.when : page.title
    }

    Label {
        anchors.centerIn: parent
        width: parent.width - Theme.dp(400)
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        text: page.status
        color: page.store.logError !== "" ? Theme.danger : Theme.textSecondary
    }

    Flickable {
        id: flick

        x: Theme.dp(110)
        y: frame.contentTop + Theme.dp(2)
        width: parent.width - 2 * x
        height: frame.contentBottom - y
        contentWidth: width
        contentHeight: lines.height + Theme.dp(48)
        interactive: false
        clip: true
        visible: page.log.length > 0 && !page.store.logLoading

        Behavior on contentY {
            id: scrollEase
            NumberAnimation {
                duration: Theme.durSlide
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.slide
            }
        }

        Column {
            id: lines
            y: Theme.dp(24)
            width: flick.width - Theme.dp(24)
            spacing: Theme.dp(6)

            Repeater {
                model: page.log

                Row {
                    id: entry

                    required property var modelData

                    width: lines.width
                    spacing: Theme.dp(16)

                    Label {
                        width: Theme.sp(110)
                        text: entry.modelData.time
                        color: Theme.textMuted
                        font.family: "monospace"
                        font.pixelSize: page.textSize
                    }

                    Label {
                        width: page.sourceWidth
                        text: entry.modelData.source
                        color: entry.modelData.error ? Theme.danger : entry.modelData.warning ? Theme.trophyGold : Theme.textSecondary
                        font.family: "monospace"
                        font.pixelSize: page.textSize
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: Theme.dp(14)
                    }

                    Label {
                        width: parent.width - Theme.sp(110) - Theme.dp(32) - page.sourceWidth
                        text: entry.modelData.message
                        color: entry.modelData.error ? Theme.danger : Theme.text
                        font.family: "monospace"
                        font.pixelSize: page.textSize
                        wrapMode: Text.WrapAnywhere
                    }
                }
            }
        }
    }

    Kit.Swipe {
        flickable: flick
        ease: scrollEase
    }

    Kit.Scrollbar {
        width: Theme.dp(3)
        shortest: Theme.dp(40)
        color: Theme.textSecondary
        track: Theme.well
        slideMs: Theme.durSlide
        anchors.left: flick.right
        anchors.leftMargin: Theme.dp(20)
        anchors.top: flick.top
        anchors.bottom: flick.bottom
        flickable: flick
    }
}
