import QtQuick
import QtQuick.Effects
import Universe
import "../core"
import "../sound"
import "../ui"
import "../../kit" as Kit
import "../../core/Format.js" as Format

FocusScope {
    id: page

    objectName: "homePage"
    property var shell: null

    readonly property int gameCount: shown.count
    readonly property int allIndex: gameCount
    readonly property bool empty: api.allGames.count === 0
    property int index: 0
    // The card wearing the focus: it swaps a moment after the row starts moving.
    property int shownIndex: 0
    property int direction: 1
    readonly property bool onAll: index === allIndex
    readonly property bool onStore: index === allIndex + 1
    readonly property var discs: [empty ? "plus" : "grid", "tag"]
    readonly property int last: allIndex + discs.length - 1
    readonly property var currentGame: anchor.game
    readonly property var session: api.universe.currentSession
    readonly property string playingId: session && session.id !== undefined ? session.id : ""
    readonly property bool onPlaying: currentGame !== null && currentGame.id === playingId
    readonly property bool onArriving: currentGame !== null && currentGame.installing

    // "row" the recent games, "tabs" the pills under them, "cards" the open tab's cards.
    property string zone: "row"
    property int tab: 0
    property int cardIndex: 0
    readonly property var tabs: ["What's New", "Captures", "Achievements", "Recently Added"]

    readonly property var hints: zone === "tabs" ? [
        {
            glyph: "A",
            label: "Select"
        }
    ] : zone === "cards" ? [
        {
            glyph: "B",
            label: "Back"
        },
        {
            glyph: "A",
            label: "Select"
        }
    ] : onPlaying ? [
        {
            glyph: "Start",
            label: "Options"
        },
        {
            glyph: "X",
            label: "Close"
        },
        {
            glyph: "A",
            label: "Select"
        }
    ] : [
        {
            glyph: "Start",
            label: "Options",
            dim: onAll || onStore || onArriving
        },
        {
            glyph: "A",
            label: "Select"
        }
    ]

    signal escapedUp
    signal pointed

    readonly property real capWidth: Theme.dp(Theme.capWidth)
    readonly property real capHeight: Theme.dp(Theme.capHeight)
    readonly property real wideWidth: Theme.dp(Theme.wideWidth)
    readonly property real wideHeight: Theme.dp(Theme.wideHeight)
    readonly property real gap: Theme.dp(Theme.tileGap)
    readonly property real rowX: Theme.dp(Theme.tileRowX)
    readonly property real rowY: Theme.dp(Theme.tileRowY)

    // The HOME row holds twelve: the recent games first, then the newest releases; the library has the rest.
    HomeRowGames {
        id: recent
        sourceModel: api.allGames
        playingId: page.playingId
        limit: 12
    }

    // An install under way sits first; its tile is the game's once it lands.
    HeadedGames {
        id: shown
        source: recent
        head: api.screens.sources.arriving
    }

    GameAnchor {
        id: anchor
        client: api.universe
        model: shown
        index: page.onAll || page.onStore ? -1 : page.index
        onMoved: function (next) {
            page.index = next;
        }
    }

    GameAnchor {
        id: worn
        client: api.universe
        model: shown
        index: page.shownIndex < page.gameCount ? page.shownIndex : -1
    }

    SortedGames {
        id: added
        sourceModel: api.allGames
        sortRoleName: "addedAt"
        descending: true
    }

    function xOf(i) {
        var first = gameCount > 0 ? wideWidth : capWidth;
        return i === 0 ? 0 : first + gap + (i - 1) * (capWidth + gap);
    }
    function widthOf(i) {
        return i === 0 && gameCount > 0 ? wideWidth : capWidth;
    }

    function reset() {
        zone = "row";
    }

    Timer {
        id: swapTimer
        interval: Theme.durSwap
        onTriggered: page.shownIndex = page.index
    }

    function step(d) {
        index = Sound.stepped(index, d, last + 1, "tick-tile");
    }

    function point(i) {
        Sound.play("tick-tile");
        zone = "row";
        index = i;
        if (!activeFocus)
            page.pointed();
        forceActiveFocus();
    }

    function activate() {
        if (onStore) {
            Sound.play("ok");
            shell.push("pages/AddGamePage.qml", {
                start: "store"
            });
            return;
        }
        if (onAll) {
            Sound.play("ok");
            shell.push(empty ? "pages/AddGamePage.qml" : "pages/AllSoftwarePage.qml", {});
            return;
        }
        if (!currentGame) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        if (onArriving)
            shell.push("pages/InstallPage.qml", {
                tab: 1
            });
        else
            shell.push("pages/GamePage.qml", {
                gameId: currentGame.id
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

    function gameArt(ident) {
        var g = api.allGames.byId(ident);
        if (!g)
            return "";
        var a = g.assets;
        return [a.banner, a.background, a.boxFront, a.square].map(String).filter(Boolean)[0] || "";
    }

    function gamesBy(want, order, limit) {
        var out = [];
        for (var i = 0; i < api.allGames.count; i++) {
            var g = api.allGames.get(i);
            if (want(g))
                out.push(g);
        }
        out.sort(order);
        return out.slice(0, limit);
    }

    TabSlide {
        id: tabSlide
        tab: page.tab
        onShownChanged: page.cardIndex = 0
    }

    readonly property var cards: {
        if (tabSlide.shown === 0) {
            var news = api.screens.changelog.pending.map(function (r) {
                return {
                    label: "Universe Update",
                    meta: r.dateText,
                    title: "Universe " + r.version,
                    page: "pages/ChangelogPage.qml",
                    args: {
                        fresh: true
                    }
                };
            });
            return news.concat(api.screens.news.rows.filter(function (r) {
                return r.state === "written";
            }).slice(0, 12).map(function (r) {
                return {
                    label: "Journal",
                    art: r.images.length > 0 ? r.images[0] : gameArt(r.gameId),
                    meta: r.dateText,
                    title: r.title,
                    sub: r.gameTitle,
                    page: "pages/NewsPage.qml",
                    args: {
                        gameId: r.gameId
                    }
                };
            }));
        }
        if (tabSlide.shown === 1) {
            var version = api.screens.thumbs.version;
            return api.screens.shots.rows.slice(0, 12).map(function (r) {
                return {
                    label: "Screenshot",
                    icon: "camera",
                    art: version >= 0 ? api.screens.thumbs.url(r.thumb) : "",
                    meta: r.dateText,
                    title: r.gameTitle,
                    page: "pages/AlbumPage.qml",
                    args: {
                        gameId: r.gameId
                    }
                };
            });
        }
        if (tabSlide.shown === 2)
            return gamesBy(function (g) {
                return g.achievementsTotal > 0;
            }, function (a, b) {
                return (b.lastPlayed ? b.lastPlayed.getTime() || 0 : 0) - (a.lastPlayed ? a.lastPlayed.getTime() || 0 : 0);
            }, 12).map(function (g) {
                return {
                    label: "Achievements",
                    icon: "chart",
                    art: gameArt(g.id),
                    meta: g.achievementsUnlocked + " of " + g.achievementsTotal + " unlocked",
                    progress: g.achievementsUnlocked / g.achievementsTotal,
                    title: g.title,
                    page: "pages/AchievementsPage.qml",
                    args: {
                        gameId: g.id
                    }
                };
            });
        var out = [];
        for (var i = 0; i < Math.min(12, added.count); i++) {
            var g = added.get(i);
            out.push({
                label: "Added",
                art: gameArt(g.id),
                meta: g.addedAt ? Format.lastPlayed(g.addedAt) : "",
                title: g.title,
                page: "pages/GamePage.qml",
                args: {
                    gameId: g.id
                }
            });
        }
        return out;
    }
    onCardsChanged: cardIndex = Math.max(0, Math.min(cardIndex, cards.length - 1))

    readonly property var emptyText: ["Nothing new yet. Journal entries show here after you play.", "No screenshots yet. The ones you take in a game show here.", "No game here has achievements yet.", "Nothing in the library yet."]

    function refresh() {
        api.screens.news.loadAll();
        api.screens.shots.loadAll();
    }
    Component.onCompleted: Qt.callLater(refresh)
    onVisibleChanged: if (visible && shell && shell.started)
        refresh()

    function openCard() {
        var card = cards[cardIndex];
        if (!card) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        shell.push(card.page, card.args);
    }

    onLastChanged: {
        index = Math.min(index, last);
        Qt.callLater(row.slideToCurrent);
    }
    onIndexChanged: {
        direction = index >= shownIndex ? 1 : -1;
        row.slideToCurrent();
        if (!swapTimer.running)
            swapTimer.start();
    }

    Keys.onLeftPressed: {
        if (zone === "row")
            step(-1);
        else if (zone === "tabs")
            setTab(-1);
        else
            cardIndex = Sound.stepped(cardIndex, -1, cards.length, "tick-tile");
    }
    Keys.onRightPressed: {
        if (zone === "row")
            step(1);
        else if (zone === "tabs")
            setTab(1);
        else
            cardIndex = Sound.stepped(cardIndex, 1, cards.length, "tick-tile");
    }
    Keys.onDownPressed: {
        if (zone === "row") {
            Sound.play("tick");
            zone = "tabs";
        } else if (zone === "tabs" && cards.length > 0) {
            Sound.play("tick");
            zone = "cards";
        } else {
            Sound.play("edge");
        }
    }
    Keys.onUpPressed: {
        Sound.play("tick");
        if (zone === "cards")
            zone = "tabs";
        else if (zone === "tabs")
            zone = "row";
        else
            page.escapedUp();
    }

    Keys.onPressed: function (event) {
        if (event.isAutoRepeat)
            return;
        if (api.keys.isAccept(event)) {
            event.accepted = true;
            if (zone === "row")
                activate();
            else if (zone === "tabs")
                Keys.downPressed(event);
            else
                openCard();
        } else if (api.keys.isCancel(event) && zone !== "row") {
            event.accepted = true;
            Sound.play("back");
            zone = "row";
        } else if (api.keys.isPrevPage(event) || api.keys.isNextPage(event)) {
            event.accepted = true;
            setTab(api.keys.isPrevPage(event) ? -1 : 1);
        } else if (api.keys.isMenu(event) && zone === "row") {
            event.accepted = true;
            if (currentGame && !onArriving)
                shell.gameMenu(currentGame);
            else
                Sound.play("edge");
        } else if (api.keys.isDetails(event) && zone === "row") {
            event.accepted = true;
            if (onPlaying) {
                Sound.play("ok");
                shell.closeSoftware(currentGame);
            } else {
                Sound.play("edge");
            }
        }
    }

    Backdrop {
        width: parent.width
        height: Theme.dp(640)
        game: caption.game
        direction: page.direction
        strength: page.zone === "row" ? 1 : 0.45
    }

    // The page scrolls under the hint bar, never into it.
    Item {
        width: parent.width
        height: parent.height - Theme.dp(Theme.hintBarHeight)
        clip: true

        Item {
            id: content

            width: parent.width
            height: page.height
            y: -Theme.dp(page.zone === "row" ? 0 : 540) * Math.max(1, Theme.textScale)

            Behavior on y {
                NumberAnimation {
                    duration: Theme.durZone
                    // Going back up is linear on the console, going down eases out.
                    easing.type: page.zone === "row" ? Easing.Linear : Easing.OutSine
                }
            }

            Label {
                x: Theme.dp(Theme.edgeMargin)
                y: Math.min(Theme.dp(82), page.rowY - height - Theme.dp(26))
                text: page.empty ? "Welcome" : "Recent Games"
                color: Theme.textMuted
                font.pixelSize: Theme.sp(32)
                font.weight: Font.Bold
            }

            // The focused capsule's art, spilled around it under the row.
            Item {
                x: page.xOf(page.shownIndex) - row.contentX - Theme.dp(60)
                y: page.rowY - Theme.dp(60)
                width: page.widthOf(page.shownIndex) + Theme.dp(120)
                height: page.wideHeight + Theme.dp(120)
                opacity: !Theme.software && page.activeFocus && page.zone === "row" && page.shownIndex < page.gameCount ? (page.shownIndex === 0 ? 0.55 : 0.8) : 0
                visible: opacity > 0.01
                layer.enabled: visible
                layer.effect: MultiEffect {
                    autoPaddingEnabled: false
                    blurEnabled: true
                    blurMax: 64
                    blur: 1
                    saturation: 0.5
                }

                Behavior on opacity {
                    NumberAnimation {
                        duration: 400
                        easing.type: Easing.InOutSine
                    }
                }

                Image {
                    anchors.fill: parent
                    anchors.margins: Theme.dp(32)
                    // The console's glow shows under the card, none above it.
                    anchors.topMargin: Theme.dp(180)
                    source: {
                        var cell = row.count > 0 ? row.itemAtIndex(page.shownIndex) : null;
                        return cell ? cell.tileArt.picture : "";
                    }
                    fillMode: Image.PreserveAspectCrop
                    sourceSize.width: 96
                    asynchronous: true
                }
            }

            ListView {
                id: row
                objectName: "homeRow"

                y: page.rowY - Theme.dp(20)
                width: parent.width
                height: page.wideHeight + Theme.dp(40)
                orientation: ListView.Horizontal
                model: shown
                spacing: page.gap
                leftMargin: page.rowX
                rightMargin: page.rowX
                interactive: false
                keyNavigationEnabled: false
                highlightFollowsCurrentItem: false
                cacheBuffer: page.wideWidth * 8
                clip: false

                // The focused capsule settles just past the middle; the start and the end of the row hold it back.
                property real aim: 0
                function slideToCurrent() {
                    // A press during a slide ends it first.
                    if (rowSlide.running) {
                        rowEase.enabled = false;
                        contentX = aim;
                        rowEase.enabled = true;
                    }
                    var centre = leftMargin + page.xOf(page.index) + page.widthOf(page.index) / 2;
                    var end = page.xOf(page.last) + page.widthOf(page.last);
                    var shift = Math.max(0, Math.min(centre - width * 0.523, end - width + rightMargin + leftMargin));
                    aim = shift - leftMargin;
                    contentX = aim;
                }
                onWidthChanged: Qt.callLater(slideToCurrent)

                Behavior on contentX {
                    id: rowEase
                    NumberAnimation {
                        id: rowSlide
                        duration: Theme.durRowScroll
                        easing.type: Easing.InOutSine
                    }
                }

                delegate: Item {
                    id: cell

                    readonly property bool focused: page.activeFocus && page.zone === "row" && index === page.shownIndex
                    readonly property bool wide: index === 0
                    readonly property Item tileArt: art

                    width: page.widthOf(index)
                    height: row.height
                    z: focused ? 2 : 1

                    Tile {
                        id: art
                        y: Theme.dp(20) + (cell.wide ? 0 : page.wideHeight - height - Theme.dp(5))
                        width: parent.width
                        height: cell.wide ? page.wideHeight : page.capHeight
                        wide: cell.wide
                        game: modelData
                        focused: cell.focused && !(page.shell && page.shell.launching)
                        installing: modelData.installing
                        progress: modelData.installing ? modelData.progress : -1
                        dimmed: !cell.focused

                        states: State {
                            name: "focused"
                            when: cell.focused
                            PropertyChanges {
                                art.scale: cell.wide ? Theme.capsuleGrowWide : Theme.capsuleGrow
                            }
                        }
                        transitions: [
                            Transition {
                                to: "focused"
                                NumberAnimation {
                                    property: "scale"
                                    duration: Theme.durCardGrow
                                    easing.type: Easing.BezierSpline
                                    easing.bezierCurve: Theme.curveOut
                                }
                            },
                            Transition {
                                from: "focused"
                                NumberAnimation {
                                    property: "scale"
                                    duration: Theme.durCardShrink
                                    easing.type: Easing.BezierSpline
                                    easing.bezierCurve: Theme.curveOut
                                }
                            }
                        ]

                        Kit.Touch {
                            current: cell.focused
                            menu: !modelData.installing
                            onPicked: page.point(index)
                        }
                    }
                }

                footer: Item {
                    width: (page.capWidth + page.gap) * page.discs.length
                    height: row.height
                    z: page.activeFocus && page.index >= page.allIndex ? 2 : 1

                    Repeater {
                        model: page.discs

                        Rectangle {
                            id: end

                            readonly property bool focused: page.activeFocus && page.zone === "row" && page.index === page.allIndex + index

                            x: page.gap + index * (page.capWidth + page.gap)
                            y: Theme.dp(20) + page.wideHeight - height - Theme.dp(5)
                            width: page.capWidth
                            height: page.capHeight
                            radius: Theme.dp(Theme.radiusTile)
                            color: Theme.card
                            scale: focused ? Theme.capsuleGrow : 1
                            Accessible.role: Accessible.Button
                            Accessible.name: modelData === "tag" ? "Add a store" : page.empty ? "Add a game" : "View Library"
                            Accessible.focusable: true
                            Accessible.focused: focused
                            Accessible.onPressAction: {
                                page.point(page.allIndex + index);
                                page.activate();
                            }

                            Behavior on scale {
                                Ease {
                                    duration: Theme.durQuick
                                }
                            }

                            Icon {
                                anchors.centerIn: parent
                                width: Theme.dp(72)
                                height: width
                                kind: modelData
                                tint: Theme.textSecondary
                            }

                            FocusOutline {
                                target: end
                                cornerRadius: end.radius
                                shown: end.focused
                            }

                            Kit.Touch {
                                current: end.focused
                                onPicked: page.point(page.allIndex + index)
                            }
                        }
                    }
                }
            }

            Kit.Swipe {
                flickable: row
                horizontal: true
                ease: rowEase
            }

            // The focused capsule's name under it, following the row as it slides.
            Column {
                id: caption

                readonly property var game: worn.game
                readonly property real wanted: page.xOf(page.shownIndex) - row.contentX
                property real rise: 0

                onGameChanged: arrive.restart()
                transform: Translate {
                    y: caption.rise
                }

                SequentialAnimation {
                    id: arrive

                    PropertyAction {
                        target: caption
                        property: "opacity"
                        value: 0
                    }
                    PauseAnimation {
                        duration: 140
                    }
                    ParallelAnimation {
                        NumberAnimation {
                            target: caption
                            property: "opacity"
                            to: 1
                            duration: Theme.durLabel
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Theme.curve
                        }
                        NumberAnimation {
                            target: caption
                            property: "rise"
                            from: Theme.dp(6)
                            to: -Theme.dp(6)
                            duration: Theme.durLabel
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Theme.curve
                        }
                    }
                }

                x: Math.max(Theme.dp(Theme.edgeMargin), Math.min(wanted + Theme.dp(6), page.width - width - Theme.dp(Theme.edgeMargin)))
                y: page.rowY + page.wideHeight + Theme.dp(20 + 60 * Math.max(0, Theme.textScale - 1))
                width: Math.max(titleLabel.width, meta.width)
                visible: page.zone === "row"

                Label {
                    id: titleLabel
                    objectName: "homeTitle"
                    width: Math.min(implicitWidth, page.width - Theme.dp(Theme.edgeMargin) * 2)
                    text: page.shownIndex === page.allIndex + 1 ? "Add a store" : page.shownIndex === page.allIndex ? (page.empty ? "Add a game" : "View Library") : caption.game ? caption.game.title : ""
                    elide: Text.ElideRight
                    font.pixelSize: Theme.sp(27)
                    font.weight: Font.Bold
                }

                Row {
                    id: meta
                    spacing: Theme.dp(10)
                    visible: caption.game !== null

                    Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.dp(14)
                        height: width
                        kind: "play"
                        tint: Theme.okGreen
                    }

                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        readonly property var game: caption.game
                        text: {
                            if (!game)
                                return "";
                            if (game.installing)
                                return game.progress >= 0 ? "Installing " + Math.round(game.progress * 100) + "%" : "Installing";
                            if (game.id === page.playingId)
                                return "Running";
                            var time = Format.playTime(game.playTime);
                            return time ? "Play time: " + time : "New";
                        }
                        color: Theme.textSecondary
                        font.pixelSize: Theme.sp(Theme.fontTab)
                        font.weight: Font.ExtraBold
                        font.capitalization: Font.AllUppercase
                        font.letterSpacing: Theme.dp(1)
                    }
                }
            }

            Label {
                x: Theme.dp(Theme.edgeMargin)
                y: page.rowY + page.wideHeight + Theme.dp(100)
                width: page.width - x * 2
                visible: page.empty && page.zone === "row"
                wrapMode: Text.WordWrap
                text: "Nothing in the library yet. Add a game file or a ROM folder, or sign in to a store."
                color: Theme.textSecondary
            }

            // Scrolled to the cards, the tabs sit on their own band under the status bar, a bumper at each end.
            Rectangle {
                objectName: "homeBand"
                y: -content.y
                width: parent.width
                height: pills.y + pills.height + Theme.dp(18) - y
                color: "#f20e0f12"
                opacity: page.zone !== "row" && !page.empty ? 1 : 0
                visible: opacity > 0.01

                Behavior on opacity {
                    NumberAnimation {
                        duration: Theme.durZone
                    }
                }

                Repeater {
                    model: ["LB", "RB"]

                    HintGlyph {
                        required property int index
                        required property string modelData

                        x: index === 0 ? Theme.dp(Theme.edgeMargin) : parent.width - width - Theme.dp(Theme.edgeMargin)
                        y: parent.height - Theme.dp(18) - (pills.height + height) / 2
                        glyph: modelData
                        unit: Theme.dp(38)

                        Kit.Touch {
                            direct: true
                            action: ""
                            onPicked: page.setTab(parent.index === 0 ? -1 : 1)
                        }
                    }
                }
            }

            Row {
                id: pills

                anchors.horizontalCenter: parent.horizontalCenter
                y: page.rowY + page.wideHeight + Theme.dp(112) * Math.max(1, Theme.textScale)
                spacing: Theme.dp(8)
                visible: !page.empty

                Repeater {
                    model: page.tabs

                    Rectangle {
                        id: pill

                        readonly property bool open: index === page.tab
                        readonly property bool focused: page.activeFocus && page.zone === "tabs" && open

                        width: word.width + Theme.dp(46)
                        height: Math.max(Theme.dp(48), word.height + Theme.dp(14))
                        radius: height / 2
                        color: focused ? Theme.text : open ? Theme.pill : "#00ffffff"

                        Behavior on color {
                            ColorAnimation {
                                duration: Theme.durQuick
                            }
                        }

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
                                page.setTab(index - page.tab);
                                page.forceActiveFocus();
                            }
                        }
                    }
                }
            }

            ListView {
                id: cardRow
                objectName: "homeCards"

                y: pills.y + Theme.dp(72) * Math.max(1, Theme.textScale)
                width: parent.width
                height: Theme.dp(24) + Theme.dp(Theme.cardArtHeight) + Theme.sp(Theme.fontSmall) * 8
                visible: !page.empty
                opacity: tabSlide.fade
                transform: Translate {
                    x: tabSlide.shift * width
                }
                orientation: ListView.Horizontal
                model: page.cards
                currentIndex: page.cardIndex
                spacing: page.gap
                leftMargin: Theme.dp(Theme.edgeMargin)
                rightMargin: Theme.dp(Theme.edgeMargin)
                interactive: false
                keyNavigationEnabled: false
                highlightFollowsCurrentItem: false
                highlightRangeMode: ListView.NoHighlightRange
                clip: false

                onCurrentIndexChanged: slide()
                function slide() {
                    var pitch = Theme.dp(Theme.cardWidth) + spacing;
                    var shift = Math.max(0, Math.min(currentIndex * pitch - pitch, count * pitch - spacing - width + leftMargin + rightMargin));
                    contentX = shift - leftMargin;
                }

                Behavior on contentX {
                    Ease {}
                }

                delegate: Card {
                    entry: modelData
                    focused: page.activeFocus && page.zone === "cards" && index === page.cardIndex
                    onPicked: {
                        page.zone = "cards";
                        page.cardIndex = index;
                        page.forceActiveFocus();
                        page.openCard();
                    }
                }
            }

            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                y: cardRow.y + Theme.dp(60)
                width: Math.min(implicitWidth, parent.width - Theme.dp(200))
                visible: !page.empty && page.cards.length === 0
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                text: page.emptyText[tabSlide.shown]
                opacity: tabSlide.fade
                transform: Translate {
                    x: tabSlide.shift * parent.width
                }
                color: Theme.textMuted
            }
        }
    }
}
