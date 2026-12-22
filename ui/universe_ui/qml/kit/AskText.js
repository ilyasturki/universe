.pragma library

function escaped(text) {
    return text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

// `strong` turns a stressed run into the look's own markup. A mark still waiting for its other half is dropped, never shown.
function inline(text, strong) {
    return escaped(text).replace(/\[([^\]]+)\]\([^)\s]*\)?/g, "$1").replace(/`([^`]*)`?/g, "$1").replace(/\*\*(.+?)(?:\*\*|$)/g, function (m, run) {
        return strong(run);
    }).replace(/\*\*$/, "").replace(/(^|[\s(])\*(\S[^*]*?)(?:\*|$)/g, "$1$2");
}

function cells(line) {
    return line.trim().replace(/^\||\|$/g, "").split("|").map(c => c.trim());
}

// The answer's Markdown as blocks, each drawn on its own so that only the last one is laid out again while the text arrives:
// { kind: "text" | "head" | "item" | "table", mark, text, rows }.
function blocks(text) {
    var out = [], open = null;
    // A step whose words are not there yet.
    var lines = text.replace(/\n\s*(?:[-*+]|\d{1,2}[.)]|#{1,6})\s*$/, "").split("\n");
    for (var i = 0; i < lines.length; i++) {
        var line = lines[i], found;
        if (line.trim() === "") {
            open = null;
        } else if (/^\s*\|/.test(line)) {
            if (/^[\s|:-]+$/.test(line))
                continue;
            if (!open || open.kind !== "table") {
                open = { kind: "table", mark: "", text: "", rows: [] };
                out.push(open);
            }
            open.rows.push(cells(line));
        } else if ((found = /^\s*#{1,6}\s+(.*)$/.exec(line))) {
            out.push({ kind: "head", mark: "", text: found[1].replace(/\*\*/g, ""), rows: [] });
            open = null;
        } else if ((found = /^\s*(?:([-*+])|(\d+)[.)])\s+(.*)$/.exec(line))) {
            open = { kind: "item", mark: found[2] || "", text: found[3], rows: [] };
            out.push(open);
        } else if (open && open.kind !== "table") {
            open.text += " " + line.trim();
        } else {
            open = { kind: "text", mark: "", text: line.trim(), rows: [] };
            out.push(open);
        }
    }
    return out;
}
