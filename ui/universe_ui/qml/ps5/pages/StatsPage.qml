import QtQuick
import "../core"
import "../sound"
import "../ui"
import "../../kit" as Kit
import "../../core/Stats.js" as Stats

FocusScope {
    id: page

    objectName: "statsPage"
    property var shell: null
    property var args: ({})
    readonly property var hints: []
    readonly property bool strip: false

    signal closeRequested

    focus: true

    property string period: "week"
    // Any day of the period shown, "" for today's.
    property string anchor: ""
    property var recap: ({})
    property int index: 0

    readonly property var games: recap.games || []
    readonly property var row: index >= 0 && index < games.length ? games[index] : null
    readonly property var periodNames: Stats.PERIODS.map(function (p) {
        return Stats.NAMES[p];
    })

    onArgsChanged: {
        if (args && args.period)
            period = args.period;
        if (args && args.anchor !== undefined)
            anchor = args.anchor;
        reload();
    }

    function hours(seconds) {
        return Stats.spelled(seconds, "h");
    }

    function reload() {
        recap = api.universe.stats(period, anchor) || {};
        index = Math.max(0, Math.min(index, games.length - 1));
    }

    function setPeriod(i) {
        Sound.play("tick");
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

    function options() {
        Sound.play("ok");
        var items = Stats.PERIODS.filter(function (p) {
            return p !== page.period;
        }).map(function (p) {
            return {
                label: Stats.NAMES[p],
                glyph: "clock",
                act: p
            };
        });
        if (row)
            items.push({
                label: "Play Records",
                glyph: "clock",
                act: "records"
            });
        if (recap.previous)
            items.push({
                label: "Previous " + Stats.NAMES[period],
                glyph: "back",
                act: "previous"
            });
        if (recap.next)
            items.push({
                label: "Next " + Stats.NAMES[period],
                glyph: "chevron",
                act: "next"
            });
        shell.menu(Stats.title(recap), items, function (act) {
            if (act === "records")
                page.openRecords();
            else if (act === "previous" || act === "next")
                page.stepPeriod(act === "previous" ? -1 : 1);
            else if (Stats.PERIODS.indexOf(act) >= 0)
                page.setPeriod(Stats.PERIODS.indexOf(act));
        });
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

    Keys.onUpPressed: index = Sound.stepped(index, -1, games.length)
    Keys.onDownPressed: index = Sound.stepped(index, 1, games.length)
    Keys.onPressed: function (event) {
        if (event.isAutoRepeat)
            return;
        if (api.keys.isAccept(event)) {
            event.accepted = true;
            openRecords();
        } else if (api.keys.isMenu(event)) {
            event.accepted = true;
            options();
        } else if (api.keys.isPrevPage(event) || api.keys.isNextPage(event)) {
            event.accepted = true;
            var next = Stats.PERIODS.indexOf(period) + (api.keys.isPrevPage(event) ? -1 : 1);
            if (next < 0 || next >= Stats.PERIODS.length)
                Sound.play("edge");
            else
                setPeriod(next);
        } else if (api.keys.isPageUp(event) || api.keys.isPageDown(event)) {
            event.accepted = true;
            stepPeriod(api.keys.isPageUp(event) ? -1 : 1);
        }
    }

    Component.onCompleted: reload()

    Backdrop {
        anchors.fill: parent
    }

    PageTitle {
        id: header
        anchors.left: parent.left
        anchors.right: parent.right
        icon: "clock"
        title: "Play Time"
    }

    GalleryTabs {
        id: tabs
        objectName: "statsTabs"
        x: Theme.dp(Theme.edge) - Theme.dp(28)
        y: header.height - Theme.dp(10)
        labels: page.periodNames
        current: Stats.PERIODS.indexOf(page.period)
        index: current
        onPointed: function (i) {
            page.setPeriod(i);
        }
    }

    Item {
        id: left

        x: Theme.dp(Theme.edge)
        anchors.top: tabs.bottom
        anchors.topMargin: Theme.dp(40)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.dp(80)
        width: (page.width - x - Theme.dp(Theme.columnRight)) * 0.47

        Label {
            id: heading
            objectName: "statsTitle"
            text: Stats.title(page.recap)
            font.pixelSize: Theme.sp(Theme.fontPage)
        }

        Flow {
            id: figures

            anchors.top: heading.bottom
            anchors.topMargin: Theme.dp(26)
            width: left.width
            spacing: Theme.dp(40)

            Repeater {
                model: [
                    {
                        value: page.hours(page.recap.total_s),
                        label: "Played"
                    },
                    {
                        value: String(page.recap.games_played || 0),
                        label: "Games"
                    },
                    {
                        value: String(page.recap.days_played || 0),
                        label: "Days"
                    },
                    {
                        value: String(page.recap.sessions || 0),
                        label: "Sessions"
                    }
                ]

                Column {
                    spacing: Theme.dp(4)

                    Label {
                        text: modelData.value
                        bold: true
                        font.pixelSize: Theme.sp(40)
                    }
                    Label {
                        text: modelData.label
                        color: Theme.textSecondary
                        font.pixelSize: Theme.sp(Theme.fontSmall)
                    }
                }
            }
        }

        Item {
            id: chart

            readonly property var buckets: page.recap.buckets || []
            readonly property real peak: Math.max(1, Stats.peak(page.recap))
            readonly property real gap: buckets.length > 14 ? Theme.dp(5) : Theme.dp(14)
            readonly property real slot: (width - gap * Math.max(0, buckets.length - 1)) / Math.max(1, buckets.length)

            objectName: "statsChart"
            anchors.top: figures.bottom
            anchors.topMargin: Theme.dp(50)
            anchors.bottom: parent.bottom
            width: parent.width

            Repeater {
                model: chart.buckets

                Item {
                    readonly property string phase: Stats.when(page.recap, modelData.start)

                    x: index * (chart.slot + chart.gap)
                    width: chart.slot
                    height: chart.height

                    Rectangle {
                        anchors.bottom: dayName.top
                        anchors.bottomMargin: Theme.dp(10)
                        width: parent.width
                        height: Math.max(Theme.dp(4), (parent.height - Theme.dp(50)) * modelData.seconds / chart.peak)
                        radius: Theme.dp(3)
                        color: parent.phase === "now" ? Theme.text : Qt.rgba(1, 1, 1, modelData.seconds > 0 ? 0.4 : 0.12)
                    }

                    Label {
                        id: dayName
                        anchors.bottom: parent.bottom
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: Stats.barLabel(page.recap, modelData.start, index)
                        color: parent.phase === "now" ? Theme.text : Theme.textMuted
                        bold: parent.phase === "now"
                        font.pixelSize: Theme.sp(Theme.fontTiny)
                    }
                }
            }
        }
    }

    Label {
        anchors.horizontalCenter: ranking.horizontalCenter
        y: ranking.y + Theme.dp(40)
        visible: page.games.length === 0
        text: "No games played in this period."
        color: Theme.textSecondary
    }

    ListView {
        id: ranking

        objectName: "statsRanking"
        x: left.x + left.width + Theme.dp(56)
        width: parent.width - x - Theme.dp(Theme.columnRight)
        anchors.top: tabs.bottom
        anchors.topMargin: Theme.dp(40)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.dp(Theme.tabHintReach)
        clip: true
        interactive: false
        model: page.games
        currentIndex: page.index
        spacing: Theme.dp(14)
        highlightMoveDuration: 200
        preferredHighlightBegin: Theme.dp(12)
        preferredHighlightEnd: height - Theme.dp(120)
        highlightRangeMode: ListView.ApplyRange

        delegate: Item {
            id: entry

            objectName: "rankedGame"
            readonly property var game: api.gameIncludingHidden(modelData.id)
            readonly property bool focused: page.activeFocus && index === page.index

            width: ranking.width
            height: Theme.dp(108)

            Rectangle {
                id: face
                anchors.fill: parent
                anchors.margins: Theme.dp(6)
                radius: Theme.dp(12)
                color: entry.focused ? Theme.focusFill : Theme.well
            }

            FocusFrame {
                target: face
                radius: face.radius
                shown: entry.focused
            }

            Kit.Touch {
                current: entry.focused
                onPicked: {
                    page.index = index;
                    page.forceActiveFocus();
                }
            }

            TileArt {
                id: art
                x: Theme.dp(18)
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.dp(76)
                height: width
                radius: Theme.dp(8)
                game: entry.game
            }

            Label {
                anchors.left: art.right
                anchors.leftMargin: Theme.dp(22)
                anchors.right: side.left
                anchors.rightMargin: Theme.dp(22)
                anchors.verticalCenter: parent.verticalCenter
                text: modelData.title
                elide: Text.ElideRight
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: Theme.dp(14)
                bold: entry.focused
            }

            Column {
                id: side
                anchors.right: parent.right
                anchors.rightMargin: Theme.dp(26)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.dp(3)

                Label {
                    anchors.right: parent.right
                    text: page.hours(modelData.seconds)
                    bold: true
                }
                Label {
                    anchors.right: parent.right
                    text: Stats.count(modelData.days_played, "day", "days")
                    visible: modelData.days_played > 0
                    color: Theme.textSecondary
                    font.pixelSize: Theme.sp(Theme.fontTiny)
                }
            }
        }
    }

    TabHint {
        text: "Switch Period"
    }
}
