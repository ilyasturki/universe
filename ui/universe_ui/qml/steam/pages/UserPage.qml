import QtQuick
import "../core"
import "../sound"
import "../ui"
import "../../kit" as Kit
import "../../core/Stats.js" as Stats

FocusScope {
    id: page

    objectName: "userPage"

    property var shell: null
    property var args: ({})

    signal closeRequested

    focus: true

    property string period: "week"
    // Any day of the period shown, "" for today's.
    property string anchor: ""
    property var recap: ({})
    // What is drawn: a new period's waits for the old one to leave.
    property var shownRecap: ({})
    property int index: 0

    readonly property var games: shownRecap.games || []
    readonly property var recent: {
        var out = [];
        for (var i = 0; i < api.allGames.count; i++) {
            var g = api.allGames.get(i);
            if (g && g.lastPlayed instanceof Date && !isNaN(g.lastPlayed.getTime()) && g.lastPlayed.getFullYear() > 1971)
                out.push(g);
        }
        out.sort(function (a, b) {
            return b.lastPlayed.getTime() - a.lastPlayed.getTime();
        });
        return out.slice(0, 20).map(function (g) {
            return {
                id: g.id,
                title: g.title,
                playTime: g.playTime,
                lastPlayed: g.lastPlayed
            };
        });
    }
    readonly property var rows: games.map(function (g) {
        return {
            kind: "rank",
            id: g.id
        };
    }).concat(recent.map(function (g) {
        return {
            kind: "recent",
            id: g.id
        };
    }))
    readonly property var row: index >= 0 && index < rows.length ? rows[index] : null
    readonly property var periodNames: Stats.PERIODS.map(function (p) {
        return Stats.NAMES[p];
    })

    readonly property var hints: [
        {
            glyph: "B",
            label: "Back"
        }
    ].concat(period === "all" ? [] : [
        {
            glyph: "LT",
            label: "Previous",
            dim: !recap.previous
        },
        {
            glyph: "RT",
            label: "Next",
            dim: !recap.next
        }
    ]).concat([
        {
            glyph: "A",
            label: "Play Records",
            dim: row === null
        }
    ])

    function hours(seconds) {
        return Stats.spelled(seconds, "h");
    }

    function playedFor(seconds) {
        var h = (seconds || 0) / 3600;
        var bands = [50, 20, 10, 5];
        for (var i = 0; i < bands.length; i++)
            if (h >= bands[i])
                return "Played for " + bands[i] + " hours or more";
        return "Played for a little while";
    }

    function reload(held) {
        recap = api.universe.stats(period, anchor) || {};
        if (!held)
            shownRecap = recap;
        index = Math.max(0, Math.min(index, rows.length - 1));
    }

    function setPeriod(i) {
        period = Stats.PERIODS[i];
        index = 0;
        reload(true);
    }

    function stepPeriod(d) {
        var to = period === "all" ? null : d < 0 ? recap.previous : recap.next;
        if (!to) {
            Sound.play("edge");
            return;
        }
        Sound.play("tick");
        anchor = to;
        index = 0;
        list.contentY = 0;
        reload();
    }

    function step(d) {
        index = Sound.stepped(index, d, rows.length);
        if (row)
            list.reveal(index);
    }

    function openRecords() {
        if (!row) {
            Sound.play("edge");
            return;
        }
        Sound.play("ok");
        shell.push("pages/PlayRecordsPage.qml", {
            gameId: row.id
        });
    }

    Component.onCompleted: reload()

    TabSlide {
        id: tabSlide
        tab: Stats.PERIODS.indexOf(page.period)
        onShownChanged: {
            list.contentY = 0;
            page.shownRecap = page.recap;
        }
    }

    Connections {
        target: api.universe
        function onSessionEnded() {
            page.reload();
        }
        function onLibraryChanged() {
            page.reload();
        }
    }

    Keys.onUpPressed: step(-1)
    Keys.onDownPressed: step(1)
    Keys.onPressed: function (event) {
        if (event.isAutoRepeat)
            return;
        if (api.keys.isAccept(event)) {
            event.accepted = true;
            openRecords();
        } else if (api.keys.isPrevPage(event) || api.keys.isNextPage(event)) {
            event.accepted = true;
            tabs.step(api.keys.isPrevPage(event) ? -1 : 1);
        } else if (api.keys.isPageUp(event) || api.keys.isPageDown(event)) {
            event.accepted = true;
            stepPeriod(api.keys.isPageUp(event) ? -1 : 1);
        }
    }

    Column {
        id: header

        x: Theme.dp(Theme.listX)
        y: Theme.dp(Theme.topBarHeight + 24)
        width: parent.width - x * 2
        spacing: Theme.dp(10)

        Label {
            width: parent.width
            text: "Play Activity"
            elide: Text.ElideRight
            font.pixelSize: Theme.sp(Theme.fontTitle)
            font.weight: Font.Bold
        }

        Label {
            width: parent.width
            text: page.hours(page.shownRecap.total_s) + " played" + (page.shownRecap.games_played ? " in " + Stats.count(page.shownRecap.games_played, "game", "games") + " over " + Stats.count(page.shownRecap.days_played || 0, "day", "days") + ", " + Stats.count(page.shownRecap.sessions || 0, "session", "sessions") : "")
            color: Theme.textSecondary
            wrapMode: Text.WordWrap
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }
    }

    Tabs {
        id: tabs
        objectName: "userTabs"
        anchors.top: header.bottom
        anchors.topMargin: Theme.dp(12)
        anchors.left: parent.left
        anchors.right: parent.right
        names: page.periodNames
        index: Stats.PERIODS.indexOf(page.period)
        onChanged: function (i) {
            page.setPeriod(i);
        }
    }

    Flickable {
        id: list

        objectName: "userList"
        anchors.top: tabs.bottom
        anchors.topMargin: Theme.dp(16)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.dp(Theme.hintBarHeight)
        x: header.x
        width: header.width
        opacity: tabSlide.fade
        transform: Translate {
            x: tabSlide.shift * page.width
        }
        clip: true
        interactive: false
        contentHeight: body.height + Theme.dp(12)

        function reveal(i) {
            var item = i < page.games.length ? ranking.itemAt(i) : recentRows.itemAt(i - page.games.length);
            if (!item)
                return;
            var at = item.mapToItem(body, 0, 0).y;
            Theme.reveal(list, i === 0 ? 0 : at - Theme.dp(80), at + item.height + Theme.dp(12), height);
        }

        Behavior on contentY {
            id: listEase
            Ease {}
        }

        Column {
            id: body

            width: parent.width
            spacing: Theme.dp(6)

            Rectangle {
                width: parent.width
                height: periodTitle.height + chart.height + Theme.dp(52)
                color: Theme.bar

                Label {
                    id: periodTitle
                    objectName: "userPeriod"
                    x: Theme.dp(18)
                    y: Theme.dp(16)
                    text: Stats.title(page.shownRecap)
                    font.weight: Font.Bold
                }

                Item {
                    id: chart

                    readonly property var buckets: page.shownRecap.buckets || []
                    readonly property real peak: Math.max(1, Stats.peak(page.shownRecap))
                    readonly property real gap: buckets.length > 14 ? Theme.dp(4) : Theme.dp(16)
                    readonly property real slot: (width - gap * Math.max(0, buckets.length - 1)) / Math.max(1, buckets.length)
                    readonly property real labelHeight: Theme.sp(Theme.fontTiny) + Theme.dp(14)

                    objectName: "userChart"
                    x: Theme.dp(18)
                    anchors.top: periodTitle.bottom
                    anchors.topMargin: Theme.dp(20)
                    width: parent.width - x * 2
                    height: Theme.dp(220)

                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        y: parent.height - chart.labelHeight
                        height: Math.max(1, Theme.dp(2))
                        color: Theme.hairlineSoft
                    }

                    Repeater {
                        model: chart.buckets

                        Item {
                            readonly property string phase: Stats.when(page.shownRecap, modelData.start)

                            x: index * (chart.slot + chart.gap)
                            width: chart.slot
                            height: chart.height

                            Rectangle {
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: chart.labelHeight
                                width: parent.width
                                height: modelData.seconds > 0 ? Math.max(Theme.dp(4), (chart.height - chart.labelHeight) * modelData.seconds / chart.peak) : 0
                                color: parent.phase === "now" ? Theme.accent : Theme.pill
                            }

                            Label {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                text: Stats.barLabel(page.shownRecap, modelData.start, index)
                                color: parent.phase === "now" ? Theme.accent : parent.phase === "future" ? Theme.textDisabled : Theme.textSecondary
                                font.pixelSize: Theme.sp(Theme.fontTiny)
                            }
                        }
                    }
                }
            }

            Heading {
                text: "Most Played"
            }

            Label {
                visible: page.games.length === 0
                text: "No game played in this period."
                color: Theme.textMuted
            }

            Repeater {
                id: ranking

                model: page.games

                GameRow {
                    rowIndex: index
                    game: api.gameIncludingHidden(modelData.id)
                    title: modelData.title
                    trailing: page.hours(modelData.seconds)
                    detail: Stats.count(modelData.days_played, "day", "days")
                    share: page.games.length > 0 && page.games[0].seconds > 0 ? modelData.seconds / page.games[0].seconds : 0
                }
            }

            Heading {
                text: "Recently Played"
            }

            Repeater {
                id: recentRows

                model: page.recent

                GameRow {
                    rowIndex: page.games.length + index
                    game: api.gameIncludingHidden(modelData.id)
                    title: modelData.title
                    trailing: page.playedFor(modelData.playTime)
                    detail: "Last played " + Stats.date(modelData.lastPlayed)
                    share: -1
                }
            }
        }
    }

    Kit.Swipe {
        flickable: list
        ease: listEase
    }

    component Heading: Item {
        property alias text: word.text

        width: parent ? parent.width : 0
        height: word.height + Theme.dp(24)

        Label {
            id: word
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.dp(6)
            color: Theme.textSecondary
            font.pixelSize: Theme.sp(Theme.fontSmall)
        }
    }

    component GameRow: Rectangle {
        id: gameRow

        objectName: "rankedGame"

        property int rowIndex: 0
        property var game: null
        property string title: ""
        property string trailing: ""
        property string detail: ""
        property real share: -1
        readonly property bool focused: page.activeFocus && page.index === rowIndex

        width: parent ? parent.width : 0
        height: Theme.dp(92) * Math.max(1, Theme.textScale)
        color: focused ? Theme.focusFill : Theme.bar

        // The share of the most played game's time, filled behind the row.
        Rectangle {
            width: gameRow.share > 0 ? Math.round(parent.width * gameRow.share) : 0
            height: parent.height
            color: Theme.textSecondary
            opacity: 0.12
        }

        Kit.Touch {
            current: gameRow.focused
            onPicked: {
                page.index = gameRow.rowIndex;
                page.forceActiveFocus();
            }
        }

        Tile {
            id: art
            x: Theme.dp(18)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.dp(68)
            height: width
            cornerRadius: 0
            outlineShown: false
            game: gameRow.game
        }

        Column {
            anchors.left: art.right
            anchors.leftMargin: Theme.dp(20)
            anchors.right: side.left
            anchors.rightMargin: Theme.dp(20)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.dp(4)

            Label {
                width: parent.width
                text: gameRow.title
                elide: Text.ElideRight
                font.weight: Font.Bold
            }

            Label {
                width: parent.width
                text: gameRow.detail
                color: Theme.textSecondary
                elide: Text.ElideRight
                font.pixelSize: Theme.sp(Theme.fontSmall)
            }
        }

        Label {
            id: side
            anchors.right: parent.right
            anchors.rightMargin: Theme.dp(24)
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, parent.width * 0.4)
            text: gameRow.trailing
            elide: Text.ElideRight
        }
    }
}
