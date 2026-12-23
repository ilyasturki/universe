import QtQuick

// Over a hint, or its glyph or its word: a tap is the button it names, or the hint's own `action`.
Touch {
    property string glyph: ""
    property var of: null

    objectName: "hint" + glyph
    action: of && of.action || api.keys.actions[glyph] || ""
    enabled: action !== ""
    onPicked: api.keys.pressHint(action)
}
