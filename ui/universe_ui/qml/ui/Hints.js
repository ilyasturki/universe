.pragma library

// The near-global hint goes right, so it never moves as the labels around it change.
var RIGHT = ["LB RB"];

function arrange(hints) {
    var out = { left: [], right: [] };
    for (var i = 0; i < (hints || []).length; i++) {
        var h = hints[i];
        if (h && h.glyph)
            (RIGHT.indexOf(h.glyph) >= 0 ? out.right : out.left).push(h);
    }
    return out;
}

// The setup's hints, one key an action: a button in focus is taken by A, so its own key is not listed beside it; a keyboard has no X, Continue is Enter on its button.
// `order` is the letters of the glyphs in the order they read.
function setup(pad, onButton, onNext, accept, back, next, order) {
    var by = {};
    if (onButton) {
        by.A = onNext ? next : back;
        if (onNext)
            by.B = back;
        else if (pad && next)
            by.X = next;
    } else {
        if (accept)
            by.A = accept;
        by.B = back;
        if (pad && next)
            by.X = next;
    }
    return (order || "ABX").split("").filter(function (g) {
        return by[g];
    }).map(function (g) {
        return { glyph: g, label: by[g] };
    });
}
