.pragma library

// The console's backdrop textures, January first: [top, middle, bottom, left-middle, right-middle].
var day = [
    ["d0d0d0", "bcbcbc", "dcdcdc", "c2c2c2", "c4c4c4"], ["d7d92a", "d0a70f", "d0b21a", "d2bb1a", "dac727"],
    ["77b617", "72b01c", "8bc027", "7da427", "7fb61c"], ["e25b7f", "df7f98", "dd91a0", "e45f87", "db9ea9"],
    ["168516", "168416", "158315", "136f13", "189918"], ["7d5ccd", "9b64cf", "b86ad1", "79549a", "a46ed5"],
    ["04d2d5", "02ccc2", "01c6ae", "00b2a5", "08e2d9"], ["2cb1d7", "0c64b2", "061e7a", "0e3a99", "0094ce"],
    ["c252d4", "b543c0", "a93daf", "cc5de0", "a13bb3"], ["dfb403", "e2a309", "e1a30f", "e3b304", "e3a40c"],
    ["98742e", "865c20", "784b19", "865c20", "865c20"], ["e2412b", "e3422c", "e5432d", "d23f2b", "e5432d"]
];
var night = [
    ["151515", "555555", "b6b7b7", "555555", "555555"], ["16160d", "575233", "c9c38f", "534e31", "585333"],
    ["10120c", "495237", "9fb17a", "434c31", "444c30"], ["0f0e0e", "705b5f", "cba7ae", "71595f", "705c60"],
    ["0e1d0e", "1a341a", "2e732e", "172917", "264a26"], ["0a0909", "5e4d6b", "d2a2dc", "5c4c69", "5f4e6d"],
    ["111212", "113937", "097771", "112828", "184746"], ["00083a", "003763", "2d909e", "005d79", "001d54"],
    ["27002c", "40004e", "54006f", "5f0081", "260036"], ["060000", "5c3900", "dd9100", "5c3a00", "5c3800"],
    ["0d0d0d", "4d3718", "805525", "4d3718", "4d3718"], ["0b0b0b", "311a16", "8d3225", "150e0e", "562c25"]
];
// Original at midnight as the console drew it, late August.
var seen = ["000004", "00000e", "0b0e36", "00001d", "000006"];
var names = ["Original", "Grey", "Yellow", "Green", "Pink", "Dark Green", "Lavender", "Turquoise", "Blue", "Purple", "Gold", "Brown", "Red"];
var swatches = ["", "#b6beca", "#cbb818", "#72aa20", "#df6d80", "#1b7b19", "#906dbd", "#22b8a9", "#0636a6", "#8d329c", "#bf900c", "#634214", "#c8261c"];

function channels(hex) {
    return [0, 2, 4].map(function (i) {
        return parseInt(hex.substr(i, 2), 16) / 255;
    });
}

function nightAt(hour) {
    if (hour < 5.17)
        return 0.75 * (1 - hour / 5.17);
    if (hour < 18.5)
        return 0;
    if (hour < 20.33)
        return (hour - 18.5) / 1.83;
    return 1 - 0.25 * (hour - 20.33) / 3.67;
}

function mixed(a, b, t) {
    return a.map(function (v, i) {
        return v + (b[i] - v) * t;
    });
}

var PALEST = 0.46;

function light(rgb) {
    return 0.3 * rgb[0] + 0.6 * rgb[1] + 0.1 * rgb[2];
}

// The console draws its textures darker and greyer than they are; fitted on its footage at noon.
function toned(rgb) {
    var lum = light(rgb);
    var out = rgb.map(function (v) {
        return 0.41 * v + 0.16 * lum + 0.044;
    });
    // White text stays readable on the pale months.
    var after = light(out);
    if (after > PALEST)
        out = out.map(function (v) {
            return v * PALEST / after;
        });
    return out;
}

// 0 by day to 1 at night.
function darkness(colour, mode, now) {
    var dark = mode === "night" ? 0.75 : mode === "day" || (mode === "console" && colour !== 0) ? 0 : nightAt(now.getHours() + now.getMinutes() / 60);
    return Math.min(1, dark / 0.75);
}

// colour 0 is the console's "Original": the date's month, walking into the next, and the hour.
// mode: "console" (the hour only for Original), "clock", "day" or "night". Returns 5 [r, g, b].
function backdrop(colour, mode, now) {
    var original = colour === 0;
    var month = original ? now.getMonth() : colour - 1;
    var along = original ? (now.getDate() - 1) / (month === 1 ? 28 : new Date(now.getFullYear(), month + 1, 0).getDate()) : 0;
    var dark = darkness(colour, mode, now);
    var next = (month + 1) % 12;
    // Night comes down from the top: how dark each point is, fitted on the console at 19:30 and midnight.
    var fall = [0.75, 1.9, 3.5, 2.5, 3.2];
    var nightGain = [0.06, 0.1, 0.42, 0.15, 0.06];
    var lag = [0.2, 0.2, 0, 0.2, 0.2];
    function late(month, i) {
        if (original && (month === 7 || month === 8))
            return channels(seen[i]);
        return channels(night[month][i]).map(function (v) {
            return v * nightGain[i];
        });
    }
    return [0, 1, 2, 3, 4].map(function (i) {
        var w = Math.max(0, Math.min(1, along * 1.2 - lag[i]));
        var d = toned(mixed(channels(day[month][i]), channels(day[next][i]), w));
        var n = mixed(late(month, i), late(next, i), w);
        // Blue lingers: the console's dusk is navy, not grey.
        return d.map(function (v, c) {
            return v + (n[c] - v) * Math.pow(dark, fall[i] * [1, 0.85, 1.35][c]);
        });
    });
}

// The brightest of the backdrop's points against the palest it gets.
function glare(colour, mode, now) {
    return Math.max.apply(null, backdrop(colour, mode, now).map(light)) / PALEST;
}
