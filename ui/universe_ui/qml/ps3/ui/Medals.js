.pragma library

var GRADES = ["platinum", "gold", "silver", "bronze"];
// The console's points for a level; a store's achievement has no grade and counts as bronze.
var POINTS = { platinum: 180, gold: 90, silver: 30, bronze: 15, "": 15 };
var SHADES = {
    platinum: ["#f2f7ff", "#a9bfe0", "#5d6f93"],
    gold: ["#ffe9a3", "#d9a62e", "#7d5a10"],
    silver: ["#ffffff", "#bcc3cc", "#666d78"],
    bronze: ["#f3c5a0", "#b9744a", "#6c3b1d"],
    "": ["#eef0f8", "#b4b6ca", "#5f6079"]
};

function svg(body) {
    return "data:image/svg+xml;utf8," + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256" viewBox="0 0 100 100">' + body + '</svg>');
}

function coin(grade) {
    var s = SHADES[grade] || SHADES[""];
    return svg('<defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="' + s[0] + '"/><stop offset="1" stop-color="' + s[1] + '"/></linearGradient></defs>'
        + '<circle cx="50" cy="50" r="48" fill="url(#g)" stroke="' + s[2] + '" stroke-width="2.5"/>'
        + '<circle cx="50" cy="50" r="37" fill="none" stroke="' + s[2] + '" stroke-width="2.5" stroke-dasharray="3 3"/>'
        + '<path fill="' + s[2] + '" d="M36 28h28v5h11c1 13-5 19-14 20-2 4-5 6-8 7v7h7l3 6v2H37v-2l3-6h7v-7c-3-1-6-3-8-7-9-1-15-7-14-20h11zM30 38c0 5 2 9 7 10-1-3-1-6-1-10zM64 38c0 4 0 7-1 10 5-1 7-5 7-10z"/>');
}

function plate() {
    return svg('<rect x="3" y="3" width="94" height="94" rx="8" fill="#cfd2e6" fill-opacity="0.75"/>'
        + '<path fill="#ffffff" fill-rule="evenodd" d="M34 46V36c0-22 32-22 32 0v10h5v32H29V46zM42 46h16V36c0-11-16-11-16 0z"/>');
}

function levelAt(points) {
    var floor = 0, level = 1;
    for (;;) {
        var need = level === 1 ? 200 : level === 2 ? 400 : level === 3 ? 600 : level === 4 ? 1200 : level === 5 ? 1600 : level < 12 ? 2000 : 8000;
        if (points < floor + need)
            return { level: level, percent: Math.floor(100 * (points - floor) / need) };
        floor += need;
        level++;
    }
}

function tally(rows) {
    var out = { platinum: 0, gold: 0, silver: 0, bronze: 0, plain: 0, graded: false, points: 0 };
    rows.forEach(function (r) {
        if (r.grade)
            out.graded = true;
        if (!r.unlocked)
            return;
        out[r.grade || "plain"]++;
        out.points += POINTS[r.grade] || POINTS[""];
    });
    return out;
}

function stamp(at, fallback) {
    var d = new Date(at || "");
    if (isNaN(d.getTime()) || d.getFullYear() <= 1971)
        return fallback || "";
    var two = function (n) {
        return (n < 10 ? "0" : "") + n;
    };
    return d.getDate() + "/" + (d.getMonth() + 1) + "/" + d.getFullYear() + "  " + two(d.getHours()) + ":" + two(d.getMinutes());
}
