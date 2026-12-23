import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit
import "../../kit/Typed.js" as Typed

Modal {
    id: sheet

    property string title: ""
    property string text: ""
    property int max: 64
    // Two fields (`labels` names them) over one panel: `text` is the one at `typing`, `values` keeps both.
    property var labels: []
    property var values: ["", ""]
    property int typing: 0
    readonly property bool pair: labels.length === 2
    // A password (`spec.secret`): dots on the TV until R shows it.
    property bool secret: false
    property bool revealed: false
    readonly property string masked: secret && !revealed ? "•".repeat(text.length) : text
    readonly property alias numeric: panel.numeric
    readonly property alias symbols: panel.symbols
    readonly property alias shift: panel.shift
    readonly property alias zone: panel.zone
    readonly property alias rowIndex: panel.rowIndex
    readonly property alias colIndex: panel.colIndex
    readonly property alias sideIndex: panel.sideIndex

    // Under a pad, Y, B and + wear their badges on Space, ⌫ and Done.
    readonly property var hints: api.keys.mode !== "pad" ? [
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
            glyph: "X",
            label: "Cancel"
        },
        {
            glyph: "A",
            label: "Select"
        }
    ]
    readonly property color ink: Theme.sheetInk
    readonly property color inkIdle: Theme.sheetIdle

    carded: false
    scrimColor: Theme.sheetScrim
    scrimOpacity: 0.97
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

    // { title, labels: [a, b], first, second }: OK on the first field moves to the second, on the second gives `done([first, second])`.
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

    // The first of a pair names the entry: it cannot be left empty.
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

    // The panel plays the key; put() only refuses past `max`.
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
        if (api.keys.isPageUp(event) || api.keys.isPageDown(event))
            longText.scroll(api.keys.isPageUp(event) ? -1 : 1);
        else if (api.keys.isAccept(event))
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

    Item {
        id: field

        x: Theme.dp(124)
        y: Theme.dp(60)
        width: parent.width - x * 2
        // The lines of the field grow with the text, so a big value keeps clear of its rule.
        readonly property real g: Math.max(1, sheet.pair ? Math.min(Theme.textScale, (sheet.height - panel.height - y) / Theme.dp(350)) : Theme.textScale)
        height: Theme.dp(290) * g + drop
        // Two lines hold between the title and the rule; for more, the rule goes down, as far as the keys leave room for the count.
        readonly property real room: sheet.height - panel.height - y - valueText.y - Theme.dp(150) * g
        readonly property real drop: sheet.pair ? 0 : Math.max(0, longText.shownLines - 2) * longText.line
        readonly property real lineY: valueText.y + drop

        Label {
            y: Theme.dp(10)
            text: sheet.title
            color: sheet.ink
            font.pixelSize: Theme.sp(40)
        }

        // The pair's second field takes the line the count sat on; the count moves under it.
        Label {
            id: firstName
            x: Theme.dp(8)
            y: valueText.y + Theme.dp(78) * field.g
            visible: sheet.pair
            text: sheet.pair ? sheet.labels[0] : ""
            color: sheet.typing === 0 ? sheet.ink : sheet.inkIdle
            font.pixelSize: Theme.dp(Theme.fontTiny) * field.g
            font.letterSpacing: Theme.dp(2)
        }

        Label {
            id: valueText
            x: Theme.dp(8)
            y: sheet.pair ? Theme.dp(90) * field.g : Theme.dp(185) * field.g
            width: parent.width - Theme.dp(140)
            visible: sheet.pair
            text: sheet.typing === 0 ? sheet.text : sheet.values[0]
            color: sheet.typing === 0 ? sheet.ink : sheet.inkIdle
            elide: Text.ElideLeft
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: Theme.dp(14)
            font.pixelSize: sheet.pair ? Theme.dp(48) * field.g : Theme.sp(48)
            font.letterSpacing: Theme.dp(1)
        }

        Kit.LongText {
            id: longText
            objectName: "longText"
            x: valueText.x
            y: field.lineY + line - height
            width: sheet.secret ? valueText.width : parent.width - x - Theme.dp(24)
            visible: !sheet.pair
            text: sheet.pair ? "" : sheet.masked
            lines: 2 + Math.max(0, Math.floor(field.room / line))
            color: sheet.ink
            font: valueText.font
            caretColor: Theme.ringDeep
            caretWidth: Theme.dp(4)
            caretOn: caret.on
        }

        // A thumb as thin as the caret, on the last line, reads as the caret gone to the far right.
        Scrollbar {
            objectName: "fieldScrollbar"
            anchors.right: parent.right
            anchors.top: longText.top
            anchors.bottom: longText.bottom
            width: Theme.dp(10)
            color: sheet.inkIdle
            track: Qt.alpha(sheet.ink, 0.18)
            visible: longText.visible && needed
            flickable: longText
        }

        Rectangle {
            x: valueText.x + Math.min(valueText.implicitWidth, valueText.width)
            y: valueText.y + Theme.dp(4)
            width: Theme.dp(4)
            height: Theme.dp(54) * field.g
            color: Theme.ringDeep
            visible: caret.on && sheet.pair && sheet.typing === 0
        }

        Rectangle {
            y: field.lineY + Theme.dp(72) * field.g
            width: parent.width
            height: Theme.dp(3)
            color: !sheet.pair || sheet.typing === 0 ? sheet.ink : sheet.inkIdle
        }

        Label {
            id: secondName
            x: Theme.dp(8)
            y: secondText.y + Theme.dp(78) * field.g
            visible: sheet.pair
            text: sheet.pair ? sheet.labels[1] : ""
            color: sheet.typing === 1 ? sheet.ink : sheet.inkIdle
            font.pixelSize: Theme.dp(Theme.fontTiny) * field.g
            font.letterSpacing: Theme.dp(2)
        }

        Label {
            id: secondText
            x: Theme.dp(8)
            y: Theme.dp(210) * field.g
            width: parent.width - Theme.dp(140)
            visible: sheet.pair
            text: sheet.typing === 1 ? sheet.text : sheet.values[1]
            color: sheet.typing === 1 ? sheet.ink : sheet.inkIdle
            elide: Text.ElideLeft
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: Theme.dp(14)
            font.pixelSize: sheet.pair ? Theme.dp(48) * field.g : Theme.sp(48)
            font.letterSpacing: Theme.dp(1)
        }

        Rectangle {
            x: secondText.x + Math.min(secondText.implicitWidth, secondText.width)
            y: secondText.y + Theme.dp(4)
            width: Theme.dp(4)
            height: Theme.dp(54) * field.g
            color: Theme.ringDeep
            visible: caret.on && sheet.pair && sheet.typing === 1
        }

        Rectangle {
            y: secondText.y + Theme.dp(72) * field.g
            width: parent.width
            height: Theme.dp(3)
            visible: sheet.pair
            color: sheet.typing === 1 ? sheet.ink : sheet.inkIdle
        }

        Label {
            anchors.right: parent.right
            // Larger text grows the field down over the keys: the count moves up to the title's line.
            y: field.g > 1 && !sheet.pair ? Theme.dp(10) : (sheet.pair ? secondText.y : field.lineY) + Theme.dp(84) * field.g
            text: sheet.text.length + "/" + sheet.max
            color: sheet.ink
            font.pixelSize: sheet.pair ? Theme.dp(30) * field.g : Theme.sp(30)
        }

        Row {
            id: revealButton
            objectName: "revealButton"
            anchors.right: parent.right
            y: field.lineY + Theme.dp(10)
            visible: sheet.secret
            spacing: Theme.dp(10)

            HintGlyph {
                anchors.verticalCenter: parent.verticalCenter
                glyph: api.keys.mode === "pad" ? "RB" : "Start"
                fill: api.keys.mode === "pad" ? Theme.glyphFill : sheet.ink
            }

            Label {
                anchors.verticalCenter: parent.verticalCenter
                text: sheet.revealed ? "Hide" : "Show"
                color: sheet.ink
                font.pixelSize: Theme.sp(30)
            }

            TapHandler {
                onTapped: sheet.reveal()
            }
        }
    }

    Timer {
        id: caret
        property bool on: true
        interval: 560
        running: sheet.open
        repeat: true
        onTriggered: on = !on
    }

    KeyPanel {
        id: panel

        anchors.left: parent.left
        anchors.right: parent.right
        y: sheet.open ? parent.height - height : parent.height
        doneLabel: sheet.pair && sheet.typing === 0 ? "Next" : "Done"

        Behavior on y {
            Ease {}
        }

        // The panel types blindly; the sheet's own put() holds the line at `max`.
        onTyped: function (value) {
            sheet.put(value);
        }
        onBackspaced: sheet.backspace()
        onAccepted: sheet.accept()
        onEscapedUp: Sound.play("edge")
    }
}
