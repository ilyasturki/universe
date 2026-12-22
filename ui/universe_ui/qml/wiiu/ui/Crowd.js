.pragma library

// The plaza's little folk, drawn as SVG: a bean body, a face, one of eight things on the head; poses stand, step, step, cheer.

var COLORS = ["#e9a21f", "#2f9ee0", "#3fb548", "#ea5f9d", "#8e6bd0", "#e8603c", "#16ada2", "#7d8b8a"];
var HATS = 8;

var cache = {};

function shade(hex, t) {
    var n = parseInt(hex.slice(1), 16);
    var to = t < 0 ? 0 : 255, k = Math.abs(t);
    function ch(s) {
        var v = (n >> s) & 255;
        return Math.round(v + (to - v) * k);
    }
    return "#" + ((1 << 24) + (ch(16) << 16) + (ch(8) << 8) + ch(0)).toString(16).slice(1);
}

function sprite(color, hat, pose) {
    var key = color + ":" + hat + ":" + pose;
    if (cache[key])
        return cache[key];
    var body = COLORS[color], dark = shade(body, -0.3), foot = shade(body, -0.45);
    function ellipse(x, y, rx, ry, fill, extra) {
        return "<ellipse cx='" + x + "' cy='" + y + "' rx='" + rx + "' ry='" + ry + "' fill='" + fill + "'" + (extra || "") + "/>";
    }
    function line(d, width, stroke) {
        return "<path d='" + d + "' fill='none' stroke='" + stroke + "' stroke-width='" + width + "' stroke-linecap='round'/>";
    }
    function path(d, fill) {
        return "<path d='" + d + "' fill='" + fill + "'/>";
    }
    var hop = pose === 3 ? -7 : pose === 0 ? 0 : -1.5;
    var out = ellipse(23 + (pose === 1 ? -3 : 0), 80 - (pose === 1 ? 4 : 0) - (pose === 3 ? 6 : 0), 7, 4.5, foot) + ellipse(41 + (pose === 2 ? 3 : 0), 80 - (pose === 2 ? 4 : 0) - (pose === 3 ? 6 : 0), 7, 4.5, foot);
    out += "<g transform='translate(0 " + hop + ")'>";
    out += "<defs><linearGradient id='g' x1='0' y1='0' x2='1' y2='1'><stop offset='0' stop-color='" + shade(body, 0.35) + "'/><stop offset='0.6' stop-color='" + body + "'/><stop offset='1' stop-color='" + shade(body, -0.25) + "'/></linearGradient></defs>";
    out += path("M32 22C50 22 55 50 55 66C55 82 9 82 9 66C9 50 14 22 32 22Z", "url(#g)");
    if (pose === 3)
        out += line("M12 56L5 40M52 56L59 40", 6, body);
    out += ellipse(32, 43, 16, 13, "#fdf0dc") + ellipse(26, 42, 2.6, 3.4, "#35302d") + ellipse(38, 42, 2.6, 3.4, "#35302d") + line("M28 48Q32 53 36 48", 1.6, "#35302d");
    switch (hat) {
    case 0:
        out += line("M32 23L32 11", 3.5, dark) + ellipse(32, 9, 6, 6, "#ffffff");
        break;
    case 1:
        out += line("M32 23L32 14", 3.5, dark) + ellipse(40, 11, 10, 5.5, "#5cbf3a", " transform='rotate(-23 40 11)'");
        break;
    case 2:
        out += path("M38 25L50 11L51 34Z", dark) + path("M26 25L14 11L13 34Z", dark);
        break;
    case 3:
        out += path("M18 31A14 14 0 0 1 46 31Z", dark) + path("M32 28H54V32H32Z", dark);
        break;
    case 4:
        out += line("M32 23L32 14", 3.5, dark) + ellipse(23, 13, 10, 3.5, "#ffd23f") + ellipse(41, 13, 10, 3.5, "#ffd23f");
        break;
    case 5:
        out += ellipse(32, 20, 8, 8, dark) + ellipse(40, 24, 5, 5, dark);
        break;
    case 6:
        out += line("M13 34Q32 4 51 34", 3.5, dark) + ellipse(12, 43, 6, 6, dark) + ellipse(52, 43, 6, 6, dark);
        break;
    default:
        out += path("M20 26V11L26 18L32 9L38 18L44 11V26Z", "#ffd23f");
    }
    out += "</g>";
    cache[key] = "data:image/svg+xml," + encodeURIComponent("<svg xmlns='http://www.w3.org/2000/svg' width='64' height='88' viewBox='0 0 64 88'>" + out + "</svg>");
    return cache[key];
}

// More of them the longer a game was played: three for a new one, thirty for a long one.
function headcount(seconds) {
    return Math.max(3, Math.min(30, Math.round(3 + Math.sqrt(seconds / 3600) * 3)));
}

// Those who walk from one game to another, more of them the more was played in all.
function strollers(seconds, games) {
    var rnd = seeded("strollers"), out = [];
    var count = Math.max(12, Math.min(60, Math.round(Math.sqrt(seconds / 3600) * 4)));
    for (var k = 0; k < count; k++) {
        var from = k % games;
        out.push({
            color: Math.floor(rnd() * COLORS.length),
            hat: Math.floor(rnd() * HATS),
            phase: rnd(),
            from: from,
            to: (from + 1 + Math.floor(rnd() * (games - 1))) % games,
            along: rnd(),
            aside: rnd() * 2 - 1,
            ahead: rnd() * 2 - 1,
            wait: 0
        });
    }
    return out;
}

function stroll(p, dt, games) {
    if (p.wait > 0) {
        p.wait -= dt;
        return;
    }
    p.along += dt * (0.07 + 0.05 * p.phase);
    if (p.along < 1)
        return;
    p.along = 0;
    p.from = p.to;
    p.to = (p.from + 1 + Math.floor(Math.random() * (games - 1))) % games;
    p.wait = 1 + Math.random() * 3;
}

// The same games gather the same crowd every time.
function seeded(text) {
    var seed = 7;
    for (var i = 0; i < text.length; i++)
        seed = (seed * 31 + text.charCodeAt(i)) % 2147483646;
    seed += 1;
    return function () {
        seed = (seed * 48271) % 2147483647;
        return seed / 2147483647;
    };
}

// Offsets in ring units around their icon.
function crowd(id, count) {
    var rnd = seeded(id), out = [];
    var color = Math.floor(rnd() * COLORS.length);
    for (var k = 0; k < count; k++) {
        var a = k / count * 6.283 + rnd(), r = 0.5 + rnd() * 0.8;
        var x = Math.cos(a) * r, y = 0.62 + Math.sin(a) * r * 0.36;
        out.push({
            color: color,
            homeX: x,
            homeY: y,
            x: x,
            y: y,
            toX: x,
            toY: y,
            wait: rnd() * 5,
            hat: Math.floor(rnd() * HATS),
            phase: rnd(),
            facing: 1,
            walking: false
        });
    }
    return out;
}

function line(seconds) {
    var hours = seconds / 3600;
    var time = hours >= 10 ? Math.round(hours) + " h" : hours >= 1 ? (Math.round(hours * 10) / 10) + " h" : Math.round(seconds / 60) + " min";
    if (seconds < 60)
        return "Not played yet. Go on in!";
    if (hours >= 30)
        return time + " in already!";
    if (hours <= 3)
        return "Only " + time + " so far. Back for more?";
    return time + " so far.";
}
