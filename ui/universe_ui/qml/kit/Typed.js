.pragma library

// Each accent's combining mark, what it types before a space or a letter that takes no accent, and what it types twice.
var ACCENTS = {};
ACCENTS[Qt.Key_Dead_Grave] = ["\u0300", "`", "`"];
ACCENTS[Qt.Key_Dead_Acute] = ["\u0301", "'", "´"];
ACCENTS[Qt.Key_Dead_Circumflex] = ["\u0302", "^", "^"];
ACCENTS[Qt.Key_Dead_Tilde] = ["\u0303", "~", "~"];
ACCENTS[Qt.Key_Dead_Macron] = ["\u0304", "¯", "¯"];
ACCENTS[Qt.Key_Dead_Breve] = ["\u0306", "˘", "˘"];
ACCENTS[Qt.Key_Dead_Abovedot] = ["\u0307", "˙", "˙"];
ACCENTS[Qt.Key_Dead_Diaeresis] = ["\u0308", "\"", "¨"];
ACCENTS[Qt.Key_Dead_Abovering] = ["\u030a", "°", "°"];
ACCENTS[Qt.Key_Dead_Doubleacute] = ["\u030b", "˝", "˝"];
ACCENTS[Qt.Key_Dead_Caron] = ["\u030c", "ˇ", "ˇ"];
ACCENTS[Qt.Key_Dead_Cedilla] = ["\u0327", "¸", "¸"];
ACCENTS[Qt.Key_Dead_Ogonek] = ["\u0328", "˛", "˛"];

var pending = null;

// The characters a real keyboard's key types, "" for none. Qt gives an Item a dead key and its letter apart: they are joined here.
function chars(event) {
    var accent = ACCENTS[event.key];
    if (accent) {
        if (event.isAutoRepeat)
            return "";
        var before = pending;
        pending = before === accent ? null : accent;
        return !before ? "" : before === accent ? accent[2] : before[1];
    }
    var ch = event.text;
    if (ch.length !== 1 || ch < " " || ch === "\x7f" || (event.modifiers & (Qt.ControlModifier | Qt.AltModifier)))
        return "";
    if (!pending)
        return ch;
    var joined = (ch + pending[0]).normalize("NFC");
    var alone = pending[1];
    pending = null;
    return ch === " " ? alone : joined.length === 1 ? joined : alone + ch;
}

function forget() {
    var had = pending !== null;
    pending = null;
    return had;
}

// The characters of the last "put".
var text = "";

// What a real keyboard's key does to the text under edit: "put" (`text`), "back", "done", "cancel" or "held", nothing.
// "" for a pad's key, and for one that types nothing. `digits`: the only characters a number takes, "" for any.
function by(event, mode, digits) {
    if (event.key === Qt.Key_Backspace)
        return forget() ? "held" : "back";
    if (mode === "keyboard") {
        var done = event.key === Qt.Key_Return || event.key === Qt.Key_Enter;
        if (done || event.key === Qt.Key_Escape) {
            forget();
            return event.isAutoRepeat ? "held" : done ? "done" : "cancel";
        }
    }
    text = chars(event);
    if (text === "")
        return "";
    return digits !== "" && digits.indexOf(text) < 0 ? "held" : "put";
}
