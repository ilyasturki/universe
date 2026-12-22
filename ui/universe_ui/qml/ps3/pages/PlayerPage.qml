import QtQuick
import QtMultimedia
import "../core"
import "../sound"
import "../ui"
import "../../ui" as Base
import "../../core" as Base
import "../../kit/Removal.js" as Removal

// The console's video player: the recording full screen, its status over it for a moment, △ the control panel.
FocusScope {
    id: page

    objectName: "playerPage"
    property var shell: null
    property var args: ({})
    signal closeRequested
    focus: true

    readonly property var store: api.screens.album
    property string session: ""
    readonly property var row: {
        var all = store.rows;
        return all.filter(function (r) {
            return r.session === session;
        })[0] || null;
    }
    // The same game's recordings, oldest first, for Previous and Next.
    readonly property var siblings: {
        var mine = row;
        return mine ? store.rows.filter(function (r) {
            return r.gameId === mine.gameId;
        }).sort(function (a, b) {
            return a.session < b.session ? -1 : 1;
        }) : [];
    }
    readonly property int at: row ? siblings.findIndex(function (r) {
        return r.session === row.session;
    }) : -1
    readonly property var frames: row ? store.frameMap[row.session] || null : null
    property var entry: null

    property bool awake: true
    property bool details: false
    readonly property QtObject player: Base.Clips.recording(video)
    Component.onDestruction: Base.Clips.release(player)
    readonly property bool playing: player.playbackState === MediaPlayer.PlayingState
    readonly property bool stopped: player.playbackState === MediaPlayer.StoppedState
    readonly property bool failed: player.error !== MediaPlayer.NoError
    readonly property real duration: player.duration > 0 ? player.duration : frames && frames.duration > 0 ? frames.duration * 1000 : row ? row.duration_s * 1000 : 0
    readonly property bool scrubbing: scrub.scrubbing
    readonly property real shownPos: scrub.shownPos
    readonly property real fraction: duration > 0 ? Math.max(0, Math.min(1, shownPos / duration)) : 0
    readonly property bool gone: row === null && asked
    readonly property alias panelOpen: panel.open
    readonly property bool statusShown: row !== null && (!playing || awake || scrubbing || panel.open || details)

    readonly property var hints: panel.open || !statusShown ? [] : [
        {
            glyph: "Y",
            label: "Control Panel"
        },
        {
            glyph: "X",
            label: "Journal Entry",
            dim: !(row && row.hasJournal)
        },
        {
            glyph: "B",
            label: "Back"
        },
        {
            glyph: "A",
            label: failed ? "Try Again" : playing ? "Pause" : "Play"
        }
    ]

    // Pushed cold (from the gallery, an entry): the album is asked for the game's rows once.
    property bool asked: false
    function ensure() {
        if (row || asked || !session)
            return;
        asked = true;
        if (args.gameId)
            store.load(args.gameId);
        else
            store.loadAll();
    }

    onArgsChanged: {
        session = args.session || "";
        ensure();
    }

    property string started: ""
    onRowChanged: {
        if (!row || started === row.session)
            return;
        started = row.session;
        store.select(row.session);
        var line = (api.universe.journal(row.gameId) || []).filter(function (e) {
            return e.session === row.session;
        })[0];
        entry = line && (line.state || "written") === "written" ? line : null;
        start();
    }

    function start() {
        player.stop();
        player.source = "";
        player.source = row.url;
        player.play();
        wake();
    }

    function wake() {
        awake = true;
        idle.restart();
    }

    function togglePlay() {
        if (!row || !row.url) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        if (failed)
            start();
        else if (playing)
            player.pause();
        else
            player.play();
        wake();
    }

    function skip(d) {
        var next = at + d;
        if (next < 0 || next >= siblings.length) {
            Sound.play("edge");
            return;
        }
        scrub.release();
        session = siblings[next].session;
    }

    function openJournal() {
        if (!(row && row.hasJournal)) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        player.pause();
        shell.push("pages/ArticlePage.qml", {
            gameId: row.gameId,
            session: row.session
        });
    }

    function leave() {
        player.stop();
        page.closeRequested();
    }

    function remove() {
        if (!row)
            return;
        player.pause();
        Removal.recording(shell, api.screens, row, function () {
            page.leave();
        });
    }

    function openPanel() {
        if (!row) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        panel.show("play");
    }

    function stamp(ms) {
        var s = Math.max(0, Math.floor(ms / 1000));
        var h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), r = s % 60;
        var two = function (n) {
            return ("0" + n).slice(-2);
        };
        return (h > 0 ? h + ":" : "") + two(m) + ":" + two(r);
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

    Connections {
        target: page.player
        function onErrorOccurred(error, message) {
            page.wake();
        }
    }

    Timer {
        id: idle
        interval: 2600
        onTriggered: page.awake = false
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
        event.accepted = true;
        if (arrow) {
            if (!event.isAutoRepeat)
                Sound.play("tick");
            scrub.stepBy(event.key === Qt.Key_Left ? -1 : 1, event.isAutoRepeat);
        } else if (api.keys.isAccept(event)) {
            togglePlay();
        } else if (api.keys.isCancel(event)) {
            Sound.play("back");
            leave();
        } else if (api.keys.isFilters(event) || api.keys.isMenu(event)) {
            openPanel();
        } else if (api.keys.isDetails(event)) {
            openJournal();
        } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
            wake();
        } else {
            event.accepted = false;
        }
    }

    Keys.onReleased: function (event) {
        if (!event.isAutoRepeat && (event.key === Qt.Key_Left || event.key === Qt.Key_Right))
            scrub.release();
    }

    Rectangle {
        anchors.fill: parent
        color: "#000000"
    }

    // Stopped: the session as its sixteen frames.
    Grid {
        id: mosaic
        anchors.fill: parent
        columns: 4
        visible: page.stopped || page.failed

        Repeater {
            model: 16

            Image {
                required property int index

                width: mosaic.width / 4
                height: mosaic.height / 4
                source: page.frames ? page.frames.frames[index] : ""
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                opacity: 0.45
            }
        }
    }

    VideoOutput {
        id: video
        anchors.fill: parent
        visible: !page.stopped && !page.failed
    }

    TapHandler {
        enabled: !panel.open
        onTapped: page.statusShown ? page.openPanel() : page.wake()
    }

    Column {
        anchors.centerIn: parent
        spacing: Theme.dp(12)
        visible: page.failed || page.gone

        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            text: page.gone ? "This recording is gone." : "This recording cannot be played."
            font.pixelSize: Theme.sp(Theme.fontTitle)
        }

        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(implicitWidth, page.width - Theme.dp(400))
            visible: page.row !== null
            text: page.row ? page.row.path : ""
            color: Theme.textSecondary
            elide: Text.ElideMiddle
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }
    }

    Item {
        id: status

        anchors.fill: parent
        opacity: page.statusShown ? 1.0 : 0.0
        visible: opacity > 0.01

        Behavior on opacity {
            NumberAnimation {
                duration: Theme.durFade
            }
        }

        Rectangle {
            width: parent.width
            height: Theme.dp(260)
            gradient: Gradient {
                GradientStop {
                    position: 0.0
                    color: Qt.rgba(0, 0, 0, 0.75)
                }
                GradientStop {
                    position: 1.0
                    color: Qt.rgba(0, 0, 0, 0)
                }
            }
        }

        Rectangle {
            width: parent.width
            height: Theme.dp(260)
            anchors.bottom: parent.bottom
            gradient: Gradient {
                GradientStop {
                    position: 0.0
                    color: Qt.rgba(0, 0, 0, 0)
                }
                GradientStop {
                    position: 1.0
                    color: Qt.rgba(0, 0, 0, 0.8)
                }
            }
        }

        Column {
            x: Theme.dp(96)
            y: Theme.dp(64)
            width: Theme.hp(900)
            spacing: Theme.dp(4)

            Label {
                width: parent.width
                text: page.row ? page.row.gameTitle : ""
                font.pixelSize: Theme.sp(Theme.fontTitle)
            }

            Label {
                width: parent.width
                text: page.row ? [page.row.dateText, page.row.sizeText, page.siblings.length > 1 ? (page.at + 1) + " / " + page.siblings.length : ""].filter(Boolean).join("   ") : ""
                font.pixelSize: Theme.sp(Theme.fontSmall)
            }

            Label {
                width: parent.width
                visible: page.details
                text: page.row ? page.row.path : ""
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                maximumLineCount: 3
                font.pixelSize: Theme.sp(Theme.fontTiny)
            }
        }

        Column {
            anchors.right: parent.right
            anchors.rightMargin: Theme.dp(96)
            y: Theme.dp(64)
            width: Theme.hp(640)
            spacing: Theme.dp(6)
            visible: page.entry !== null

            Label {
                width: parent.width
                horizontalAlignment: Text.AlignRight
                text: page.entry ? page.entry.title || "" : ""
                font.pixelSize: Theme.sp(Theme.fontSmall)
                bold: true
            }

            Label {
                width: parent.width
                horizontalAlignment: Text.AlignRight
                visible: text !== ""
                text: page.entry && page.entry.next_up ? "Next up: " + page.entry.next_up : ""
                wrapMode: Text.WordWrap
                maximumLineCount: 3
                font.pixelSize: Theme.sp(Theme.fontTiny)
            }
        }

        Item {
            id: timeline

            x: Theme.dp(96)
            width: parent.width - 2 * x
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.dp(96)
            height: Theme.dp(64)

            XIcon {
                anchors.verticalCenter: clockText.verticalCenter
                width: Theme.dp(28)
                height: width
                kind: page.stopped ? "stop" : page.playing ? "play" : "pause"
            }

            Label {
                id: clockText
                x: Theme.dp(44)
                text: page.stamp(page.shownPos) + " / " + page.stamp(page.duration)
                font.pixelSize: Theme.sp(Theme.fontSmall)
            }

            Item {
                id: bar

                anchors.bottom: parent.bottom
                width: parent.width
                height: Theme.dp(page.scrubbing ? 10 : 6)

                Rectangle {
                    anchors.fill: parent
                    color: Qt.rgba(1, 1, 1, 0.25)
                }

                Rectangle {
                    width: parent.width * page.fraction
                    height: parent.height
                    color: Theme.text
                }

                Item {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width
                    height: Theme.dp(44)

                    TapHandler {
                        gesturePolicy: TapHandler.ReleaseWithinBounds
                        onTapped: function (point) {
                            scrub.seekTo(point.position.x / parent.width * page.duration);
                        }
                    }
                }

                // While seeking: the frame under the play head.
                Image {
                    readonly property int frame: Math.max(0, Math.min(15, Math.floor(page.fraction * 16)))

                    width: Theme.dp(300)
                    height: Math.round(width * 9 / 16)
                    x: Math.max(0, Math.min(parent.width - width, parent.width * page.fraction - width / 2))
                    anchors.bottom: parent.top
                    anchors.bottomMargin: Theme.dp(60)
                    visible: page.scrubbing && !panel.open && status === Image.Ready
                    source: page.frames ? page.frames.frames[frame] : ""
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                }
            }
        }
    }

    ControlPanel {
        id: panel

        objectName: "playerPanel"
        items: {
            var out = [
                {
                    act: "previous",
                    label: "Previous",
                    shape: "previous",
                    dim: page.at <= 0
                },
                {
                    act: "rewind",
                    label: "Back 10 s",
                    shape: "rewind"
                },
                {
                    act: "play",
                    label: page.playing ? "Pause" : "Play",
                    icon: page.playing ? "pause" : "play"
                },
                {
                    act: "forward",
                    label: "Forward 10 s",
                    shape: "forward"
                },
                {
                    act: "next",
                    label: "Next",
                    shape: "next",
                    dim: page.at < 0 || page.at >= page.siblings.length - 1
                },
                {
                    act: "stop",
                    label: "Stop",
                    icon: "stop"
                },
                {
                    act: "journal",
                    label: "Journal Entry",
                    icon: "book",
                    dim: !(page.row && page.row.hasJournal)
                },
                {
                    act: "details",
                    label: "Information",
                    icon: "info"
                },
                {
                    act: "remove",
                    label: "Delete",
                    icon: "trash"
                }
            ];
            return out;
        }
        onDismissed: {
            page.forceActiveFocus();
            page.wake();
        }
        onPicked: function (act) {
            if (act === "play")
                page.togglePlay();
            else if (act === "rewind" || act === "forward") {
                scrub.stepBy(act === "rewind" ? -1 : 1, false);
                scrub.release();
            } else if (act === "previous" || act === "next")
                page.skip(act === "previous" ? -1 : 1);
            else if (act === "details")
                page.details = !page.details;
            else if (act === "stop")
                page.leave();
            else {
                panel.close();
                if (act === "journal")
                    page.openJournal();
                else
                    page.remove();
            }
        }
    }
}
