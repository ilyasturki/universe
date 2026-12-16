import QtQuick
import "../core"
import "../sound"
import "../ui"
import "../core/Stats.js" as Stats

FocusScope {
    id: page

    objectName: "statsPage"
    focus: true

    signal chromeRequested

    property string period: "week"
    // Any day of the period shown, "" for today's.
    property string anchor: ""
    property var recap: ({})
    property real loadedDay: 0
    property int index: 0
    property bool recordOpen: false

    readonly property var games: recap.games || []
    readonly property var row: index >= 0 && index < games.length ? games[index] : null
    readonly property var currentGame: row ? api.gameIncludingHidden(row.id) : null
    readonly property var records: row ? Stats.records(row.record) : []
    readonly property string barTitle: ""
    readonly property bool ownsBackdrop: false
    readonly property real backdropBlur: 28
    readonly property real scrimTop: 0.6
    readonly property real scrimMid: 0.76
    readonly property real scrimBottom: 0.94
    readonly property bool modal: recordOpen

    readonly property var hints: recordOpen ? [
        {
            glyph: "B",
            label: "Close"
        }
    ] : [
        {
            glyph: "A",
            label: "Game records",
            dim: row === null
        },
        {
            glyph: "Y",
            label: "Period"
        }
    ].concat(period === "all" ? [] : [
        {
            glyph: "LT RT",
            label: Stats.STEPS[period],
            dim: !recap.previous && !recap.next
        }
    ]).concat([
        {
            glyph: "B",
            label: "Back"
        }
    ])

    function reload() {
        loadedDay = Stats.today().getTime();
        recap = api.universe.stats(period, anchor) || {};
        index = Math.max(0, Math.min(index, games.length - 1));
    }

    function cycle() {
        Sound.sort();
        period = Stats.following(period);
        index = 0;
        reload();
    }

    function stepPeriod(d) {
        var to = d < 0 ? recap.previous : recap.next;
        if (!to) {
            Sound.edge();
            return;
        }
        Sound.space();
        anchor = to;
        index = 0;
        reload();
    }

    function step(d) {
        if (d < 0 && index === 0) {
            page.chromeRequested();
            return;
        }
        index = Sound.stepped(index, d, games.length);
    }

    function openRecords() {
        if (!row) {
            Sound.edge();
            return;
        }
        Sound.panel();
        recordOpen = true;
    }

    function closeRecords() {
        Sound.cancel();
        recordOpen = false;
    }

    function leave() {
        recordOpen = false;
    }

    Component.onCompleted: reload()
    // The tab stays loaded: past 06:00 its today is yesterday.
    onVisibleChanged: {
        if (visible && Stats.today().getTime() !== loadedDay)
            reload();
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

    Item {
        id: left

        x: Theme.dp(80)
        width: (page.width - Theme.dp(240)) * 4 / 7
        anchors.top: parent.top
        anchors.topMargin: Theme.dp(28)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.dp(20)

        Row {
            id: chips

            objectName: "statsPeriods"
            height: Theme.dp(46)
            spacing: Theme.dp(14)

            Repeater {
                model: Stats.PERIODS

                Rectangle {
                    readonly property bool on: modelData === page.period

                    height: Theme.dp(46)
                    width: chipText.width + Theme.dp(44)
                    radius: height / 2
                    color: on ? Theme.text : "transparent"
                    border.width: on ? 0 : Math.max(1, Theme.dp(2))
                    border.color: Theme.surfaceBorder

                    Text {
                        id: chipText
                        anchors.centerIn: parent
                        text: Stats.NAMES[modelData]
                        color: parent.on ? Theme.onLight : Theme.textSecondary
                        font.family: Theme.sans
                        font.weight: parent.on ? Font.DemiBold : Font.Medium
                        font.pixelSize: Theme.sp(21)
                    }
                }
            }
        }

        Text {
            id: heading

            objectName: "statsTitle"
            anchors.top: chips.bottom
            anchors.topMargin: Theme.dp(26)
            text: Stats.title(page.recap)
            color: Theme.text
            font.family: Theme.sans
            font.weight: Font.Bold
            font.pixelSize: Theme.sp(72)
        }

        Row {
            id: figures

            anchors.top: heading.bottom
            anchors.topMargin: Theme.dp(18)
            spacing: Theme.dp(64)

            Repeater {
                model: [
                    {
                        value: Stats.hm(page.recap.total_s),
                        label: "played"
                    },
                    {
                        value: String(page.recap.games_played || 0),
                        label: (page.recap.games_played || 0) === 1 ? "game" : "games"
                    },
                    {
                        value: String(page.recap.days_played || 0),
                        label: (page.recap.days_played || 0) === 1 ? "day" : "days"
                    },
                    {
                        value: String(page.recap.sessions || 0),
                        label: (page.recap.sessions || 0) === 1 ? "session" : "sessions"
                    }
                ]

                Column {
                    spacing: Theme.dp(3)

                    Text {
                        text: modelData.value
                        color: Theme.text
                        font.family: Theme.sans
                        font.weight: Font.Bold
                        font.pixelSize: Theme.sp(48)
                    }
                    Text {
                        text: modelData.label
                        color: Theme.textMuted
                        font.family: Theme.sans
                        font.pixelSize: Theme.sp(21)
                    }
                }
            }
        }

        Row {
            id: chart

            readonly property var buckets: page.recap.buckets || []
            readonly property real peak: Math.max(1, Stats.peak(page.recap))
            readonly property real gap: buckets.length > 14 ? Theme.dp(6) : Theme.dp(20)
            readonly property real labelRoom: Math.max(Theme.dp(44), Math.ceil(Theme.sp(18) * 1.3) + Theme.dp(20))

            objectName: "statsChart"
            anchors.top: figures.bottom
            anchors.topMargin: Theme.dp(36)
            anchors.bottom: parent.bottom
            width: parent.width
            spacing: gap

            Repeater {
                model: chart.buckets

                Item {
                    readonly property string phase: Stats.when(page.recap, modelData.start)
                    readonly property real room: chart.height - chart.labelRoom - Theme.dp(30)

                    width: (chart.width - chart.gap * (chart.buckets.length - 1)) / Math.max(1, chart.buckets.length)
                    height: chart.height

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: bar.top
                        anchors.bottomMargin: Theme.dp(8)
                        text: Stats.barValue(page.recap, modelData.seconds)
                        color: Theme.textMuted
                        font.family: Theme.sans
                        font.pixelSize: Theme.sp(18)
                    }

                    Rectangle {
                        id: bar

                        objectName: "statsBar"
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: chart.labelRoom
                        width: parent.width
                        height: modelData.seconds > 0 ? Math.max(Theme.dp(6), parent.room * modelData.seconds / chart.peak) : (parent.phase === "now" ? Theme.dp(6) : 0)
                        radius: Math.min(Theme.dp(8), width / 3)
                        color: modelData.seconds > 0 ? Qt.rgba(0.949, 0.953, 0.961, 0.78) : Qt.rgba(0.949, 0.953, 0.961, 0.18)
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: Theme.dp(10)
                        text: Stats.barLabel(page.recap, modelData.start, index)
                        color: parent.phase === "now" ? Theme.text : parent.phase === "future" ? Theme.textFaint : Theme.textMuted
                        font.family: Theme.sans
                        font.weight: parent.phase === "now" ? Font.Bold : Font.Medium
                        font.pixelSize: Theme.sp(19)
                    }
                }
            }
        }
    }

    CapsLabel {
        id: caption

        anchors.left: ranking.left
        anchors.leftMargin: Theme.dp(4)
        anchors.top: parent.top
        anchors.topMargin: Theme.dp(34)
        text: "MOST PLAYED"
    }

    Text {
        anchors.centerIn: ranking
        visible: page.games.length === 0
        width: ranking.width - Theme.dp(80)
        horizontalAlignment: Text.AlignHCenter
        lineHeight: 1.2
        wrapMode: Text.WordWrap
        text: page.recap.previous || page.recap.next ? "Nothing played in this period." : "Games you play show up here with their time."
        color: Theme.textSecondary
        font.family: Theme.sans
        font.pixelSize: Theme.sp(24)
    }

    ListView {
        id: ranking

        objectName: "statsRanking"
        x: left.x + left.width + Theme.dp(80)
        width: parent.width - x - Theme.dp(80)
        anchors.top: caption.bottom
        anchors.topMargin: Theme.dp(16)
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Theme.dp(20)
        clip: true
        focus: !page.recordOpen
        interactive: false
        model: page.games
        currentIndex: page.index
        spacing: Theme.dp(8)
        highlightMoveDuration: Theme.durView
        preferredHighlightBegin: 0
        preferredHighlightEnd: height - Theme.dp(104)
        highlightRangeMode: ListView.ApplyRange

        delegate: Rectangle {
            id: entry

            objectName: "rankedGame"
            readonly property bool lit: index === page.index && ranking.activeFocus
            readonly property var game: api.gameIncludingHidden(modelData.id)

            width: ranking.width
            height: Theme.dp(104)
            radius: Theme.dp(16)
            color: lit ? Theme.text : Theme.surface

            Pointer {
                current: entry.lit
                radius: entry.radius
                onPicked: {
                    page.index = index;
                    ranking.forceActiveFocus();
                }
            }

            Text {
                id: rank
                x: Theme.dp(18)
                width: Theme.dp(34)
                anchors.verticalCenter: parent.verticalCenter
                horizontalAlignment: Text.AlignHCenter
                text: index + 1
                color: entry.lit ? Qt.rgba(0.063, 0.067, 0.086, 0.55) : Theme.textMuted
                font.family: Theme.sans
                font.weight: Font.DemiBold
                font.pixelSize: Theme.sp(22)
            }

            RoundedMask {
                id: cover
                anchors.left: rank.right
                anchors.leftMargin: Theme.dp(20)
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.dp(60)
                height: Theme.dp(80)
                radius: Theme.dp(8)

                Rectangle {
                    anchors.fill: parent
                    color: Theme.surface
                }

                Image {
                    anchors.fill: parent
                    source: entry.game ? entry.game.assets.boxFront : ""
                    sourceSize.width: 120
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                }
            }

            Column {
                id: hours
                anchors.right: parent.right
                anchors.rightMargin: Theme.dp(22)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.dp(3)

                Text {
                    anchors.right: parent.right
                    text: Stats.hm(modelData.seconds)
                    color: entry.lit ? Theme.onLight : Theme.text
                    font.family: Theme.sans
                    font.weight: Font.DemiBold
                    font.pixelSize: Theme.sp(24)
                }
                Text {
                    anchors.right: parent.right
                    text: Stats.count(modelData.days_played, "day", "days")
                    visible: modelData.days_played > 0
                    color: entry.lit ? Qt.rgba(0.063, 0.067, 0.086, 0.6) : Theme.textMuted
                    font.family: Theme.sans
                    font.pixelSize: Theme.sp(19)
                }
            }

            Column {
                anchors.left: cover.right
                anchors.leftMargin: Theme.dp(20)
                anchors.right: hours.left
                anchors.rightMargin: Theme.dp(22)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.dp(12)

                Text {
                    width: parent.width
                    text: modelData.title
                    elide: Text.ElideRight
                    fontSizeMode: Text.HorizontalFit
                    minimumPixelSize: Theme.dp(14)
                    color: entry.lit ? Theme.onLight : Theme.text
                    font.family: Theme.sans
                    font.weight: Font.DemiBold
                    font.pixelSize: Theme.sp(24)
                }

                Rectangle {
                    width: parent.width
                    height: Theme.dp(6)
                    radius: height / 2
                    color: entry.lit ? Qt.rgba(0.063, 0.067, 0.086, 0.1) : Qt.rgba(1, 1, 1, 0.08)

                    Rectangle {
                        width: parent.width * (page.games.length > 0 && page.games[0].seconds > 0 ? modelData.seconds / page.games[0].seconds : 0)
                        height: parent.height
                        radius: parent.radius
                        color: entry.lit ? Qt.rgba(0.063, 0.067, 0.086, 0.55) : Qt.rgba(0.949, 0.953, 0.961, 0.6)
                    }
                }
            }
        }

        Keys.onPressed: function (event) {
            var vertical = event.key === Qt.Key_Up || event.key === Qt.Key_Down;
            if (event.isAutoRepeat && !vertical)
                return;
            event.accepted = true;
            if (vertical)
                page.step(event.key === Qt.Key_Up ? -1 : 1);
            else if (api.keys.isAccept(event))
                page.openRecords();
            else if (api.keys.isFilters(event))
                page.cycle();
            else if (api.keys.isPageUp(event) || api.keys.isPageDown(event))
                page.period === "all" ? Sound.edge() : page.stepPeriod(api.keys.isPageUp(event) ? -1 : 1);
            else if (api.keys.isFirst(event) || api.keys.isLast(event))
                page.index = Sound.stepped(page.index, api.keys.isFirst(event) ? -page.games.length : page.games.length, page.games.length);
            else
                event.accepted = false;
        }
    }

    Item {
        id: panel

        objectName: "statsRecords"
        anchors.fill: parent
        z: 5
        focus: page.recordOpen
        opacity: page.recordOpen ? 1 : 0
        visible: opacity > 0.01

        Behavior on opacity {
            Ease {
                duration: Theme.durBase
            }
        }

        Keys.onPressed: function (event) {
            event.accepted = true;
            if (!event.isAutoRepeat && (api.keys.isCancel(event) || api.keys.isAccept(event)))
                page.closeRecords();
        }

        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(0.055, 0.059, 0.075, 0.6)
        }

        Rectangle {
            id: card

            anchors.centerIn: parent
            width: Theme.dp(980)
            height: Theme.dp(420)
            radius: Theme.dp(24)
            color: Qt.rgba(0.086, 0.09, 0.11, 0.97)
            border.width: Math.max(1, Theme.dp(1))
            border.color: Theme.surfaceBorder
            scale: page.recordOpen ? 1 : 0.97

            Behavior on scale {
                Ease {
                    duration: Theme.durBase
                }
            }

            RoundedMask {
                id: bigCover
                x: Theme.dp(40)
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.dp(255)
                height: Theme.dp(340)
                radius: Theme.dp(Theme.radiusCover)

                Rectangle {
                    anchors.fill: parent
                    color: Theme.surface
                }

                Image {
                    anchors.fill: parent
                    source: page.currentGame ? page.currentGame.assets.boxFront : ""
                    sourceSize.width: 510
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                }
            }

            Column {
                anchors.left: bigCover.right
                anchors.leftMargin: Theme.dp(44)
                anchors.right: parent.right
                anchors.rightMargin: Theme.dp(44)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Theme.dp(30)

                Column {
                    width: parent.width
                    spacing: Theme.dp(6)

                    CapsLabel {
                        text: "RECORDS"
                    }
                    Text {
                        width: parent.width
                        text: page.row ? page.row.title : ""
                        elide: Text.ElideRight
                        fontSizeMode: Text.HorizontalFit
                        minimumPixelSize: Theme.dp(14)
                        color: Theme.text
                        font.family: Theme.sans
                        font.weight: Font.Bold
                        font.pixelSize: Theme.sp(36)
                    }
                }

                Grid {
                    columns: 3
                    columnSpacing: Theme.dp(36)
                    rowSpacing: Theme.dp(24)

                    Repeater {
                        model: page.records

                        Column {
                            width: Theme.dp(190)

                            Text {
                                width: parent.width
                                text: modelData.value
                                elide: Text.ElideRight
                                fontSizeMode: Text.HorizontalFit
                                minimumPixelSize: Theme.dp(14)
                                color: Theme.text
                                font.family: Theme.sans
                                font.weight: Font.DemiBold
                                font.pixelSize: modelData.key === "first" || modelData.key === "last" ? Theme.sp(24) : Theme.sp(34)
                                height: Theme.dp(42)
                                verticalAlignment: Text.AlignBottom
                            }
                            Text {
                                text: modelData.label
                                color: Theme.textMuted
                                font.family: Theme.sans
                                font.pixelSize: Theme.sp(20)
                            }
                        }
                    }
                }
            }
        }
    }
}
