import QtQuick
import "../core"
import "../sound"
import "../ui"
import "Entries.js" as Entries
import "GameActions.js" as GameActions
import "../../kit" as Kit
import "../../core/Format.js" as Format

FocusScope {
    id: page

    objectName: "softwareInfoPage"
    property var shell: null
    property var args: ({})
    readonly property var game: args && args.gameId ? api.allGames.byId(args.gameId) : null
    readonly property var hints: [
        {
            glyph: "Y",
            label: "Options"
        },
        {
            glyph: "B",
            label: "Back"
        },
        {
            glyph: "A",
            label: game && game.installing ? "View Download" : playing ? "Resume" : "Start"
        }
    ]

    signal closeRequested

    focus: true

    readonly property var screenshots: game && game.assets.screenshotList ? game.assets.screenshotList : []
    readonly property string description: game ? (game.description || game.summary || "") : ""
    readonly property bool playing: game !== null && game.id === (shell ? shell.playingId : "")
    property int shotIndex: 0
    property real flight: 1
    readonly property alias viewerOpen: viewer.open
    property var record: ({})

    readonly property var facts: {
        var g = game;
        if (!g)
            return [];
        var out = [];
        var add = function (label, value) {
            if (value !== undefined && value !== null && String(value) !== "")
                out.push({
                    label: label,
                    value: String(value)
                });
        };
        add("Developer", g.developerList.join(", "));
        add("Publisher", g.publisherList.join(", "));
        add("Release", g.releaseYear > 0 ? g.releaseYear : "");
        add("Genre", g.genreList.join(", "));
        add("Players", g.players > 1 ? "Up to " + g.players : g.players === 1 ? "Single player" : "");
        add("Platform", g.platform === "windows" ? "Windows" : g.platform === "linux" ? "Linux" : g.platform);
        add("Source", api.sourceNames[g.source] || g.source);
        add("Runner", g.runnerName || g.runner);
        add("Version", g.installedVersion);
        add("Updates", g.updateState);
        add("Play time", Format.playTime(g.playTime));
        add("Sessions", g.playCount > 0 ? g.playCount : "");
        var last = g.lastPlayed ? new Date(g.lastPlayed) : null;
        add("Last played", last && !isNaN(last.getTime()) && last.getFullYear() > 1971 ? Format.lastPlayed(last) : "");
        if (g.extra["metacritic"] !== undefined)
            add("Metacritic", g.extra["metacritic"][0]);
        add("Tags", g.tags.join(", "));
        var launch = record && record.launch ? record.launch : {};
        add("Program", launch.exe || "");
        add("Prefix", launch.prefix || "");
        return out;
    }

    function play() {
        if (!game) {
            Sound.play("edge");
            return;
        }
        if (game.installing) {
            Sound.play("ok");
            shell.push("pages/InstallPage.qml", {
                tab: 1
            });
        } else if (playing) {
            shell.resume();
        } else {
            shell.launch(game);
        }
    }

    function openShot(i) {
        if (screenshots.length === 0) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        shotIndex = Math.max(0, Math.min(screenshots.length - 1, i));
        viewer.show(shotIndex);
    }

    function maxScroll() {
        return Math.max(0, flick.contentHeight - flick.height);
    }

    function scroll(d) {
        var next = Math.max(0, Math.min(maxScroll(), flick.contentY + d * Theme.dp(240)));
        if (next === flick.contentY) {
            Sound.play("edge");
            return;
        }
        Sound.play("tick");
        flick.contentY = next;
    }

    function options() {
        if (!game) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        var id = game.id;
        var items = GameActions.options(game, playing).filter(function (i) {
            return i.act !== "info";
        });
        if (screenshots.length > 0)
            items.splice(1, 0, {
                label: "View Screenshots",
                act: "shots"
            });
        shell.showMenu({
            title: game.title,
            items: items
        }, function (i) {
            if (i < 0)
                return;
            var act = items[i].act;
            if (act === "play")
                page.play();
            else if (act === "shots")
                page.openShot(page.shotIndex);
            else
                page.shell.gameOption(act, id);
        });
    }

    onArgsChanged: {
        var g = args && args.gameId ? api.allGames.byId(args.gameId) : null;
        record = g ? (api.universe.game(g.id) || {}) : {};
        if (g)
            api.universe.checkVersions(g.id);
        var shot = args ? args.shot : undefined;
        if (shot !== undefined && shot !== null && g && g.assets.screenshotList.length > 0)
            Qt.callLater(function () {
                page.openShot(Number(shot));
            });
    }

    Keys.onPressed: function (event) {
        var vertical = event.key === Qt.Key_Up || event.key === Qt.Key_Down;
        var screen = api.keys.isScreenUp(event) ? -1 : api.keys.isScreenDown(event) ? 1 : 0;
        if (event.isAutoRepeat && !vertical && !screen)
            return;
        if (screen || vertical) {
            event.accepted = true;
            scroll(screen || (event.key === Qt.Key_Up ? -1 : 1));
        } else if (api.keys.isAccept(event)) {
            event.accepted = true;
            play();
        } else if (api.keys.isMenu(event) || api.keys.isFilters(event)) {
            event.accepted = true;
            options();
        } else if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
            event.accepted = true;
            if (screenshots.length === 0)
                Sound.play("edge");
            else
                shotIndex = Sound.stepped(shotIndex, event.key === Qt.Key_Left ? -1 : 1, screenshots.length);
        }
    }

    NumberAnimation on flight {
        from: 1
        to: 0
        duration: Theme.durSlide
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Theme.slide
    }

    Frame {
        id: frame

        icon: "info"
        title: "Information"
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

            y: Theme.dp(30)
            width: flick.width
            spacing: Theme.dp(20)

            XIcon {
                id: head

                anchors.horizontalCenter: parent.horizontalCenter
                width: Theme.dp(Theme.gameW * 0.7)
                height: Theme.dp(Theme.gameH * 0.7)
                kind: "pad"
                picture: page.game ? Entries.picture(page.game) : ""
                transform: [
                    Scale {
                        origin.x: head.width / 2
                        origin.y: head.height / 2
                        xScale: 1 + page.flight * 3 / 7
                        yScale: 1 + page.flight * 3 / 7
                    },
                    Translate {
                        x: (Theme.dp(Theme.catX) - page.width / 2) * page.flight
                        y: (Theme.dp(Theme.itemY) - flick.y - body.y - head.height / 2) * page.flight
                    }
                ]
            }

            Label {
                opacity: page.flight < 0.05 ? 1 : 0
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.min(implicitWidth, parent.width - Theme.dp(192))
                text: page.game ? page.game.title : ""
                wrapMode: Text.WordWrap
                horizontalAlignment: Text.AlignHCenter
                maximumLineCount: 2
                font.pixelSize: Theme.sp(Theme.fontTitle)
            }

            Column {
                opacity: page.flight < 0.05 ? 1 : 0
                width: parent.width
                spacing: Theme.dp(6)

                Repeater {
                    model: page.facts

                    Item {
                        required property var modelData

                        width: body.width
                        height: fact.height

                        Label {
                            width: body.width / 2 - Theme.dp(20)
                            horizontalAlignment: Text.AlignRight
                            text: parent.modelData.label
                            color: Theme.textSecondary
                            font.pixelSize: Theme.sp(Theme.fontRow)
                        }

                        Label {
                            id: fact

                            x: body.width / 2 + Theme.dp(18)
                            width: parent.width - x - Theme.dp(96)
                            text: parent.modelData.value
                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                            maximumLineCount: 3
                            font.pixelSize: Theme.sp(Theme.fontRow)
                        }
                    }
                }
            }

            Label {
                opacity: page.flight < 0.05 ? 1 : 0
                x: Theme.dp(360)
                width: parent.width - 2 * x
                text: page.description !== "" ? page.description : "No description of this game yet."
                wrapMode: Text.WordWrap
                lineHeight: 1.3
                horizontalAlignment: Text.AlignLeft
                font.pixelSize: Theme.sp(Theme.fontDesc)
            }

            Item {
                id: shots

                opacity: page.flight < 0.05 ? 1 : 0
                readonly property real cardW: Theme.dp(384)
                readonly property real pitch: cardW + Theme.dp(24)
                readonly property real rowW: page.screenshots.length * pitch - Theme.dp(24)

                width: parent.width
                height: Theme.dp(216)
                visible: page.screenshots.length > 0

                Row {
                    x: shots.rowW < shots.width ? (shots.width - shots.rowW) / 2 : -Math.max(0, Math.min(page.shotIndex * shots.pitch - Theme.dp(96), shots.rowW - shots.width + Theme.dp(96)))
                    spacing: Theme.dp(24)

                    Repeater {
                        model: page.screenshots

                        Image {
                            required property var modelData
                            required property int index

                            width: shots.cardW
                            height: shots.height
                            source: modelData
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            sourceSize.width: 640
                            opacity: index === page.shotIndex ? 1 : 0.55

                            Rectangle {
                                anchors.fill: parent
                                color: "transparent"
                                border.width: Theme.dp(2)
                                border.color: "#ffffff"
                                visible: parent.index === page.shotIndex
                            }

                            Kit.Touch {
                                current: parent.index === page.shotIndex
                                onPicked: page.openShot(parent.index)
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
        images: page.screenshots
        onClosed: {
            page.shotIndex = index;
            page.forceActiveFocus();
        }
    }
}
