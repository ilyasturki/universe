.pragma library

function escaped(text) {
    return text.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

// A step, a heading or a fence whose words are not there yet.
var UNSAID = /(^|\n)[ \t]*(?:[-*+_]{1,3}|\d{1,3}[.)]?|#{1,6}|>|`{1,3}\w*|~{1,3})[ \t]*$/;
// A stress just opened, its first word still to come.
var OPENED = /(^|[\s(])(?:\*{1,3}|_{1,3}|~{1,2}|`|\[[^\]\n]*)$/;

// `strong` turns a stressed run into the look's own markup. A mark still waiting for its other half is dropped, never shown.
function inline(text, strong) {
    var kept = [];
    function keep(run) {
        kept.push(run);
        return "\u0001" + (kept.length - 1) + "\u0002";
    }
    return escaped(text.replace(/`+([^`]+)`*/g, (m, code) => keep(code)).replace(/\\([\\`*_~\[\](){}#+.!|>-])/g, (m, mark) => keep(mark)).replace(/<br\s*\/?>/gi, " "))
        .replace(/!?\[([^\]]+)\]\([^)\s]*\)?/g, "$1")
        .replace(/\*\*(.+?)(?:\*\*|$)/g, (m, run) => strong(run)).replace(/\*\*$/, "")
        .replace(/(^|[^\w])__(\S.*?)(?:__(?!\w)|$)/g, (m, before, run) => before + strong(run))
        .replace(/~~(\S.*?)(?:~~|$)/g, "<s>$1</s>")
        .replace(/(^|[\s(>])\*(\S[^*]*?)(?:\*|$)/g, "$1$2")
        .replace(/(^|[\s(>])_(\S[^_]*?)(?:_(?!\w)|$)/g, "$1$2")
        .replace(/\u0001(\d+)\u0002/g, (m, i) => escaped(kept[i]));
}

function cells(line) {
    return line.trim().replace(/^\||\|$/g, "").split("|").map(c => c.trim());
}

// The answer's Markdown as blocks, each drawn on its own so that only the last one is laid out again while the text arrives:
// { kind: "text" | "head" | "item" | "quote" | "code" | "table", mark, text, rows }. `coming`: more is on its way.
function blocks(text, coming) {
    var out = [], open = null, fence = "";
    if (coming)
        text = text.replace(UNSAID, "").replace(OPENED, "$1").replace(/\n[ \t]*\|[^\n]*[^|\s][ \t]*$/, "");
    function add(kind, mark, body) {
        var made = { kind: kind, mark: mark, text: body, rows: [] };
        out.push(made);
        return made;
    }
    text.split("\n").forEach(function (line) {
        var found = /^\s*(`{3,}|~{3,})(.*)$/.exec(line);
        if (fence !== "") {
            if (found && found[1].indexOf(fence) === 0 && found[2].trim() === "") {
                fence = "";
                open = null;
            } else {
                open.text += (open.text === "" ? "" : "\n") + line;
            }
        } else if (found && found[2].indexOf("`") < 0) {
            fence = found[1];
            open = add("code", "", "");
        } else if (line.trim() === "" || /^\s*([-*_])(?:\s*\1){2,}\s*$/.test(line)) {
            open = null;
        } else if (/^\s*\|/.test(line)) {
            if (/^[\s|:-]+$/.test(line))
                return;
            if (!open || open.kind !== "table")
                open = add("table", "", "");
            open.rows.push(cells(line));
        } else if ((found = /^\s*#{1,6}\s+(.*?)\s*#*$/.exec(line))) {
            add("head", "", found[1].replace(/\*\*/g, ""));
            open = null;
        } else if ((found = /^\s*(?:>\s?)+(?:[-*+]\s+)?(.*)$/.exec(line))) {
            if (open && open.kind === "quote")
                open.text = (open.text + " " + found[1].trim()).trim();
            else
                open = add("quote", "", found[1].trim());
        } else if ((found = /^\s*(?:([-*+])|(\d+)[.)])\s+(?:\[[ xX]\]\s+)?(.*)$/.exec(line))) {
            open = add("item", found[2] || "", found[3]);
        } else if (open && open.kind !== "table") {
            open.text += " " + line.trim();
        } else {
            open = add("text", "", line.trim());
        }
    });
    return out.filter(b => b.text !== "" || b.rows.length > 0);
}
