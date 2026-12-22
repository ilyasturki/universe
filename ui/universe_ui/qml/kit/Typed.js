.pragma library

// What a real keyboard's key does to the text under edit: "put" (its `event.text`), "back", "done", "cancel" or "held", nothing.
// "" for a pad's key, and for one that types nothing. `digits`: the only characters a number takes, "" for any.
function by(event, mode, digits) {
    if (event.key === Qt.Key_Backspace)
        return "back";
    if (mode === "keyboard") {
        var done = event.key === Qt.Key_Return || event.key === Qt.Key_Enter;
        if (done || event.key === Qt.Key_Escape)
            return event.isAutoRepeat ? "held" : done ? "done" : "cancel";
    }
    var ch = event.text;
    if (ch.length !== 1 || ch < " " || ch === "\x7f" || (event.modifiers & (Qt.ControlModifier | Qt.AltModifier)))
        return "";
    return digits !== "" && digits.indexOf(ch) < 0 ? "held" : "put";
}
