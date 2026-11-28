.pragma library

var PERIODS = ["week", "month", "year", "all"];
var NAMES = {
    week: "Week",
    month: "Month",
    year: "Year",
    all: "All time"
};
var STEPS = {
    week: "Weeks",
    month: "Months",
    year: "Years",
    all: ""
};
var MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
var WEEKDAYS = ["M", "T", "W", "T", "F", "S", "S"];

function following(period) {
    return PERIODS[(PERIODS.indexOf(period) + 1) % PERIODS.length];
}

function day(text) {
    if (!text)
        return null;
    var p = String(text).slice(0, 10).split("-");
    return new Date(Number(p[0]), Number(p[1]) - 1, Number(p[2]));
}

// The play day the core counts in: one runs from 06:00 to 06:00.
function today() {
    var d = new Date(Date.now() - 6 * 3600000);
    return new Date(d.getFullYear(), d.getMonth(), d.getDate());
}

function short(d) {
    return d.getDate() + " " + MONTHS[d.getMonth()].slice(0, 3);
}

function title(recap) {
    if (!recap || !recap.period)
        return "";
    var start = day(recap.start), end = day(recap.end);
    if (recap.period === "all")
        return NAMES.all;
    if (recap.period === "year")
        return String(start.getFullYear());
    if (recap.period === "month")
        return MONTHS[start.getMonth()] + " " + start.getFullYear();
    var span = start.getMonth() === end.getMonth() ? start.getDate() + " – " + short(end) : short(start) + " – " + short(end);
    return end.getFullYear() === today().getFullYear() ? span : span + " " + end.getFullYear();
}

function pad(n) {
    return (n < 10 ? "0" : "") + n;
}

// "45 min", "16 h 54", "136 h": minutes drop once the hours reach a hundred.
function hm(seconds) {
    var s = Math.max(0, Math.round(seconds || 0));
    if (s < 3600)
        return (s > 0 ? Math.max(1, Math.floor(s / 60)) : 0) + " min";
    var h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60);
    return h >= 100 ? h + " h" : h + " h " + pad(m);
}

// The consoles' spelling, `unit` the console's word for hours: "45 min", "3 hr 20 min", "120 hr".
function spelled(seconds, unit) {
    var s = Math.max(0, Math.round(seconds || 0));
    if (s < 3600)
        return (s > 0 ? Math.max(1, Math.floor(s / 60)) : 0) + " min";
    var h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60);
    return h >= 100 || m === 0 ? h + " " + unit : h + " " + unit + " " + m + " min";
}

function count(n, one, many) {
    return n + " " + (n === 1 ? one : many);
}

function date(text) {
    if (!text)
        return "";
    var d = new Date(text);
    if (isNaN(d.getTime()))
        return "";
    return short(d) + " " + d.getFullYear();
}

function monthly(recap) {
    return recap.period === "year" || recap.period === "all";
}

// "now" for today's bucket, "future" for one still ahead, "" for the past.
function when(recap, start) {
    var t = today(), b = day(start);
    if (monthly(recap)) {
        var a = t.getFullYear() * 12 + t.getMonth(), m = b.getFullYear() * 12 + b.getMonth();
        return m === a ? "now" : m > a ? "future" : "";
    }
    return b.getTime() === t.getTime() ? "now" : b > t ? "future" : "";
}

function barLabel(recap, start, index) {
    var d = day(start);
    if (recap.period === "week")
        return WEEKDAYS[index];
    if (recap.period === "month")
        return d.getDate() === 1 || d.getDate() % 5 === 0 ? String(d.getDate()) : "";
    if (recap.period === "year")
        return MONTHS[d.getMonth()].charAt(0);
    return d.getMonth() === 0 || index === 0 ? String(d.getFullYear()) : "";
}

// What a bar carries above it: the time for a week, whole hours for a year, nothing where the bars are too narrow to hold it.
function barValue(recap, seconds) {
    if (!seconds || recap.period === "month" || (recap.period === "all" && recap.buckets.length > 12))
        return "";
    return recap.period === "week" ? hm(seconds) : Math.max(1, Math.round(seconds / 3600)) + " h";
}

// A game's record across all time, keyed for the tests and labelled for the page.
function records(record) {
    var r = record || {};
    var dated = r.sessions > 0;
    return [
        {
            key: "total",
            label: "Total",
            value: hm(r.total_s)
        },
        {
            key: "sessions",
            label: "Sessions",
            value: String(r.sessions || 0)
        },
        {
            key: "average",
            label: "Average",
            value: dated ? hm(r.average_s) : "–"
        },
        {
            key: "longest",
            label: "Longest",
            value: dated ? hm(r.longest_s) : "–"
        },
        {
            key: "first",
            label: "First played",
            value: date(r.first_played) || "–"
        },
        {
            key: "last",
            label: "Last played",
            value: date(r.last_played) || "–"
        }
    ];
}

function peak(recap) {
    var top = 0;
    (recap.buckets || []).forEach(function (b) {
        top = Math.max(top, b.seconds);
    });
    return top;
}
