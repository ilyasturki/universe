import QtQuick
import QtMultimedia
import "../core"
import "../../core/Format.js" as Format
import "../sound"
import "../ui"
import "../../ui" as Base
import "../../core" as Base
import "../../kit" as Kit
import "../../kit/Removal.js" as Removal

FocusScope {
    id: page

    objectName: "playerPage"
    property var shell: null
    property var args: ({})
    readonly property bool bare: true

    readonly property var store: api.screens.album
    readonly property var row: {
        var all = store.rows;
        return all.filter(function (r) {
            return r.session === args.session;
        })[0] || null;
    }
    readonly property var frames: row ? store.frameMap[row.session] || null : null
    readonly property var game: row ? api.allGames.byId(row.gameId) : null

    property bool footerShown: true
    readonly property QtObject player: Base.Clips.recording(video)
    Component.onDestruction: Base.Clips.release(player)
    readonly property bool playing: player.playbackState === MediaPlayer.PlayingState
    readonly property bool stopped: player.playbackState === MediaPlayer.StoppedState
    readonly property bool failed: player.error !== MediaPlayer.NoError
    readonly property real duration: player.duration > 0 ? player.duration : frames && frames.duration > 0 ? frames.duration * 1000 : row ? row.duration_s * 1000 : 0

    readonly property bool scrubbing: scrub.scrubbing
    readonly property real shownPos: scrub.shownPos

    readonly property var hints: [
        {
            glyph: "Start",
            label: footerShown ? "Hide Footer" : "Show Footer"
        },
        {
            glyph: "Y",
            label: playing ? "Pause" : "Play"
        },
        {
            glyph: "X",
            label: "Journal entry",
            dim: !(row && row.hasJournal)
        },
        {
            glyph: "B",
            label: "Back"
        },
        {
            glyph: "A",
            label: "Menu"
        }
    ]

    signal closeRequested

    focus: true

    // Pushed from the album or the journal, neither of which loads the recordings: the game's rows are asked for once.
    property bool asked: false
    onArgsChanged: {
        if (row || asked || !args.session)
            return;
        asked = true;
        if (args.gameId)
            store.load(args.gameId);
        else
            store.loadAll();
    }

    // args arrive after onCompleted (Loader.onLoaded), so play starts on the first row.
    property bool started: false
    onRowChanged: {
        if (row && !started) {
            started = true;
            store.select(row.session);
            player.source = row.url;
            player.play();
        }
    }

    function togglePlay() {
        if (!row || !row.url) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        if (playing)
            player.pause();
        else
            player.play();
        wake();
    }

    function openJournal() {
        if (!(row && row.hasJournal)) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        player.pause();
        shell.push("pages/ArticlePage.qml", {
            session: row.session,
            gameId: row.gameId
        });
    }

    function wake() {
        footer.awake = true;
        idleTimer.restart();
    }

    Connections {
        target: api.focus
        function onChanged() {
            if (!api.focus.active && page.playing) {
                player.pause();
                page.wake();
            }
        }
    }

    function leave() {
        player.stop();
        page.closeRequested();
    }

    function menu() {
        Sound.play("ok");
        var items = row && row.hasJournal ? [
            {
                label: "Open journal entry",
                act: "journal"
            }
        ] : [];
        items.push({
            label: "Show file name",
            act: "name"
        });
        items.push({
            label: "Remove recording…",
            act: "remove"
        });
        shell.menu(row ? row.gameTitle + " · " + row.dateText : "", items, function (act) {
            if (act === "journal") {
                player.pause();
                shell.push("pages/ArticlePage.qml", {
                    session: row.session,
                    gameId: row.gameId
                });
            } else if (act === "remove") {
                player.pause();
                Removal.recording(shell, api.screens, row, function () {
                    leave();
                });
            } else {
                shell.showToast(row ? row.path : "");
            }
        });
    }

    Timer {
        id: idleTimer
        interval: 2600
        onTriggered: footer.awake = false
    }

    Base.Scrubber {
        id: scrub
        player: page.player
        duration: page.duration
        active: page.activeFocus
        onWoke: page.wake()
    }

    Keys.onPressed: function (event) {
        var arrow = event.key === Qt.Key_Left || event.key === Qt.Key_Right;
        if (event.isAutoRepeat && !arrow)
            return;
        if (api.keys.isMenu(event)) {
            event.accepted = true;
            Sound.play("select");
            footerShown = !footerShown;
            wake();
        } else if (api.keys.isCancel(event)) {
            event.accepted = true;
            Sound.play("back");
            leave();
        } else if (api.keys.isAccept(event)) {
            event.accepted = true;
            menu();
        } else if (api.keys.isFilters(event)) {
            event.accepted = true;
            togglePlay();
        } else if (api.keys.isDetails(event)) {
            event.accepted = true;
            openJournal();
        } else if (arrow) {
            event.accepted = true;
            if (!event.isAutoRepeat)
                Sound.play("tick");
            scrub.stepBy(event.key === Qt.Key_Left ? -1 : 1, event.isAutoRepeat);
        } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
            event.accepted = true;
            wake();
        }
    }

    Keys.onReleased: function (event) {
        if (!event.isAutoRepeat && (event.key === Qt.Key_Left || event.key === Qt.Key_Right))
            scrub.release();
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.stage
    }

    Grid {
        id: mosaic
        anchors.fill: parent
        columns: 4
        visible: page.stopped || page.failed

        Repeater {
            model: 16

            Item {
                width: mosaic.width / 4
                height: mosaic.height / 4

                Image {
                    anchors.fill: parent
                    source: page.frames ? page.frames.frames[index] : ""
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    opacity: status === Image.Ready ? 1.0 : 0.0

                    Behavior on opacity {
                        Ease {
                            duration: Theme.durFade
                        }
                    }
                }
            }
        }
    }

    VideoOutput {
        id: video
        anchors.fill: parent
        visible: !page.stopped && !page.failed
    }

    Connections {
        target: page.player
        function onErrorOccurred(error, message) {
            page.wake();
        }
    }

    Kit.PictureTouch {
        onWoke: {
            page.footerShown = true;
            page.wake();
        }
    }

    Column {
        anchors.centerIn: parent
        spacing: Theme.dp(12)
        visible: page.failed

        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "This recording cannot be played."
            color: Theme.onArt
        }

        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            width: page.width - Theme.dp(400)
            horizontalAlignment: Text.AlignHCenter
            text: page.row ? page.row.path : ""
            color: Theme.onArtMuted
            elide: Text.ElideMiddle
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: Theme.dp(14)
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }
    }

    Rectangle {
        anchors.centerIn: parent
        width: Theme.dp(120)
        height: width
        radius: width / 2
        color: Theme.stageScrim
        visible: !page.playing && !page.failed && !page.stopped

        Glyph {
            anchors.centerIn: parent
            anchors.horizontalCenterOffset: Theme.dp(4)
            width: Theme.dp(60)
            height: width
            kind: "play"
            tint: Theme.onArt
        }

        Kit.Touch {
            objectName: "playTouch"
            direct: true
            action: "Filters"
        }
    }

    Item {
        id: footer

        property bool awake: true
        readonly property bool shown: page.footerShown && (!page.playing || awake || page.scrubbing)
        readonly property real fraction: page.duration > 0 ? page.shownPos / page.duration : 0

        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: Theme.dp(220)
        enabled: shown
        opacity: shown ? 1.0 : 0.0

        Behavior on opacity {
            Ease {
                duration: Theme.durQuick
            }
        }

        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop {
                    position: 0.0
                    color: Theme.stageClear
                }
                GradientStop {
                    position: 1.0
                    color: Theme.stageScrimStrong
                }
            }
        }

        Item {
            id: bar

            x: Theme.dp(72)
            width: parent.width - x * 2
            y: Theme.dp(98)
            height: Theme.dp(5)

            Rectangle {
                anchors.fill: parent
                radius: height / 2
                color: Theme.stageTrack
            }

            Rectangle {
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: parent.width * footer.fraction
                radius: height / 2
                color: Theme.accentStrong
            }

            Rectangle {
                id: knob
                x: parent.width * footer.fraction - width / 2
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.dp(24)
                height: width
                radius: width / 2
                color: Theme.onArt
                scale: page.scrubbing ? 1.3 : 1.0

                Behavior on scale {
                    Ease {
                        duration: Theme.durQuick
                    }
                }
            }

            Kit.BarTouch {
                height: Theme.dp(80)
                onPicked: fraction => scrub.seekTo(fraction * page.duration)
            }

            Rectangle {
                id: peek

                readonly property int frame: Math.max(0, Math.min(15, Math.floor(footer.fraction * 16)))
                readonly property string source: page.frames ? page.frames.frames[frame] : ""

                width: Theme.dp(300)
                height: Math.round(width * 9 / 16)
                x: Math.max(0, Math.min(parent.width - width, knob.x + knob.width / 2 - width / 2))
                anchors.bottom: parent.top
                anchors.bottomMargin: Theme.dp(26)
                radius: Theme.dp(4)
                color: Theme.stagePanel
                border.width: Theme.dp(2)
                border.color: Theme.onArt
                opacity: page.scrubbing ? 1.0 : 0.0
                visible: opacity > 0.01

                Behavior on opacity {
                    Ease {
                        duration: Theme.durQuick
                    }
                }

                Image {
                    anchors.fill: parent
                    anchors.margins: Theme.dp(2)
                    source: peek.source
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                }

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: Theme.dp(8)
                    width: peekTime.implicitWidth + Theme.dp(20)
                    height: Theme.dp(34)
                    radius: Theme.dp(3)
                    color: Theme.stageScrimStrong

                    Label {
                        id: peekTime
                        anchors.centerIn: parent
                        text: Format.clockTime(page.shownPos / 1000)
                        color: Theme.onArt
                        font.pixelSize: Theme.sp(Theme.fontTiny)
                    }
                }
            }
        }

        Label {
            anchors.right: bar.right
            y: bar.y - Theme.dp(18) - height
            text: Format.clockTime(page.shownPos / 1000) + "  /  " + Format.clockTime(page.duration / 1000)
            color: Theme.onArt
            font.pixelSize: Theme.sp(Theme.fontTiny)
        }

        HintBar {
            objectName: "playerHints"
            anchors.left: parent.left
            anchors.right: parent.right
            y: footer.height - height + Theme.dp(4)
            visible: !(page.shell && page.shell.modal)
            hints: page.hints
            ink: Theme.onArt
            muted: Theme.onArtDim
            glyphFill: Theme.onArt
            glyphInk: Theme.onArtGlyphInk
            plate: Qt.rgba(1, 1, 1, 0.16)
            plateEdge: Qt.rgba(1, 1, 1, 0.3)
        }
    }

    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: Theme.dp(4)
        color: Theme.stageTrackDim
        visible: !footer.shown && !page.stopped

        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: parent.width * footer.fraction
            color: Theme.accentStrong
        }
    }
}
