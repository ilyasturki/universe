import QtQuick
import "../core"
import "../sound"
import "../ui"
import "../../kit" as Kit
import "../../kit/Removal.js" as Removal

// A journal entry on the console's information screen: its title, the text, what comes next, the session's recording and pictures.
FocusScope {
    id: page

    objectName: "articlePage"
    property var shell: null
    property var args: ({})
    signal closeRequested
    focus: true

    readonly property var store: api.screens.news
    readonly property var row: {
        var all = store.rows;
        return all.filter(function (r) {
            return r.session === args.session && (!args.gameId || r.gameId === args.gameId);
        })[0] || null;
    }
    readonly property var images: row ? row.images : []
    readonly property bool pending: row !== null && row.state === "pending"
    readonly property bool blank: row !== null && (row.state === "none" || row.state === "deferred" || row.state === "failed")
    readonly property bool written: row !== null && row.state === "written"
    readonly property bool hasRecording: row !== null && row.hasRecording === true
    readonly property string recordingImage: {
        if (!row)
            return "";
        var hit = api.screens.media.rows.filter(function (r) {
            return r.kind === "recording" && r.session === row.session && r.gameId === row.gameId;
        })[0];
        return hit ? (api.screens.media.imageVersion, api.screens.media.image(hit.session)) : "";
    }

    // "text", "recording" or "images"
    property string zone: "text"
    property int shotIndex: 0
    property double now: Date.now()
    readonly property alias lightbox: viewer.open
    readonly property bool modal: lightbox

    readonly property var hints: {
        if (lightbox)
            return [];
        var out = [
            {
                glyph: "Y",
                label: "Options",
                dim: row === null
            }
        ];
        if (hasRecording)
            out.push({
                glyph: "X",
                label: "Play Recording"
            });
        out.push({
            glyph: "B",
            label: "Back"
        });
        var a = zone === "images" ? "View" : zone === "recording" ? "Play" : blank ? "Write" : written && (hasRecording || images.length > 0) ? "Next" : "";
        if (a !== "")
            out.push({
                glyph: "A",
                label: a
            });
        return out;
    }

    // Pushed cold (from the gallery, the player): the journal is asked for the game's rows once.
    property bool asked: false
    function ensure() {
        if (row || asked || !args.session)
            return;
        asked = true;
        if (args.gameId)
            store.load(args.gameId);
        else
            store.loadAll();
    }

    onArgsChanged: ensure()
    onRowChanged: if (!row) {
        zone = "text";
        viewer.open = false;
    }

    Timer {
        interval: 1000
        running: page.pending
        repeat: true
        onTriggered: page.now = Date.now()
    }

    function elapsed(startedAt) {
        var s = Math.round((now - Date.parse(startedAt)) / 1000);
        if (isNaN(s))
            return "";
        s = Math.max(0, s);
        if (s < 60)
            return s + " s";
        if (s < 3600)
            return Math.floor(s / 60) + " min";
        return Math.floor(s / 3600) + " h " + ("0" + Math.floor((s % 3600) / 60)).slice(-2);
    }

    readonly property string note: {
        if (!row)
            return "";
        var a = Theme.buttonName("A");
        if (pending)
            return "The journal module is writing this entry: " + elapsed(row.started_at) + " so far. It shows up here when it is done.";
        if (row.state === "none")
            return "Nobody wrote about this session yet. " + a + " asks the journal module for its entry.";
        if (row.state === "deferred")
            return row.reason + ". Another try " + row.retryText + ", or ask for one now with " + a + ".";
        if (row.state === "failed")
            return row.reason + ". Ask for another try with " + a + ".";
        return "";
    }

    function maxScroll() {
        return Math.max(0, flick.contentHeight - flick.height);
    }

    function scroll(d, held) {
        var next = Math.max(0, Math.min(maxScroll(), flick.contentY + d * Theme.dp(240)));
        if (next === flick.contentY) {
            if (d > 0 && !held)
                below();
            else if (!held)
                Sound.play("edge");
            return;
        }
        Sound.play("tick");
        flick.contentY = next;
    }

    function reveal(item) {
        var top = item.y + body.y;
        Theme.reveal(flick, top, top + item.height + Theme.dp(40), flick.height);
    }

    function below() {
        if (hasRecording && zone === "text") {
            Sound.play("tick");
            zone = "recording";
            reveal(recording);
        } else if (images.length > 0 && zone !== "images") {
            Sound.play("tick");
            zone = "images";
            reveal(shots);
        } else {
            Sound.play("edge");
        }
    }

    function above() {
        Sound.play("tick");
        if (zone === "images" && hasRecording) {
            zone = "recording";
            reveal(recording);
        } else {
            zone = "text";
        }
    }

    function write(again) {
        if (!row || pending) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        store.write(row.gameId, row.session, again);
    }

    function playRecording() {
        if (!hasRecording) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        shell.push("pages/PlayerPage.qml", {
            gameId: row.gameId,
            session: row.session
        });
    }

    function openShot(i) {
        Sound.play("ok");
        zone = "images";
        shotIndex = i;
        viewer.show(i);
    }

    function options() {
        if (!row) {
            Sound.play("edge");
            return;
        }
        var items = [];
        if (hasRecording)
            items.push({
                label: "Play Recording",
                act: "recording"
            });
        if (blank)
            items.push({
                label: row.state === "none" ? "Write the Entry" : "Try Again Now",
                act: "write"
            });
        if (written)
            items.push({
                label: "Write It Again",
                act: "rewrite"
            });
        if (row.state !== "none")
            items.push({
                label: pending ? "Cancel the Writing…" : "Delete Entry…",
                act: "remove",
                gap: true
            });
        if (items.length === 0) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        shell.showMenu({
            title: row.gameTitle + " · " + row.dateText,
            items: items
        }, function (i) {
            if (i < 0)
                return;
            var act = items[i].act;
            if (act === "recording")
                playRecording();
            else if (act === "write")
                write(false);
            else if (act === "rewrite")
                write(true);
            else
                Removal.entry(shell, api.screens, row, function () {
                    page.closeRequested();
                });
        });
    }

    Keys.onPressed: function (event) {
        var vertical = event.key === Qt.Key_Up || event.key === Qt.Key_Down;
        var arrow = event.key === Qt.Key_Left || event.key === Qt.Key_Right;
        if (event.isAutoRepeat && !arrow && !vertical)
            return;
        if (vertical) {
            event.accepted = true;
            var d = event.key === Qt.Key_Up ? -1 : 1;
            if (zone === "text")
                scroll(d, event.isAutoRepeat);
            else if (event.isAutoRepeat)
                return;
            else if (d > 0)
                below();
            else
                above();
        } else if (arrow) {
            event.accepted = true;
            if (zone === "images")
                shotIndex = Sound.stepped(shotIndex, event.key === Qt.Key_Left ? -1 : 1, images.length);
            else
                Sound.play("edge");
        } else if (api.keys.isAccept(event)) {
            event.accepted = true;
            if (zone === "images")
                openShot(shotIndex);
            else if (zone === "recording")
                playRecording();
            else if (blank)
                write(false);
            else if (written && (hasRecording || images.length > 0))
                below();
            else
                Sound.play("edge");
        } else if (api.keys.isCancel(event) && zone !== "text") {
            event.accepted = true;
            Sound.play("back");
            zone = "text";
            flick.contentY = 0;
        } else if (api.keys.isDetails(event)) {
            event.accepted = true;
            playRecording();
        } else if (api.keys.isFilters(event) || api.keys.isMenu(event)) {
            event.accepted = true;
            options();
        }
    }

    Frame {
        id: frame

        icon: "book"
        title: page.row ? "Journal · " + page.row.gameTitle : "Journal"
    }

    Label {
        anchors.centerIn: parent
        visible: page.row === null && page.asked && !page.store.loading
        text: "This entry is gone."
        color: Theme.textSecondary
    }

    Flickable {
        id: flick

        y: frame.contentTop + Theme.dp(2)
        width: parent.width
        height: frame.contentBottom - y
        contentWidth: width
        contentHeight: body.height + Theme.dp(60)
        interactive: false
        clip: true
        visible: page.row !== null

        Behavior on contentY {
            id: scrollEase
            NumberAnimation {
                duration: Theme.durSlide
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Theme.slide
            }
        }

        Column {
            id: body

            x: Theme.hp(360)
            y: Theme.dp(30)
            width: flick.width - 2 * x
            spacing: Theme.dp(22)

            Column {
                width: parent.width
                spacing: Theme.dp(6)

                Label {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: !page.row ? "" : page.pending ? "Writing the entry…" : page.row.state === "none" ? "No entry yet" : page.row.title
                    wrapMode: Text.WordWrap
                    maximumLineCount: 3
                    font.pixelSize: Theme.sp(Theme.fontHead)
                }

                Label {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: page.row ? [page.row.dateText, page.row.durationText, page.row.provider].filter(Boolean).join("   ") : ""
                    color: Theme.textSecondary
                    font.pixelSize: Theme.sp(Theme.fontSmall)
                }
            }

            Label {
                width: parent.width
                visible: text !== ""
                horizontalAlignment: Text.AlignHCenter
                text: page.note
                color: page.row && page.row.state === "failed" ? Theme.danger : Theme.textSecondary
                wrapMode: Text.WordWrap
                lineHeight: 1.3
            }

            Repeater {
                // A row with no entry says its piece above; its one paragraph is that same reason.
                model: page.row && !page.blank ? page.row.blocks : []

                Label {
                    required property string modelData

                    width: body.width
                    text: modelData
                    textFormat: Text.MarkdownText
                    wrapMode: Text.WordWrap
                    lineHeight: 1.2
                }
            }

            Column {
                width: parent.width
                spacing: Theme.dp(8)
                visible: page.row !== null && page.row.next_up !== ""

                Label {
                    text: "Next up"
                    color: Theme.textSecondary
                    font.pixelSize: Theme.sp(Theme.fontSmall)
                }

                Label {
                    width: parent.width
                    text: page.row ? page.row.next_up : ""
                    textFormat: Text.MarkdownText
                    wrapMode: Text.WordWrap
                    lineHeight: 1.2
                    bold: true
                }
            }

            Item {
                id: recording

                readonly property bool here: page.zone === "recording" && page.activeFocus

                width: parent.width
                height: Theme.dp(Theme.gameH) + Theme.dp(12)
                visible: page.hasRecording

                XIcon {
                    id: thumb

                    x: Theme.dp(6) + (Theme.dp(Theme.gameW) - width) / 2
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.dp(recording.here ? Theme.gameW : Theme.gameWOff)
                    height: Theme.dp(recording.here ? Theme.gameH : Theme.gameHOff)
                    kind: "film"
                    picture: page.recordingImage
                    glow: recording.here ? 0.6 : 0
                }

                Label {
                    id: playWords

                    x: Theme.dp(Theme.gameW) + Theme.dp(40)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth, parent.width - x)
                    text: "Play Recording" + (page.row && page.row.durationText ? "   " + page.row.durationText : "")
                    color: recording.here ? Theme.text : Theme.textSecondary
                    font.pixelSize: Theme.sp(recording.here ? Theme.fontTitle : Theme.fontRow)
                }

                Loader {
                    anchors.fill: playWords
                    z: -1
                    active: recording.here
                    sourceComponent: Glow {
                        source: playWords
                        level: 0.9
                    }
                }

                Kit.Touch {
                    current: recording.here
                    onPicked: page.zone = "recording"
                }
            }

            Item {
                id: shots

                readonly property real cardW: Theme.dp(384)
                readonly property real pitch: cardW + Theme.dp(24)
                readonly property real rowW: page.images.length * pitch - Theme.dp(24)

                width: parent.width
                height: Theme.dp(216)
                visible: page.images.length > 0

                Row {
                    x: shots.rowW < shots.width ? (shots.width - shots.rowW) / 2 : -Math.max(0, Math.min(page.shotIndex * shots.pitch - Theme.dp(96), shots.rowW - shots.width))
                    spacing: Theme.dp(24)

                    Repeater {
                        model: page.images

                        Image {
                            id: shot

                            required property var modelData
                            required property int index
                            readonly property bool here: page.zone === "images" && index === page.shotIndex

                            width: shots.cardW
                            height: shots.height
                            source: modelData
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            sourceSize.width: 640
                            opacity: here ? 1 : 0.55

                            Rectangle {
                                anchors.fill: parent
                                color: "transparent"
                                border.width: Theme.dp(2)
                                border.color: Theme.text
                                visible: shot.here
                            }

                            Kit.Touch {
                                direct: true
                                action: ""
                                onPicked: page.openShot(shot.index)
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

    ShotViewer {
        id: viewer
        z: 10
        images: page.images
        onClosed: {
            page.shotIndex = index;
            page.forceActiveFocus();
        }
    }
}
