import QtQuick
import "../core"
import "../sound"
import "../../kit/Typed.js" as Typed

Modal {
    id: sheet

    property string title: ""
    property string text: ""
    property int max: 64
    // Two fields (`labels` names them) over one keyboard: `text` is the one at `typing`, `values` keeps both.
    property var labels: []
    property var values: ["", ""]
    property int typing: 0
    readonly property bool pair: labels.length === 2
    property bool secret: false
    property bool revealed: false
    readonly property string masked: secret && !revealed ? "•".repeat(text.length) : text
    readonly property alias numeric: panel.numeric
    readonly property alias symbols: panel.symbols
    readonly property alias shift: panel.shift
    readonly property alias rowIndex: panel.rowIndex
    readonly property alias colIndex: panel.colIndex

    readonly property bool byPad: api.keys.mode === "pad"
    readonly property var hints: (secret ? [
            {
                glyph: byPad ? "RB" : "Start",
                label: revealed ? "Hide" : "Show"
            }
        ] : []).concat(!byPad ? [
        {
            glyph: "A",
            label: !pair ? "Done" : typing === 0 ? "Next" : "Save"
        },
        {
            glyph: "B",
            label: "Cancel"
        }
    ] : [
        {
            glyph: "Y",
            label: "Space"
        },
        {
            glyph: "X",
            label: "Cancel"
        },
        {
            glyph: "B",
            label: "Delete"
        },
        {
            glyph: "Start",
            label: !pair ? "Done" : typing === 0 ? "Next" : "Save"
        },
        {
            glyph: "A",
            label: "Select"
        }
    ])

    carded: false
    scrimColor: "black"
    scrimOpacity: 0.95
    onOpenChanged: if (open)
        panel.built = true

    function show(spec, done) {
        labels = [];
        title = spec.title || "";
        text = spec.value === undefined || spec.value === null ? "" : String(spec.value);
        max = spec.max || 64;
        secret = spec.secret === true;
        revealed = false;
        panel.numeric = spec.numeric === true;
        panel.symbols = spec.path === true;
        panel.reset();
        present(done);
    }

    // { title, labels: [a, b], first, second }: Done on the first field moves to the second, on the second gives `done([first, second])`.
    function showPair(spec, done) {
        labels = spec.labels;
        values = [String(spec.first || ""), String(spec.second || "")];
        typing = 0;
        title = spec.title || "";
        text = values[0];
        max = spec.max || 64;
        secret = false;
        panel.numeric = false;
        panel.symbols = false;
        panel.reset();
        present(done);
    }

    function switchField(k) {
        var kept = values.slice();
        kept[typing] = text;
        values = kept;
        typing = k;
        text = values[k];
    }

    function accept() {
        if (pair && typing === 0) {
            if (text === "")
                Sound.play("edge");
            else {
                Sound.play("ok");
                switchField(1);
            }
            return;
        }
        Sound.play("ok");
        if (pair) {
            switchField(1);
            finish([values[0], values[1]]);
        } else
            finish(text);
    }

    function cancel() {
        Sound.play("back");
        finish(null);
    }

    function put(ch) {
        if (text.length >= max) {
            Sound.play("edge");
            return;
        }
        text += ch;
    }

    function backspace() {
        text = text.slice(0, -1);
    }

    function reveal() {
        Sound.play("type");
        revealed = !revealed;
    }

    function press() {
        panel.press();
    }
    function move(dr, dc) {
        panel.move(dr, dc);
    }

    Keys.onLeftPressed: panel.move(0, -1)
    Keys.onRightPressed: panel.move(0, 1)
    Keys.onUpPressed: panel.move(-1, 0)
    Keys.onDownPressed: panel.move(1, 0)

    Keys.onPressed: function (event) {
        event.accepted = true;
        if (pair && (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)) {
            Sound.play("type");
            switchField(1 - typing);
            return;
        }
        var typed = Typed.by(event, api.keys.mode, panel.numeric ? "0123456789-." : "");
        if (typed === "put" || (typed === "back" && text !== "")) {
            Sound.play("type");
            typed === "put" ? put(Typed.text) : backspace();
            return;
        }
        if (typed === "done")
            accept();
        else if (typed === "cancel")
            cancel();
        if (typed !== "" || event.isAutoRepeat)
            return;
        if (api.keys.isAccept(event))
            panel.press();
        else if (api.keys.isCancel(event) && text === "")
            cancel();
        else if (api.keys.isCancel(event)) {
            Sound.play("type");
            backspace();
        } else if (api.keys.isDetails(event))
            cancel();
        else if (api.keys.isFilters(event)) {
            Sound.play("type");
            put(" ");
        } else if (api.keys.isMenu(event) && secret && api.keys.mode === "keyboard")
            reveal();
        else if (api.keys.isMenu(event))
            accept();
        else if (api.keys.isNextPage(event) && secret)
            reveal();
    }

    component Field: Item {
        id: field

        property string name: ""
        property string value: ""
        property bool active: true
        // A text past its line is read over its last lines, up from the caret.
        readonly property bool long: !sheet.pair && ruler.advanceWidth(value) > width - Theme.dp(60)

        width: parent ? parent.width : 0
        height: box.y + box.height

        FontMetrics {
            id: ruler
            font.family: shown.font.family
            font.pixelSize: Theme.sp(Theme.fontTitle)
        }

        Label {
            id: label
            visible: field.name !== ""
            text: field.name
            color: field.active ? Theme.textSecondary : Theme.textMuted
            font.pixelSize: Theme.sp(Theme.fontTiny)
        }

        Rectangle {
            id: box

            y: field.name !== "" ? Math.max(Theme.dp(32), label.height + Theme.dp(4)) : 0
            width: parent.width
            height: field.long ? shown.height + Theme.dp(24) : Math.max(Theme.dp(64), shown.height + Theme.dp(12))
            color: Theme.well
            border.width: Theme.dp(2)
            border.color: field.active ? Theme.text : Theme.hairline

            Label {
                id: shown
                objectName: "fieldValue"
                x: Theme.dp(20)
                anchors.verticalCenter: parent.verticalCenter
                width: field.long ? parent.width - Theme.dp(40) : Math.min(implicitWidth, parent.width - Theme.dp(60))
                height: field.long ? Math.min(implicitHeight, Math.ceil(implicitHeight / Math.max(1, lineCount) * 4)) : implicitHeight
                text: field.long ? field.value + (caret.on ? "▏" : " ") : field.value
                color: field.active ? Theme.text : Theme.textSecondary
                wrapMode: field.long ? Text.Wrap : Text.NoWrap
                elide: field.long ? Text.ElideNone : Text.ElideLeft
                verticalAlignment: Text.AlignBottom
                clip: field.long
                font.pixelSize: Theme.sp(field.long ? Theme.fontSmall : Theme.fontTitle)
            }

            Rectangle {
                x: shown.x + shown.width + Theme.dp(2)
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.dp(2)
                height: Theme.dp(36)
                color: Theme.text
                visible: caret.on && field.active && !field.long
            }
        }
    }

    Column {
        id: fields

        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.max(Theme.dp(40), panel.y - height - Theme.dp(56))
        width: panel.width
        spacing: Theme.dp(16)

        Label {
            width: parent.width
            text: sheet.title
            visible: sheet.title !== ""
            font.pixelSize: Theme.sp(Theme.fontBody)
        }

        Field {
            name: sheet.pair ? sheet.labels[0] : ""
            value: sheet.pair ? (sheet.typing === 0 ? sheet.text : sheet.values[0]) : sheet.masked
            active: !sheet.pair || sheet.typing === 0
        }

        Field {
            visible: sheet.pair
            name: sheet.pair ? sheet.labels[1] : ""
            value: sheet.typing === 1 ? sheet.text : sheet.values[1]
            active: sheet.typing === 1
        }
    }

    Label {
        anchors.right: fields.right
        y: fields.y + fields.height + Theme.dp(10)
        text: sheet.text.length + "/" + sheet.max
        color: Theme.textMuted
        font.pixelSize: Theme.sp(Theme.fontTiny)
    }

    Label {
        id: revealButton
        objectName: "revealButton"
        anchors.left: fields.left
        y: fields.y + fields.height + Theme.dp(10)
        visible: sheet.secret
        text: sheet.revealed ? "Hide Password" : "Show Password"
        color: Theme.textSecondary
        font.pixelSize: Theme.sp(Theme.fontTiny)

        TapHandler {
            onTapped: sheet.reveal()
        }
    }

    KeyPanel {
        id: panel

        anchors.horizontalCenter: parent.horizontalCenter
        y: parent.height - height - Theme.dp(120)
        onTyped: value => sheet.put(value)
        onBackspaced: sheet.backspace()
        onAccepted: sheet.accept()
    }

    Timer {
        id: caret
        property bool on: true
        interval: 560
        running: sheet.open
        repeat: true
        onTriggered: on = !on
    }
}
