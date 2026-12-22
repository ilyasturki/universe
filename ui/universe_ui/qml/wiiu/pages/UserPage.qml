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
    property int index: 0

    readonly property var games: recap.games || []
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

    function reload() {
        recap = api.universe.stats(period, anchor) || {};
        index = Math.max(0, Math.min(index, rows.length - 1));
    }

    function setPeriod(i) {
        period = Stats.PERIODS[i];
        index = 0;
        reload();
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

    PageHeader {
        id: header
        tone: "#199da4"
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        icon: "chart"
        title: "Daily Log"
        hairline: false
    }

    Tabs {
        id: tabs
        objectName: "userTabs"
        anchors.top: header.bottom
        anchors.topMargin: -Theme.dp(34)
        anchors.left: parent.left
        anchors.right: parent.right
        names: page.periodNames
        index: Stats.PERIODS.indexOf(page.period)
        onChanged: function (i) {
            page.setPeriod(i);
        }
    }

    Hairline {
        anchors.top: tabs.bottom
        anchors.bottom: undefined
        anchors.leftMargin: Theme.dp(Theme.edgeMargin)
        anchors.rightMargin: Theme.dp(Theme.edgeMargin)
        color: Theme.hairline
    }

    Flickable {
        id: list

        objectName: "userList"
        anchors.top: tabs.bottom
        anchors.topMargin: Theme.dp(2)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.dp(Theme.hintBarHeight)
        anchors.left: parent.left
        anchors.right: parent.right
        clip: true
        interactive: false
        contentHeight: body.height + Theme.dp(40)

        function reveal(i) {
            var item = i < page.games.length ? ranking.itemAt(i) : recentRows.itemAt(i - page.games.length);
            if (!item)
                return;
            var at = item.mapToItem(body, 0, 0).y;
            var top = i === 0 ? 0 : at - Theme.dp(120);
            var bottom = at + item.height + Theme.dp(40);
            if (top < contentY)
                contentY = Math.max(0, top);
            else if (bottom > contentY + height)
                contentY = Math.min(contentHeight - height, bottom - height);
        }

        Behavior on contentY {
            Ease {}
        }

        Column {
            id: body

            x: Theme.dp(160)
            width: parent.width - Theme.dp(320)
            topPadding: Theme.dp(34)
            spacing: Theme.dp(26 * Theme.textScale)

            Row {
                width: parent.width
                spacing: Theme.dp(60)

                Column {
                    id: figures
                    width: Theme.dp(520 * Math.min(Theme.textScale, 1.25))
                    spacing: Theme.dp(18)

                    Label {
                        objectName: "userPeriod"
                        text: Stats.title(page.recap)
                        font.pixelSize: Theme.sp(44)
                    }

                    Grid {
                        columns: 2
                        columnSpacing: Theme.dp(40)
                        rowSpacing: Theme.dp(14)

                        Repeater {
                            model: [
                                {
                                    value: page.hours(page.recap.total_s),
                                    label: "Play time"
                                },
                                {
                                    value: String(page.recap.games_played || 0),
                                    label: "Software"
                                },
                                {
                                    value: String(page.recap.days_played || 0),
                                    label: "Days played"
                                },
                                {
                                    value: String(page.recap.sessions || 0),
                                    label: "Times played"
                                }
                            ]

                            Column {
                                width: (figures.width - Theme.dp(40)) / 2
                                spacing: Theme.dp(4)

                                Label {
                                    text: modelData.label
                                    color: Theme.textSecondary
                                    font.pixelSize: Theme.sp(Theme.fontSmall)
                                }
                                Label {
                                    width: parent.width
                                    text: modelData.value
                                    font.pixelSize: Theme.sp(38)
                                    fontSizeMode: Text.HorizontalFit
                                    minimumPixelSize: Theme.dp(18)
                                }
                            }
                        }
                    }
                }

                Item {
                    id: chart

                    readonly property var buckets: page.recap.buckets || []
                    readonly property real peak: Math.max(1, Stats.peak(page.recap))
                    readonly property real gap: buckets.length > 14 ? Theme.dp(4) : Theme.dp(16)
                    // Under the lowest rule: the days' letters.
                    readonly property real foot: Theme.dp(40 * Theme.textScale)
                    readonly property real rise: height - Theme.dp(30) - foot
                    readonly property real slot: (width - gap * Math.max(0, buckets.length - 1)) / Math.max(1, buckets.length)

                    objectName: "userChart"
                    width: parent.width - figures.width - Theme.dp(60)
                    height: Theme.dp(300)

                    Repeater {
                        model: 4

                        Rectangle {
                            width: chart.width
                            y: Theme.dp(30) + index * chart.rise / 3
                            height: Math.max(1, Theme.dp(2))
                            color: "#c6cbca"
                        }
                    }

                    Repeater {
                        model: chart.buckets

                        Item {
                            readonly property string phase: Stats.when(page.recap, modelData.start)

                            x: index * (chart.slot + chart.gap)
                            width: chart.slot
                            height: chart.height

                            // The console's green cylinders: a lit left half and a paler cap; a day without play keeps a flat grey one.
                            Rectangle {
                                id: bar

                                readonly property bool played: modelData.seconds > 0

                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: chart.foot
                                width: Math.min(parent.width, Theme.dp(44))
                                height: played ? Math.max(Theme.dp(10), chart.rise * modelData.seconds / chart.peak) : 0
                                radius: Theme.dp(5)
                                opacity: parent.phase === "now" ? 1 : 0.8

                                gradient: Gradient {
                                    orientation: Gradient.Horizontal
                                    GradientStop {
                                        position: 0
                                        color: "#8fe04a"
                                    }
                                    GradientStop {
                                        position: 0.45
                                        color: "#5fc31f"
                                    }
                                    GradientStop {
                                        position: 1
                                        color: "#3f9912"
                                    }
                                }
                            }

                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.verticalCenter: bar.top
                                width: bar.width
                                height: Math.min(Theme.dp(14), width / 2)
                                radius: height / 2
                                visible: parent.phase !== "future"
                                color: bar.played ? "#a8ee66" : "#bfc4c3"
                            }

                            Label {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                text: Stats.barLabel(page.recap, modelData.start, index)
                                color: parent.phase === "now" ? Theme.accent : parent.phase === "future" ? Theme.textDisabled : Theme.textSecondary
                                font.pixelSize: Theme.sp(Theme.fontTiny)
                            }
                        }
                    }
                }
            }

            Label {
                text: "Most Played"
                color: Theme.textSecondary
                font.pixelSize: Theme.sp(Theme.fontSmall)
                topPadding: Theme.dp(10)
            }

            Label {
                visible: page.games.length === 0
                text: "No software played in this period."
                color: Theme.textMuted
            }

            Column {
                width: parent.width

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
            }

            Label {
                text: "Recently Played"
                color: Theme.textSecondary
                font.pixelSize: Theme.sp(Theme.fontSmall)
                topPadding: Theme.dp(10)
            }

            Column {
                width: parent.width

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
    }

    component GameRow: Item {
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
        height: Math.max(Theme.dp(128), side.height + Theme.dp(36))

        Hairline {
            anchors.top: parent.top
            anchors.bottom: undefined
            color: Theme.hairlineSoft
        }

        Rectangle {
            id: face
            anchors.fill: parent
            anchors.topMargin: Theme.dp(4)
            anchors.bottomMargin: Theme.dp(4)
            radius: Theme.dp(Theme.radiusRow)
            color: Theme.focusFill
            opacity: gameRow.focused ? 1 : 0
        }

        FocusOutline {
            target: face
            cornerRadius: face.radius
            shown: gameRow.focused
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
            x: Theme.dp(16)
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.dp(96)
            height: width
            cornerRadius: Theme.dp(6)
            outlineShown: false
            game: gameRow.game
        }

        Column {
            anchors.left: art.right
            anchors.leftMargin: Theme.dp(28)
            anchors.right: side.left
            anchors.rightMargin: Theme.dp(28)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.dp(12)

            Label {
                width: parent.width
                text: gameRow.title
                elide: Text.ElideRight
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: Theme.dp(14)
            }

            Rectangle {
                visible: gameRow.share >= 0
                width: parent.width
                height: Theme.dp(8)
                radius: height / 2
                color: Theme.slot

                Rectangle {
                    width: parent.width * Math.max(0, gameRow.share)
                    height: parent.height
                    radius: parent.radius
                    color: Theme.barBlue
                }
            }
        }

        Column {
            id: side
            anchors.right: parent.right
            anchors.rightMargin: Theme.dp(24)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.dp(6)

            Label {
                anchors.right: parent.right
                text: gameRow.trailing
                color: Theme.accent
            }
            Label {
                anchors.right: parent.right
                text: gameRow.detail
                color: Theme.textSecondary
                font.pixelSize: Theme.sp(Theme.fontSmall)
            }
        }
    }
}
