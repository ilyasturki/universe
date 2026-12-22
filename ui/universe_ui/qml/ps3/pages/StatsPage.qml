import QtQuick
import "../core"
import "../sound"
import "../ui"
import "Entries.js" as Entries
import "../../core/Stats.js" as Stats

// Play time as one column of the cross: the period, the games played in it, then its days or months.
FocusScope {
    id: page

    objectName: "statsPage"
    property var shell: null
    property var args: ({})
    readonly property var hints: [
        {
            glyph: "LB RB",
            label: "Switch Period"
        },
        {
            glyph: "LT RT",
            label: "Earlier / Later"
        }
    ]
    signal closeRequested
    focus: true

    property string period: "week"
    // Any day of the period shown, "" for today's.
    property string anchor: ""
    property var recap: ({})

    readonly property var games: recap.games || []

    readonly property var entries: {
        if (!recap.period)
            return [];
        var out = [
            {
                key: "period",
                icon: "clock",
                title: Stats.title(recap),
                value: Stats.NAMES[period],
                desc: Stats.spelled(recap.total_s, "h") + " played  ·  " + Stats.count(recap.games_played || 0, "game", "games") + "  ·  " + Stats.count(recap.days_played || 0, "day", "days") + "  ·  " + Stats.count(recap.sessions || 0, "session", "sessions")
            }
        ];
        var most = games.length > 0 ? Math.max(1, games[0].seconds) : 1;
        games.forEach(function (g) {
            var game = api.gameIncludingHidden(g.id);
            out.push({
                key: "game:" + g.id,
                gameId: g.id,
                game: game,
                icon: "pad",
                picture: game ? Entries.picture(game) : "",
                wide: true,
                title: g.title,
                value: Stats.spelled(g.seconds, "h"),
                desc: g.days_played > 0 ? Stats.count(g.days_played, "day", "days") : "",
                bar: g.seconds / most
            });
        });
        if (games.length === 0)
            out.push({
                key: "empty",
                heading: true,
                title: "No games played in this period."
            });
        var buckets = (recap.buckets || []).filter(function (b) {
            return Stats.when(recap, b.start) !== "future";
        });
        var peak = Math.max(1, Stats.peak(recap));
        if (Stats.peak(recap) > 0) {
            out.push({
                key: "buckets",
                heading: true,
                title: recap.period === "week" || recap.period === "month" ? "Days" : recap.period === "year" ? "Months" : "Years"
            });
            if (recap.period === "all")
                buckets = buckets.reduce(function (years, b) {
                    var year = b.start.slice(0, 4);
                    var last = years[years.length - 1];
                    if (last && last.start.slice(0, 4) === year)
                        last.seconds += b.seconds;
                    else
                        years.push({
                            start: b.start,
                            seconds: b.seconds
                        });
                    return years;
                }, []);
            if (recap.period === "all")
                peak = buckets.reduce(function (top, b) {
                    return Math.max(top, b.seconds);
                }, 1);
            buckets.forEach(function (b) {
                out.push({
                    key: "bucket:" + b.start,
                    icon: "chart",
                    title: bucketName(b.start),
                    value: b.seconds > 0 ? Stats.spelled(b.seconds, "h") : "—",
                    bar: b.seconds / peak
                });
            });
        }
        return out;
    }

    function bucketName(start) {
        var d = Stats.day(start);
        if (recap.period === "all")
            return String(d.getFullYear());
        if (recap.period === "year")
            return Stats.MONTHS[d.getMonth()];
        var weekday = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][d.getDay()];
        return weekday + " " + d.getDate();
    }

    function reload() {
        var here = column.current ? column.current.key : "";
        recap = api.universe.stats(period, anchor) || {};
        var at = entries.findIndex(function (e) {
            return e.key === here;
        });
        if (at >= 0)
            column.index = at;
        else
            column.jumpTo(Math.min(column.index, entries.length - 1));
    }

    function setPeriod(p) {
        Sound.play("tick");
        period = p;
        column.jumpTo(0);
        reload();
    }

    function switchPeriod(d) {
        var next = Stats.PERIODS.indexOf(period) + d;
        if (next < 0 || next >= Stats.PERIODS.length)
            Sound.play("edge");
        else
            setPeriod(Stats.PERIODS[next]);
    }

    function stepPeriod(d) {
        var to = period === "all" ? null : d < 0 ? recap.previous : recap.next;
        if (!to) {
            Sound.play("edge");
            return;
        }
        Sound.play("tick");
        anchor = to;
        column.jumpTo(0);
        reload();
    }

    function openRecords(id) {
        Sound.play("ok");
        shell.push("pages/PlayRecordsPage.qml", {
            gameId: id
        });
    }

    function pickPeriod() {
        Sound.play("ok");
        shell.pick({
            title: "Period",
            choices: Stats.PERIODS.map(function (p) {
                return Stats.NAMES[p];
            }),
            index: Stats.PERIODS.indexOf(period)
        }, function (i) {
            if (i >= 0 && Stats.PERIODS[i] !== page.period)
                page.setPeriod(Stats.PERIODS[i]);
        });
    }

    function options() {
        var row = column.current;
        var items = Stats.PERIODS.filter(function (p) {
            return p !== page.period;
        }).map(function (p) {
            return {
                label: Stats.NAMES[p],
                act: p
            };
        });
        if (row && row.gameId)
            items.push({
                label: "Play Records",
                act: "records",
                gap: true
            });
        if (recap.previous)
            items.push({
                label: "Previous " + Stats.NAMES[period],
                act: "previous",
                gap: !(row && row.gameId)
            });
        if (recap.next)
            items.push({
                label: "Next " + Stats.NAMES[period],
                act: "next"
            });
        Sound.play("ok");
        var id = row ? row.gameId : "";
        shell.showMenu({
            title: Stats.title(recap),
            items: items
        }, function (i) {
            if (i < 0)
                return;
            var act = items[i].act;
            if (act === "records")
                page.openRecords(id);
            else if (act === "previous" || act === "next")
                page.stepPeriod(act === "previous" ? -1 : 1);
            else
                page.setPeriod(act);
        });
    }

    onArgsChanged: {
        if (args && args.period)
            period = args.period;
        if (args && args.anchor !== undefined)
            anchor = args.anchor;
        reload();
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

    Trail {
        icon: "chart"
    }

    XColumn {
        id: column

        objectName: "statsRanking"
        anchors.fill: parent
        focus: true
        anchorX: Theme.dp(640)
        titleGap: 120
        aboveY: Theme.dp(330)
        valueRight: Math.min(width - Theme.dp(120), Theme.dp(1440))
        menued: page.shell !== null && page.shell.menuUp
        entries: page.entries

        onActivated: (i, entry) => {
            if (entry.gameId)
                page.openRecords(entry.gameId);
            else if (entry.key === "period")
                page.pickPeriod();
            else
                Sound.play("edge");
        }
        onOptions: page.options()
        onLetterRequested: d => page.switchPeriod(d)
        onEscapedLeft: {
            Sound.play("back");
            page.shell.pop();
        }
        onEscapedRight: Sound.play("edge")

        // Inside the column so L2 and R2 reach here before it pages with them.
        Item {
            focus: true
            Keys.onPressed: function (event) {
                if (api.keys.isPageUp(event) || api.keys.isPageDown(event)) {
                    event.accepted = true;
                    if (!event.isAutoRepeat)
                        page.stepPeriod(api.keys.isPageUp(event) ? -1 : 1);
                }
            }
        }
    }
}
