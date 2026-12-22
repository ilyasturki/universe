import QtQuick
import "../core"
import "../sound"
import "../ui"
import "../../ui" as Base
import "../../kit" as Kit

// The release notes on the console's full screen.
FocusScope {
    id: page

    objectName: "changelogPage"
    property var shell: null
    property var args: ({})
    readonly property var hints: (fresh ? [
            {
                glyph: "A",
                label: "OK"
            }
        ] : []).concat([
        {
            glyph: "B",
            label: "Back"
        }
    ])
    signal closeRequested
    focus: true

    readonly property var store: api.screens.changelog
    readonly property bool fresh: args.fresh === true
    readonly property var releases: fresh ? store.pending : store.releases

    Component.onDestruction: if (fresh)
        store.dismiss()

    function maxScroll() {
        return Math.max(0, flick.contentHeight - flick.height);
    }

    function scroll(d) {
        var next = Math.max(0, Math.min(maxScroll(), flick.contentY + d * Theme.dp(260)));
        if (next === flick.contentY) {
            Sound.play("edge");
            return;
        }
        Sound.play("tick");
        flick.contentY = next;
    }

    Keys.onPressed: function (event) {
        var screen = api.keys.isScreenUp(event) || api.keys.isPageUp(event) ? -1 : api.keys.isScreenDown(event) || api.keys.isPageDown(event) ? 1 : 0;
        if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
            event.accepted = true;
            scroll(event.key === Qt.Key_Up ? -1 : 1);
        } else if (screen) {
            event.accepted = true;
            scroll(screen * 3);
        } else if (event.isAutoRepeat) {
            return;
        } else if (event.key === Qt.Key_Left || fresh && api.keys.isAccept(event)) {
            event.accepted = true;
            Sound.play(event.key === Qt.Key_Left ? "back" : "ok");
            shell.pop();
        } else if (event.key === Qt.Key_Right || api.keys.isAccept(event)) {
            event.accepted = true;
            Sound.play("edge");
        }
    }

    Frame {
        id: frame

        icon: "info"
        title: "What's New  ·  Universe " + (api.universe.version() || "development build")
    }

    Label {
        anchors.centerIn: parent
        visible: page.releases.length === 0
        text: "No release notes in this build."
        color: Theme.textSecondary
    }

    Flickable {
        id: flick

        x: Theme.dp(360)
        y: frame.contentTop + Theme.dp(2)
        width: parent.width - 2 * x
        height: frame.contentBottom - y
        contentWidth: width
        contentHeight: notes.height + Theme.dp(100)
        interactive: false
        clip: true

        Behavior on contentY {
            id: scrollEase
            NumberAnimation {
                duration: Theme.durSlide
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.slide
            }
        }

        Column {
            id: notes

            objectName: "changelogNotes"
            y: Theme.dp(40)
            width: flick.width
            spacing: Theme.dp(56)

            Repeater {
                model: page.releases

                Column {
                    id: release

                    required property var modelData

                    width: notes.width
                    spacing: Theme.dp(20)

                    Label {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: release.modelData.version
                        font.pixelSize: Theme.sp(Theme.fontHead)
                    }

                    Label {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: release.modelData.dateText
                        color: Theme.textSecondary
                        font.pixelSize: Theme.sp(Theme.fontSmall)
                    }

                    Repeater {
                        model: release.modelData.sections

                        Column {
                            id: section

                            required property var modelData

                            width: notes.width
                            spacing: Theme.dp(12)

                            Label {
                                width: parent.width
                                text: section.modelData.title
                                color: Theme.textSecondary
                                font.pixelSize: Theme.sp(Theme.fontSmall)
                            }

                            Repeater {
                                model: section.modelData.items

                                Item {
                                    id: note

                                    required property var modelData

                                    width: notes.width
                                    height: entry.height + (shot.height > 0 ? Theme.dp(16) + shot.height : 0)

                                    Label {
                                        text: "•"
                                        color: Theme.textSecondary
                                    }

                                    Label {
                                        id: entry

                                        x: Theme.dp(30)
                                        width: parent.width - x
                                        text: note.modelData.text
                                        textFormat: Text.RichText
                                        wrapMode: Text.WordWrap
                                        lineHeight: 1.3
                                    }

                                    Loader {
                                        id: shot

                                        x: entry.x
                                        y: entry.height + Theme.dp(16)
                                        width: Math.min(entry.width, Theme.dp(960))
                                        active: !!note.modelData.media
                                        sourceComponent: Base.ReleaseMedia {
                                            media: note.modelData.media
                                            store: page.store
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    Kit.Swipe {
        flickable: flick
        ease: scrollEase
    }
}
