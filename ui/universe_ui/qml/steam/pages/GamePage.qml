import QtQuick
import "../core"
import "../sound"
import "../ui"
import "../../kit" as Kit
import "../../core/Format.js" as Format

// A game's own page: its art, Play and what was played of it, then its activity, your things and its facts.
FocusScope {
    id: page

    objectName: "gamePage"
    property var shell: null
    property var args: ({})
    readonly property var game: args && args.gameId ? api.allGames.byId(args.gameId) : null
    readonly property var session: api.universe.currentSession
    readonly property bool playing: game !== null && session !== null && session !== undefined && session.id === game.id

    // "bar" Play and its two buttons, "tabs" the pills, "content" what the open tab holds.
    property string zone: "bar"
    property int barIndex: 0
    property int tab: 0
    property int cardIndex: 0
    readonly property var tabs: ["Activity", "Your Stuff", "Game Info"]
    readonly property string updateMark: game ? game.updateMark : ""
    // How far the page has scrolled under the focus: below the buttons, the tabs climb so a whole card shows.
    property real lift: zone === "bar" ? 0 : Theme.dp(220)

    Behavior on lift {
        Ease {}
    }

    readonly property bool launching: shell !== null && shell.launching && shell.splash.game === game
    // While the art grows over the screen, everything under it leaves by the bottom.
    readonly property real push: launching ? shell.splash.grown * (height - hero.y - hero.height) : 0

    readonly property var hints: zone === "bar" ? [
        {
            glyph: "B",
            label: "Back"
        },
        {
            glyph: "Start",
            label: "Options"
        },
        {
            glyph: "A",
            label: "Select"
        }
    ] : [
        {
            glyph: "B",
            label: "Back"
        },
        {
            glyph: "A",
            label: "Select"
        }
    ]

    signal closeRequested

    focus: true

    onArgsChanged: if (args && args.tab === "info") {
        tab = 2;
        zone = "content";
    }

    onGameChanged: {
        if (game) {
            api.screens.achievements.prime(game.id, game.source, game.achievementsTotal);
            api.universe.checkVersions(game.id);
        }
    }

    Component.onCompleted: Qt.callLater(function () {
        api.screens.news.loadAll();
        api.screens.shots.loadAll();
    })

    readonly property string art: {
        if (!game)
            return "";
        var a = game.assets;
        return [a.background, a.banner, a.boxFront].map(String).filter(Boolean)[0] || "";
    }

    readonly property var shots: {
        var version = api.screens.thumbs.version;
        return version >= 0 && game ? api.screens.shots.rows.filter(function (r) {
            return r.gameId === game.id;
        }) : [];
    }

    TabSlide {
        id: tabSlide
        tab: page.tab
        onShownChanged: {
            page.cardIndex = 0;
            info.contentY = 0;
        }
    }

    readonly property var cards: {
        if (!game || tabSlide.shown === 2)
            return [];
        var out = [];
        if (tabSlide.shown === 0) {
            api.screens.news.rows.filter(function (r) {
                return r.gameId === game.id && r.state === "written";
            }).slice(0, 8).forEach(function (r) {
                out.push({
                    label: "Journal",
                    art: r.images.length > 0 ? r.images[0] : page.art,
                    meta: r.dateText,
                    title: r.title,
                    page: "pages/NewsPage.qml"
                });
            });
            out.push({
                label: "Sessions",
                icon: "journal",
                meta: Format.playTime(game.playTime),
                title: "Play log",
                page: "pages/PlayLogPage.qml"
            });
            return out;
        }
        out.push({
            label: "Screenshots",
            icon: "camera",
            art: shots.length > 0 ? api.screens.thumbs.url(shots[0].thumb) : "",
            title: Format.plural(shots.length, "screenshot", "screenshots"),
            page: "pages/AlbumPage.qml"
        });
        if (game.achievementsTotal > 0 || game.achievementsNoted)
            out.push({
                label: "Achievements",
                icon: "chart",
                title: game.achievementsNoted ? "Achievements" : game.achievementsUnlocked + " of " + game.achievementsTotal + " unlocked",
                progress: game.achievementsNoted ? undefined : game.achievementsUnlocked / game.achievementsTotal,
                page: "pages/AchievementsPage.qml"
            });
        out.push({
            label: "Files",
            icon: "grid",
            title: "Manage files",
            page: "pages/DataPage.qml"
        });
        return out;
    }
    onCardsChanged: cardIndex = Math.max(0, Math.min(cardIndex, cards.length - 1))

    readonly property var facts: {
        if (!game)
            return [];
        return [["Developer", game.developerList.join(", ")], ["Publisher", game.publisherList.join(", ")], ["Genre", game.genreList.join(", ")], ["Release", game.releaseYear > 0 ? String(game.releaseYear) : ""], ["Version", game.installedVersion]].filter(function (f) {
            return f[1] !== "";
        });
    }

    function playLabel() {
        if (!game)
            return "Play";
        if (launching)
            return "Cancel";
        if (game.installing)
            return "Installing";
        return playing ? "Resume" : "Play";
    }

    function play() {
        if (!game)
            return;
        if (game.installing) {
            Sound.play("ok");
            shell.push("pages/InstallPage.qml", {
                tab: 1
            });
        } else if (playing) {
            shell.resume();
        } else {
            shell.launch(game, hero);
        }
    }

    function press(i) {
        barIndex = i;
        if (i === 0) {
            play();
        } else if (i === 1) {
            Sound.play("ok");
            shell.push("pages/ControllersPage.qml", {});
        } else if (game) {
            shell.gameMenu(game);
        }
    }

    function openCard(i) {
        cardIndex = i;
        var card = cards[i];
        if (!card)
            return;
        Sound.play("ok");
        shell.push(card.page, {
            gameId: game.id
        });
    }

    function setTab(d) {
        var next = tab + d;
        if (next < 0 || next >= tabs.length) {
            Sound.play("edge");
            return;
        }
        Sound.play("tab");
        tab = next;
    }

    function move(dx, dy) {
        if (zone === "bar") {
            if (dy > 0) {
                Sound.play("tick");
                zone = "tabs";
            } else if (dx)
                barIndex = Sound.stepped(barIndex, dx, 3, "tick");
            else
                Sound.play("edge");
        } else if (zone === "tabs") {
            if (dy) {
                Sound.play("tick");
                zone = dy < 0 ? "bar" : "content";
            } else
                setTab(dx);
        } else if (tab === 2) {
            if (dy < 0 && info.contentY <= 0) {
                Sound.play("tick");
                zone = "tabs";
            } else if (dy) {
                var max = Math.max(0, info.contentHeight - info.height);
                var next = Math.max(0, Math.min(max, info.contentY + dy * Theme.dp(160)));
                Sound.play(next === info.contentY ? "edge" : "tick");
                info.contentY = next;
            } else
                Sound.play("edge");
        } else {
            if (dy < 0) {
                Sound.play("tick");
                zone = "tabs";
            } else if (dx)
                cardIndex = Sound.stepped(cardIndex, dx, cards.length, "tick-tile");
            else
                Sound.play("edge");
        }
    }

    Keys.onLeftPressed: move(-1, 0)
    Keys.onRightPressed: move(1, 0)
    Keys.onUpPressed: move(0, -1)
    Keys.onDownPressed: move(0, 1)
    Keys.onPressed: function (event) {
        if (event.isAutoRepeat)
            return;
        if (api.keys.isAccept(event)) {
            event.accepted = true;
            if (zone === "bar")
                press(barIndex);
            else if (zone === "tabs")
                move(0, 1);
            else if (tab !== 2)
                openCard(cardIndex);
        } else if (api.keys.isMenu(event)) {
            event.accepted = true;
            if (game)
                shell.gameMenu(game);
        } else if (api.keys.isPrevPage(event) || api.keys.isNextPage(event)) {
            event.accepted = true;
            setTab(api.keys.isPrevPage(event) ? -1 : 1);
        } else if (api.keys.isCancel(event) && zone !== "bar") {
            event.accepted = true;
            Sound.play("back");
            zone = "bar";
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Theme.gameGround
    }

    // The art, washed out into the ground below it.
    Image {
        y: hero.height - page.lift
        width: parent.width
        height: parent.height - y
        source: page.art
        sourceSize.width: 24
        asynchronous: true
        opacity: 0.22

        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop {
                    position: 0.0
                    color: "#00000000"
                }
                GradientStop {
                    position: 1.0
                    color: Theme.gameGround
                }
            }
        }
    }

    Item {
        id: hero

        readonly property Item logoItem: logo

        y: -page.lift
        width: parent.width
        height: Theme.dp(498)

        Image {
            anchors.fill: parent
            source: page.art
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            sourceSize.width: 1920
        }

        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop {
                    position: 0.55
                    color: "#00000000"
                }
                GradientStop {
                    position: 1.0
                    color: "#b3000000"
                }
            }
        }

        Image {
            id: logo

            x: Theme.dp(54)
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.dp(40)
            width: Theme.dp(520)
            height: Theme.dp(200)
            source: page.game ? page.game.assets.logo : ""
            fillMode: Image.PreserveAspectFit
            horizontalAlignment: Image.AlignLeft
            verticalAlignment: Image.AlignBottom
            asynchronous: true
            sourceSize.width: 1040
        }

        Label {
            objectName: "gameTitle"
            x: Theme.dp(54)
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.dp(34)
            width: parent.width - x * 2
            visible: logo.status !== Image.Ready
            text: page.game ? page.game.title : ""
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            elide: Text.ElideRight
            font.pixelSize: Theme.sp(56)
            font.weight: Font.ExtraBold
        }
    }

    component Square: Rectangle {
        id: square

        property string kind: ""
        property string name: ""
        property int place: 0
        readonly property bool focused: page.activeFocus && page.zone === "bar" && page.barIndex === place

        width: Theme.dp(69)
        height: width
        radius: Theme.dp(Theme.radiusTile)
        color: focused ? Theme.text : Theme.focusFill

        Accessible.role: Accessible.Button
        Accessible.name: name
        Accessible.focusable: true
        Accessible.focused: focused

        Icon {
            anchors.centerIn: parent
            width: Theme.dp(34)
            height: width
            kind: square.kind
            tint: square.focused ? Theme.lightInk : Theme.text
        }

        Kit.Touch {
            direct: true
            action: ""
            onPicked: {
                page.zone = "bar";
                page.forceActiveFocus();
                page.press(square.place);
            }
        }
    }

    Item {
        anchors.fill: parent
        opacity: page.launching ? 1 - 0.6 * page.shell.splash.grown : 1
        transform: Translate {
            y: page.push
        }

        Item {
            id: bar

            y: Theme.dp(521) - page.lift
            width: parent.width
            height: Theme.dp(70)

            Rectangle {
                id: playButton
                objectName: "playButton"

                readonly property bool focused: page.activeFocus && page.zone === "bar" && page.barIndex === 0

                x: Theme.dp(54)
                width: Math.max(Theme.dp(297), playWord.width + Theme.dp(120))
                height: parent.height
                radius: Theme.dp(Theme.radiusTile)
                color: page.launching || page.playing ? Theme.accent : focused ? Theme.playLit : Theme.play
                // Focused, Play takes a pale inner edge and no outline around it.
                border.width: focused ? Theme.dp(2) : 0
                border.color: "#b4ffffff"

                Behavior on color {
                    ColorAnimation {
                        duration: 150
                    }
                }

                Accessible.role: Accessible.Button
                Accessible.name: page.playLabel()
                Accessible.focusable: true
                Accessible.focused: focused

                Row {
                    x: Theme.dp(36)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.dp(22)

                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.dp(26)
                        height: width
                        kind: page.launching ? "close" : "play"
                        tint: Theme.text
                    }

                    Label {
                        id: playWord
                        anchors.verticalCenter: parent.verticalCenter
                        text: page.playLabel()
                        font.pixelSize: Theme.sp(25)
                        font.weight: Font.Bold
                    }
                }

                Kit.Touch {
                    direct: true
                    action: ""
                    onPicked: {
                        page.zone = "bar";
                        page.forceActiveFocus();
                        if (page.launching)
                            page.shell.callOffLaunch();
                        else
                            page.press(0);
                    }
                }
            }

            Row {
                x: playButton.x + playButton.width + Theme.dp(34)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.dp(48)

                Label {
                    visible: page.launching
                    text: "Launching"
                    color: Theme.textMuted
                    font.pixelSize: Theme.sp(15)
                    font.weight: Font.ExtraBold
                    font.capitalization: Font.AllUppercase
                }

                Stat {
                    head: "Last played"
                    value: page.game ? Format.lastPlayed(page.game.lastPlayed) : ""
                }

                Stat {
                    head: "Play time"
                    value: page.game ? Format.playTime(page.game.playTime) : ""
                }

                Stat {
                    head: "Achievements"
                    value: page.game && page.game.achievementsTotal > 0 && !page.game.achievementsNoted ? page.game.achievementsUnlocked + "/" + page.game.achievementsTotal : ""
                }
            }

            Row {
                anchors.right: parent.right
                anchors.rightMargin: Theme.dp(54)
                spacing: Theme.dp(13)

                Square {
                    objectName: "controllerButton"
                    kind: "pad"
                    name: "Controllers"
                    place: 1
                }

                Square {
                    objectName: "gearButton"
                    kind: "gear"
                    name: "Options"
                    place: 2
                }
            }
        }

        Label {
            objectName: "gameStatus"
            x: Theme.dp(54)
            y: Theme.dp(599) - page.lift
            width: parent.width - x * 2
            text: {
                if (!page.game)
                    return "";
                if (page.game.installing)
                    return page.game.progress >= 0 ? "Installing " + Math.round(page.game.progress * 100) + "%" : "Installing";
                if (page.playing)
                    return "Running";
                return Format.updateMark(page.updateMark);
            }
            elide: Text.ElideRight
            color: page.updateMark ? Theme.accent : Theme.textSecondary
            font.pixelSize: Theme.sp(Theme.fontTiny)
        }

        Row {
            id: pills

            anchors.horizontalCenter: parent.horizontalCenter
            y: Theme.dp(629) - page.lift
            spacing: Theme.dp(8)

            Repeater {
                model: page.tabs

                Rectangle {
                    id: pill

                    readonly property bool open: index === page.tab
                    readonly property bool focused: page.activeFocus && page.zone === "tabs" && open

                    width: word.width + Theme.dp(56)
                    height: Math.max(Theme.dp(46), word.height + Theme.dp(12))
                    radius: height / 2
                    color: focused ? Theme.text : open ? Theme.pill : "#00ffffff"

                    Label {
                        id: word
                        anchors.centerIn: parent
                        text: modelData
                        color: pill.focused ? Theme.lightInk : pill.open ? Theme.text : Theme.textSecondary
                        font.pixelSize: Theme.sp(Theme.fontTab)
                        font.weight: Font.Bold
                        font.capitalization: Font.AllUppercase
                        font.letterSpacing: Theme.dp(1)
                    }

                    Kit.Touch {
                        current: pill.open
                        action: ""
                        onPicked: {
                            page.zone = "tabs";
                            page.forceActiveFocus();
                            page.setTab(index - page.tab);
                        }
                    }
                }
            }
        }

        ListView {
            id: feed
            objectName: "gameCards"

            x: 0
            y: pills.y + pills.height + Theme.dp(20)
            width: parent.width
            height: parent.height - y - Theme.dp(Theme.hintBarHeight)
            visible: tabSlide.shown !== 2
            opacity: tabSlide.fade
            transform: Translate {
                x: tabSlide.shift * width
            }
            orientation: ListView.Horizontal
            model: page.cards
            spacing: Theme.dp(Theme.tileGap)
            leftMargin: Theme.dp(54)
            rightMargin: Theme.dp(54)
            interactive: false
            keyNavigationEnabled: false
            highlightFollowsCurrentItem: false
            currentIndex: page.cardIndex

            onCurrentIndexChanged: {
                var pitch = Theme.dp(Theme.cardWidth) + spacing;
                var shift = Math.max(0, Math.min(currentIndex * pitch - pitch, count * pitch - spacing - width + leftMargin + rightMargin));
                contentX = shift - leftMargin;
            }

            Behavior on contentX {
                Ease {}
            }

            delegate: Card {
                entry: modelData
                focused: page.activeFocus && page.zone === "content" && index === page.cardIndex
                onPicked: {
                    page.zone = "content";
                    page.forceActiveFocus();
                    page.openCard(index);
                }
            }
        }

        Flickable {
            id: info
            objectName: "gameInfo"

            x: Theme.dp(54)
            y: feed.y
            width: parent.width - x * 2
            height: feed.height
            visible: tabSlide.shown === 2
            opacity: tabSlide.fade
            transform: Translate {
                x: tabSlide.shift * width
            }
            contentHeight: facts.height
            interactive: false
            clip: true

            Behavior on contentY {
                id: infoEase
                Ease {}
            }

            Column {
                id: facts

                width: parent.width
                spacing: Theme.dp(14)

                Label {
                    width: Math.min(parent.width, Theme.dp(1100))
                    visible: text !== ""
                    text: page.game ? (page.game.description || page.game.summary || "") : ""
                    wrapMode: Text.WordWrap
                    color: Theme.textSecondary
                    lineHeight: 1.25
                    font.pixelSize: Theme.sp(Theme.fontSmall)
                }

                Repeater {
                    model: page.facts

                    Row {
                        spacing: Theme.dp(16)

                        Label {
                            width: Theme.dp(180)
                            text: modelData[0]
                            color: Theme.textMuted
                            font.pixelSize: Theme.sp(Theme.fontSmall)
                            font.weight: Font.Bold
                        }

                        Label {
                            width: info.width - Theme.dp(196)
                            text: modelData[1]
                            elide: Text.ElideRight
                            font.pixelSize: Theme.sp(Theme.fontSmall)
                        }
                    }
                }
            }
        }

        Kit.Swipe {
            flickable: info
            ease: infoEase
        }
    }

    component Stat: Column {
        property string head: ""
        property string value: ""

        visible: value !== ""
        spacing: Theme.dp(4)

        Label {
            text: parent.head
            color: Theme.textMuted
            font.pixelSize: Theme.sp(15)
            font.weight: Font.ExtraBold
            font.capitalization: Font.AllUppercase
        }

        Label {
            text: parent.value
            font.pixelSize: Theme.sp(Theme.fontSmall)
            font.weight: Font.DemiBold
        }
    }
}
