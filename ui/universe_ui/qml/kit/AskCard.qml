import QtQuick
import "Typed.js" as Typed

// The assistant over a game: a bubble at the bottom that turns into a panel at the side, one card moving from the one to the other.
// The look's AskSkin gives its colours, type, sounds and keyboard; `api.ask` everything said.
FocusScope {
    id: root
    objectName: "ask"

    required property var skin
    required property real unit
    readonly property var ask: api.ask
    readonly property bool open: ask.mode !== "" && (ask.active || !api.home.open)
    readonly property bool active: open && ask.active
    readonly property bool byKeyboard: api.keys.mode === "keyboard"

    // What was last said stays drawn while the card leaves.
    property string mode: "bubble"
    property string phase: "idle"
    property string question: ""
    property string answer: ""
    property string draft: ""
    property var turns: []
    property bool taken: false
    property string message: ""
    property string note: ""
    property string offer: ""

    readonly property real text: unit * api.theme.textScale
    readonly property bool talks: phase === "listening" || phase === "reading"
    readonly property bool answers: (phase === "answering" || phase === "answered") && answer !== ""
    readonly property bool waits: phase === "turning" || phase === "thinking" || (phase === "answering" && !answers)
    // The words are in: what comes next is the assistant's.
    readonly property bool works: waits || phase === "reading"

    function sync() {
        if (ask.mode === "")
            return;
        mode = ask.mode;
        phase = ask.phase;
        question = ask.question;
        answer = ask.answer;
        turns = ask.turns;
        taken = ask.active;
        message = ask.message;
        note = ask.note;
        offer = ask.offer;
    }

    Component.onCompleted: sync()

    onPhaseChanged: {
        if (phase !== "answering")
            keep();
        if (talks || waits) {
            follows = true;
            Qt.callLater(root.toEnd);
        }
        if (!open)
            return;
        if (phase === "listening")
            skin.sound("listen");
        else if (phase === "thinking")
            skin.sound("sent");
        else if (phase === "error")
            skin.sound("edge");
    }
    onActiveChanged: {
        draft = "";
        if (active) {
            forceActiveFocus();
            skin.sound("open");
        } else if (keys.item)
            keys.item.close();
        Qt.callLater(root.toEnd);
    }

    Connections {
        target: root.ask
        function onChanged() {
            root.sync();
        }
        function onTextChanged() {
            root.sync();
        }
        function onTurnsChanged() {
            root.sync();
            Qt.callLater(root.toEnd);
        }
        function onTypeRequested() {
            root.type();
        }
    }

    onTakenChanged: if (!taken)
        keep()
    onModeChanged: if (mode !== "panel")
        kept = 0
    onStillChanged: if (still && ask.mode === "")
        kept = 0

    function keep() {
        if (mode === "panel" && grow > 0)
            kept = Math.max(kept, ph);
    }

    // The page follows the question of the moment until the player scrolls.
    property bool follows: true

    function toEnd() {
        // While the player speaks, what they answer to stays under their eyes.
        if (!follows || (talks && holds))
            return;
        var to = Math.max(0, Math.min(now.y, page.contentHeight - page.height));
        if (Math.abs(to - (glide.running ? glide.to : page.contentY)) < 1)
            return;
        glide.stop();
        if (grow < 1) {
            page.contentY = to;
            return;
        }
        glide.far = holds;
        glide.from = page.contentY;
        glide.to = to;
        glide.start();
    }

    function scroll(way) {
        var to = Math.max(0, Math.min(page.contentHeight - page.height, (glide.running ? glide.to : page.contentY) + way * page.height * 0.4));
        if (Math.abs(to - page.contentY) < 1) {
            skin.sound("edge");
            return;
        }
        follows = false;
        glide.stop();
        glide.far = false;
        glide.from = page.contentY;
        glide.to = to;
        glide.start();
    }

    onDraftChanged: if (draft !== "")
        ask.typing()

    function type() {
        if (byKeyboard || !active || busy)
            return;
        ask.typing();
        keys.active = true;
        keys.item.ask("Ask about the game", function (value) {
            root.forceActiveFocus();
            if (value)
                root.ask.askText(value);
        });
    }

    readonly property bool busy: phase === "thinking" || phase === "answering"

    function accept() {
        if (draft.trim() !== "") {
            ask.askText(draft);
            draft = "";
        } else if (phase === "error" && offerLabel !== "") {
            skin.sound("ok");
            ask.act();
        } else if (phase === "answered") {
            skin.sound("ok");
            ask.more();
        } else {
            skin.sound("edge");
        }
    }

    Keys.onPressed: function (event) {
        if (!root.active)
            return;
        event.accepted = true;
        var typed = root.byKeyboard ? Typed.by(event, api.keys.mode, "") : "";
        if (typed === "held")
            return;
        if (typed === "back" && root.draft !== "")
            root.draft = root.draft.slice(0, -1);
        else if (typed === "put" && !(root.draft === "" && Typed.text === " "))
            root.draft += root.busy ? "" : Typed.text;
        else if (event.key === Qt.Key_Up || api.keys.isPageUp(event))
            root.scroll(-1);
        else if (event.key === Qt.Key_Down || api.keys.isPageDown(event))
            root.scroll(1);
        else if (event.isAutoRepeat)
            return;
        else if (api.keys.isAccept(event))
            root.accept();
        else if (api.keys.isCancel(event)) {
            root.skin.sound("back");
            root.ask.back();
        } else if (api.keys.isFilters(event) && !root.busy)
            root.ask.hold();
        else if (api.keys.isDetails(event)) {
            if (root.busy)
                root.ask.cancel();
            else
                root.type();
        }
    }
    Keys.onReleased: function (event) {
        if (event.isAutoRepeat || !api.keys.isFilters(event) || root.byKeyboard)
            return;
        event.accepted = true;
        root.ask.letGo();
    }

    component Said: Text {
        property bool strong: false
        property real size: 26

        color: root.skin.text
        font.family: root.skin.face(text, strong)
        font.weight: strong ? root.skin.boldWeight : root.skin.weight
        font.pixelSize: Math.round(size * root.text)
        textFormat: Text.PlainText
    }

    component Hint: Row {
        id: hint
        objectName: "askHint"

        property string glyph: ""
        property string label: ""
        property string act: ""
        property bool held: false

        signal tapped

        spacing: 10 * root.unit
        visible: label !== ""

        HintGlyph {
            anchors.verticalCenter: parent.verticalCenter
            visible: hint.glyph !== ""
            glyph: hint.glyph
            unit: 34 * root.text
            fill: root.skin.text
            ink: root.skin.ink
            face.family: root.skin.face("A", true)
            face.weight: root.skin.boldWeight
        }
        Said {
            anchors.verticalCenter: parent.verticalCenter
            text: hint.label
            size: 24
            color: root.skin.second

            Touch {
                enabled: !hint.held
                direct: true
                action: hint.act
                onPicked: hint.tapped()
            }
            TapHandler {
                enabled: hint.held
                gesturePolicy: TapHandler.WithinBounds
                onPressedChanged: pressed ? root.ask.hold() : root.ask.letGo()
            }
        }
    }

    // What is being done while the player waits: the line changes under a short fade, never a jump.
    component Doing: Item {
        id: doing

        property string line: ""
        property real size: 28

        implicitWidth: words.implicitWidth
        implicitHeight: words.implicitHeight
        onLineChanged: {
            if (line === "")
                return;
            if (words.text === "" || !visible)
                words.text = line;
            else {
                opens.duration = line.length > words.text.length ? 130 : 0;
                swap.restart();
            }
        }
        onVisibleChanged: {
            swap.stop();
            words.opacity = 1;
            words.text = visible ? line : "";
        }

        Said {
            id: words
            objectName: "askDoingWords"

            width: parent.width
            size: doing.size
            color: root.skin.second
            elide: Text.ElideRight
        }

        SequentialAnimation {
            id: swap

            NumberAnimation {
                target: words
                property: "opacity"
                to: 0
                duration: 90
            }
            ScriptAction {
                script: words.text = doing.line
            }
            // The card widens for the new line first.
            PauseAnimation {
                id: opens
            }
            NumberAnimation {
                target: words
                property: "opacity"
                to: 1
                duration: 160
            }
        }
    }

    component Failure: Column {
        id: failure

        property real size: 30

        readonly property real wide: Math.max(told.implicitWidth, noted.implicitWidth)
        spacing: 6 * root.unit

        Said {
            id: told
            width: parent.width
            text: root.message
            size: failure.size
            strong: true
            wrapMode: Text.Wrap
        }
        Said {
            id: noted
            width: parent.width
            visible: text !== ""
            text: root.note
            size: failure.size * 0.8
            color: root.skin.second
            wrapMode: Text.Wrap
        }
        Rectangle {
            width: parent.width
            height: 8 * root.unit
            radius: height / 2
            visible: root.ask.installing
            color: root.skin.surface

            Rectangle {
                width: Math.max(parent.height, parent.width * root.ask.installShare)
                height: parent.height
                radius: parent.radius
                color: root.skin.accent
            }
        }
    }

    readonly property bool cites: phase === "answered" && ask.sources.length > 0

    // What the answer went without.
    component Unseen: Said {
        visible: root.phase === "answered" && text !== ""
        text: root.note
        size: 24
        color: root.skin.second
        wrapMode: Text.Wrap
    }

    component Sources: Flow {
        id: sources

        property real size: 24

        spacing: 18 * root.unit
        visible: root.cites

        Repeater {
            model: sources.visible ? root.ask.sources.filter((s, i, all) => s.domain !== "" && all.findIndex(o => o.domain === s.domain) === i).slice(0, 3) : []

            Said {
                required property var modelData

                text: modelData.domain
                size: sources.size
                color: root.skin.second
            }
        }
    }

    readonly property string offerLabel: ({
            turn_on: "Turn on",
            download: "Download",
            redownload: "Try again",
            settings: "Open Settings",
            choose: "Choose one",
            type: active && byKeyboard ? "" : "Type instead",
            retry: "Try again"
        })[offer] || ""

    // ---- The card ----

    readonly property real scaled: 0.5 + 0.5 * api.theme.textScale
    readonly property real widest: Math.min(1040 * unit * scaled, width - 2 * edge)
    // As wide as what it says; an answer takes the whole width at once, so its lines never wrap anew.
    readonly property real bubbleW: answers || ask.installing ? widest : Math.min(widest, 2 * bubble.x + Math.ceil(said()))
    readonly property real panelW: Math.min(616 * unit * scaled, width - 2 * edge)
    readonly property real edge: 48 * unit
    readonly property real bubbleH: Math.max(bubble.height, answers ? asking.height + bubble.spacing + wave.tall : 0) + 2 * bubble.pad
    // The height a panel has reached, held until it closes.
    property real kept: 0
    readonly property bool holds: kept > 0 && !taken
    // Empty, it takes only the room its line needs.
    readonly property real panelH: taken && (question !== "" || turns.length > 0) ? height - 2 * edge : Math.min(height - 2 * edge, Math.max(kept, panel.wanted))

    function said() {
        if (talks)
            return doingRow.implicitWidth;
        if (waits)
            return Math.max(doingRow.implicitWidth, asking.implicitWidth);
        if (phase === "error")
            return Math.max(asking.implicitWidth, failed.wide, bubbleHint.implicitWidth);
        return Math.max(holdRow.implicitWidth, arrived.visible ? arrived.implicitWidth : 0);
    }

    // How much of a line that wide shows while the bubble widens for it: none until its end clears the edge.
    function room(wide) {
        return Math.max(0, 1 - Math.max(0, Math.min(widest, 2 * bubble.x + Math.ceil(wide)) - bw) / bubble.x);
    }

    property real grow: mode === "panel" ? 1 : 0
    property real bw: bubbleW
    property real bh: bubbleH
    property real ph: panelH
    // How far down the words may show: past the card's own edge, so a new line comes once there is room for it.
    property real told: bubbleH
    // Written before it is shown, the card opens at its size: only what changes on screen moves.
    readonly property bool still: card.opacity < 0.05

    Behavior on grow {
        enabled: !root.still
        NumberAnimation {
            duration: 440
            easing.type: Easing.BezierSpline
            easing.bezierCurve: [0.4, 0, 0.1, 1, 1, 1]
        }
    }
    Behavior on bw {
        enabled: !root.still
        NumberAnimation {
            duration: 200
            easing.type: Easing.OutCubic
        }
    }
    Behavior on bh {
        enabled: !root.still
        NumberAnimation {
            duration: root.waits ? 220 : 120
            easing.type: Easing.OutCubic
        }
    }
    Behavior on told {
        enabled: !root.still
        NumberAnimation {
            duration: 260
            easing.type: Easing.InOutQuad
        }
    }
    Behavior on ph {
        enabled: !root.still
        NumberAnimation {
            duration: root.panelH < root.ph ? 360 : 260
            easing.type: root.panelH < root.ph ? Easing.InOutQuad : Easing.OutCubic
        }
    }

    // Along the bottom first, then up the side: the middle of the game stays clear.
    readonly property real across: 1 - (1 - grow) * (1 - grow)
    readonly property real up: grow * grow

    // The room the card takes from the bottom and from the right, for what else is drawn over the game.
    readonly property real fromBottom: (1 - across) * (edge + bh) * card.opacity
    readonly property real fromRight: across * (edge + panelW) * card.opacity

    function between(a, b, how) {
        return a + (b - a) * how;
    }

    Rectangle {
        id: card
        objectName: "askCard"

        readonly property real rests: Math.round(root.mode === "panel" ? root.panelH : root.bubbleH)
        readonly property real rise: root.open ? 0 : root.unit * 28

        width: Math.round(root.between(root.bw, root.panelW, root.across))
        height: Math.round(root.between(root.bh, root.ph, root.up))
        x: Math.round(root.between((root.width - root.bw) / 2, root.width - root.edge - root.panelW, root.across))
        y: Math.round(root.between(root.height - root.edge - root.bh, root.edge, root.up) + slide)
        radius: root.skin.radius * root.unit
        color: root.skin.ground
        border.width: 1
        border.color: root.skin.edge
        clip: true
        visible: opacity > 0.01
        opacity: root.open ? 1 : 0

        property real slide: rise

        Behavior on opacity {
            NumberAnimation {
                duration: root.open ? 240 : 160
                easing.type: Easing.OutCubic
            }
        }
        Behavior on slide {
            NumberAnimation {
                duration: root.open ? 340 : 160
                easing.type: Easing.OutCubic
            }
        }

        Block {
            enabled: root.active
        }

        // The bubble
        Column {
            id: bubble

            readonly property real pad: 26 * root.unit

            x: 34 * root.unit
            // What is being done holds still at the bottom while the card opens above it for the question.
            y: pad - (root.waits ? root.bubbleH - root.bh : 0)
            width: root.widest - 2 * x
            spacing: 14 * root.unit
            opacity: Math.max(0, 1 - root.grow * 3.5)
            visible: opacity > 0.01

            Said {
                id: asking
                width: parent.width
                visible: text !== "" && !root.talks
                text: root.question
                size: 26
                color: root.skin.second
                maximumLineCount: 2
                wrapMode: Text.Wrap
                elide: Text.ElideRight
                onVisibleChanged: if (visible)
                    heard.restart()

                NumberAnimation on opacity {
                    id: heard
                    running: false
                    from: 0
                    to: 1
                    duration: 260
                    easing.type: Easing.InQuad
                }
            }

            Row {
                id: doingRow
                visible: root.talks || root.waits
                spacing: 20 * root.unit

                AskWave {
                    id: wave
                    objectName: "askWave"
                    anchors.verticalCenter: parent.verticalCenter
                    ink: root.works ? root.skin.accent : root.skin.text
                    tall: 48 * root.unit
                    level: root.ask.level
                    hearing: root.phase === "listening"
                    working: root.works
                }
                Doing {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth, bubble.width - wave.width - parent.spacing)
                    line: root.works ? root.ask.status : root.phase === "listening" ? "Listening" : ""
                    size: 30
                }
            }

            AskAnswer {
                id: short
                objectName: "askShort"
                width: parent.width
                visible: root.answers
                skin: root.skin
                size: Math.round(30 * root.text)
                coming: root.phase === "answering"

                // Grown into the panel, it fades with the words it had.
                Binding {
                    short.text: root.answers ? root.answer : ""
                    when: root.mode === "bubble"
                    restoreMode: Binding.RestoreNone
                }
            }

            Unseen {
                width: parent.width
            }

            Failure {
                id: failed
                width: parent.width
                visible: root.phase === "error"
                opacity: root.room(wide)
            }

            Said {
                id: arrived
                visible: root.phase === "ready"
                opacity: root.room(implicitWidth)
                text: "The voice model is ready."
                size: 30
                strong: true
            }
            Row {
                id: holdRow
                visible: root.phase === "hint" || root.phase === "ready"
                opacity: root.room(implicitWidth)
                spacing: 14 * root.unit

                HintGlyph {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.ask.slot !== ""
                    glyph: root.ask.slot
                    unit: 40 * root.text
                    fill: root.skin.text
                    ink: root.skin.ink
                }
                Said {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(implicitWidth, bubble.width - 60 * root.text)
                    text: "Hold it, ask about the game, let go"
                    size: 30
                    elide: Text.ElideRight
                }
            }

            Item {
                width: root.answers ? parent.width : bubbleHint.width
                height: Math.max(left.height, bubbleHint.height)
                visible: root.cites || bubbleHint.label !== ""

                Sources {
                    id: left
                    anchors.left: parent.left
                    anchors.right: bubbleHint.visible ? bubbleHint.left : parent.right
                    anchors.rightMargin: 20 * root.unit
                    anchors.verticalCenter: parent.verticalCenter
                }
                Hint {
                    id: bubbleHint
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    glyph: root.ask.key
                    label: root.phase === "answered" ? "More" : root.phase === "error" && !root.ask.installing ? root.offerLabel : ""
                    onTapped: root.phase === "error" ? root.ask.act() : root.ask.more()
                }
            }
        }

        // A new line waits out of sight until the card has opened for it.
        Cover {
            objectName: "askCover"
            x: bubble.x
            fade: 14 * root.unit
            // Under the lines already there, which never dim.
            from: root.told - bubble.pad + fade
            width: root.bw - 2 * x
            visible: bubble.visible && !root.waits && root.grow === 0 && root.told < root.bubbleH
            past: root.bubbleH - root.told
        }

        // The panel
        Item {
            id: panel

            readonly property real pad: 30 * root.unit
            readonly property real wanted: head.height + page.anchors.topMargin + now.height + foot.height + foot.anchors.topMargin + 2 * pad

            x: pad
            y: pad
            width: root.panelW - 2 * pad
            height: root.ph - 2 * pad
            opacity: Math.max(0, (root.grow - 0.22) / 0.4)
            // Laid out before it shows, so its page is already at the question.
            visible: root.grow > 0

            Item {
                id: head

                width: parent.width
                height: title.height

                Said {
                    id: title
                    text: "Ask"
                    size: 24
                    strong: true
                }
                Said {
                    anchors.right: parent.right
                    anchors.baseline: title.baseline
                    visible: root.active && api.home.paused
                    text: "Game paused"
                    size: 24
                }
            }

            Flickable {
                id: page
                objectName: "askPage"

                // Where the player was reading as they started to speak.
                property real read: 0

                anchors.top: head.bottom
                anchors.topMargin: 20 * root.unit
                anchors.bottom: foot.top
                anchors.bottomMargin: foot.height > 0 ? 18 * root.unit : 0
                width: parent.width
                // The first time it grows, the panel keeps the question at its top whatever the answer has reached.
                contentHeight: root.holds && root.talks ? Math.max(body.height, read + height) : root.taken || root.holds ? body.height : Math.max(body.height, now.y + height)
                onContentHeightChanged: Qt.callLater(root.toEnd)
                onHeightChanged: Qt.callLater(root.toEnd)
                onContentYChanged: if (!root.talks)
                    read = contentY
                onMovementStarted: root.follows = false
                clip: true
                interactive: root.active
                boundsBehavior: Flickable.StopAtBounds

                NumberAnimation {
                    id: glide

                    property bool far: false

                    target: page
                    property: "contentY"
                    duration: far ? 560 : 220
                    easing.type: far ? Easing.InOutQuad : Easing.OutCubic
                }

                Column {
                    id: body

                    width: page.width - 14 * root.unit
                    spacing: 26 * root.unit

                    Repeater {
                        id: earlier
                        model: root.turns

                        Column {
                            required property var modelData
                            readonly property Item reply: replied

                            width: body.width
                            spacing: 16 * root.unit

                            Asked {
                                line: modelData.question
                            }
                            AskAnswer {
                                id: replied
                                width: parent.width
                                skin: root.skin
                                size: Math.round(26 * root.text)
                                text: modelData.answer
                            }
                        }
                    }

                    Column {
                        id: now
                        objectName: "askNow"

                        onYChanged: Qt.callLater(root.toEnd)
                        width: body.width
                        spacing: 16 * root.unit
                        // A font's letters may hang below its line, where the page would cut them.
                        bottomPadding: 10 * root.unit

                        Asked {
                            line: root.question
                        }
                        Row {
                            visible: root.waits
                            spacing: 18 * root.unit

                            AskWave {
                                id: panelWave
                                anchors.verticalCenter: parent.verticalCenter
                                ink: root.skin.accent
                                tall: 40 * root.unit
                                working: root.waits
                            }
                            Doing {
                                anchors.verticalCenter: parent.verticalCenter
                                width: now.width - panelWave.width - parent.spacing
                                line: root.waits ? root.ask.status : ""
                                size: 26
                            }
                        }
                        AskAnswer {
                            id: whole
                            objectName: "askAnswer"
                            width: parent.width
                            visible: root.answers
                            skin: root.skin
                            size: Math.round(26 * root.text)
                            coming: root.phase === "answering"
                            text: root.mode === "panel" && root.answers ? root.answer : ""
                        }
                        Unseen {
                            width: parent.width
                        }
                        Sources {
                            width: parent.width
                        }
                        Failure {
                            width: parent.width
                            visible: root.phase === "error"
                            size: 28
                        }
                        Said {
                            width: parent.width
                            visible: root.phase === "ready"
                            text: arrived.text
                            size: 28
                            strong: true
                            wrapMode: Text.Wrap
                        }
                        Said {
                            width: parent.width
                            visible: root.phase === "ready" || (root.phase === "idle" && root.turns.length === 0)
                            text: "Ask where to go, what an item does, how to beat this boss."
                            size: 28
                            color: root.skin.second
                            wrapMode: Text.Wrap
                        }
                    }
                }
            }

            Veil {
                anchors.top: page.top
                // Nothing is hidden by the question it opens on.
                past: page.contentY < now.y - 2 * root.unit ? page.contentY : page.contentY - now.y
            }
            Veil {
                anchors.bottom: page.bottom
                rotation: 180
                visible: !ends.visible
                // The page's own height, reached or still to come: a last line that will fit never dims.
                past: body.height - page.height - (root.taken ? 0 : root.panelH - root.ph) - page.contentY
            }
            // Read without a pad's scroll, it stops on a whole line or row.
            Rectangle {
                id: ends
                objectName: "askEnds"

                // While the player speaks, the answer on show is the last turn's.
                readonly property Item turn: root.answers ? now : root.talks && root.holds && earlier.count > 0 ? earlier.itemAt(earlier.count - 1) : null
                readonly property Item cut: !turn ? null : turn === now ? whole : turn.reply
                readonly property real starts: cut ? turn.y + cut.y - page.contentY : 0

                visible: !root.taken && root.grow === 1 && cut !== null && starts + cut.height > page.height + 1 && page.contentY >= turn.y - 1
                y: page.y + starts + (visible && cut ? cut.wholeTo(page.height - starts) : 0)
                width: page.width
                height: page.y + page.height - y
                color: root.skin.ground
            }

            Scrollbar {
                anchors.right: parent.right
                anchors.top: page.top
                anchors.bottom: page.bottom
                width: 5 * root.unit
                flickable: page
                color: root.skin.muted
                shortest: 40 * root.unit
                slideMs: 0
                opacity: root.taken ? 1 : 0
            }

            Column {
                id: foot

                readonly property bool invites: !root.taken && !root.talks && (root.answers || root.waits || (root.phase === "error" && root.offerLabel !== ""))
                readonly property bool shows: root.taken || root.talks || invites

                anchors.bottom: parent.bottom
                anchors.topMargin: 18 * root.unit
                width: parent.width
                spacing: 18 * root.unit
                height: shows ? implicitHeight : 0

                Rectangle {
                    id: field
                    objectName: "askField"

                    width: parent.width
                    height: Math.max(72 * root.text, typed.visible ? typed.height + 36 * root.unit : 0)
                    radius: root.skin.innerRadius * root.unit
                    color: root.skin.surface
                    visible: root.talks || (root.taken && !root.busy)

                    Said {
                        id: typed
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.margins: 20 * root.unit
                        anchors.verticalCenter: parent.verticalCenter
                        visible: root.byKeyboard && !root.talks
                        text: root.draft === "" ? "Type a question" : root.draft + "▏"
                        color: root.draft === "" ? root.skin.muted : root.skin.text
                        size: 26
                        wrapMode: Text.Wrap
                    }
                    Row {
                        anchors.left: parent.left
                        anchors.leftMargin: 20 * root.unit
                        anchors.verticalCenter: parent.verticalCenter
                        visible: root.talks
                        spacing: 18 * root.unit

                        AskWave {
                            anchors.verticalCenter: parent.verticalCenter
                            ink: root.works ? root.skin.accent : root.skin.text
                            tall: 44 * root.unit
                            level: root.ask.level
                            hearing: root.phase === "listening"
                            working: root.works
                        }
                        Said {
                            objectName: "askListening"
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.phase === "reading" ? root.ask.status : "Listening"
                            size: 26
                        }
                    }
                    Flow {
                        id: ways
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.margins: 20 * root.unit
                        anchors.verticalCenter: parent.verticalCenter
                        visible: !root.byKeyboard && !root.talks
                        spacing: 28 * root.unit

                        Hint {
                            glyph: "Y"
                            label: "Hold to talk"
                            held: true
                        }
                        Hint {
                            glyph: "X"
                            label: "Type"
                            act: "Details"
                        }
                    }
                }

                Flow {
                    width: parent.width
                    spacing: 28 * root.unit
                    visible: root.taken

                    Hint {
                        glyph: "A"
                        act: "Accept"
                        label: root.draft !== "" ? "Ask" : root.phase === "answered" ? "Tell me more" : root.phase === "error" && !root.ask.installing ? root.offerLabel : ""
                    }
                    Hint {
                        glyph: "X"
                        act: "Details"
                        label: root.busy ? "Stop" : ""
                    }
                    Hint {
                        glyph: "B"
                        act: "Cancel"
                        label: "Back to the game"
                    }
                }

                Hint {
                    id: passive
                    onTapped: root.phase === "error" ? root.ask.act() : root.ask.openPanel()
                    visible: foot.invites
                    glyph: root.ask.key
                    label: root.answers || root.waits ? (body.height - page.height - page.contentY > 1 ? "Read on" : "Reply") : root.phase === "error" ? root.offerLabel : ""
                }
            }
        }

        // While the card is still shorter than the panel, its lines fade at the edge as they do in the page.
        Cover {
            x: panel.pad
            from: card.height - 1 - panel.pad
            width: panel.width
            visible: panel.opacity > 0.01 && root.grow < 1 && card.height < root.ph
            past: root.ph - card.height
        }
    }

    // Hides what the card has no room for yet: a fade down to `from`, then its ground to the bottom edge.
    component Cover: Item {
        id: cover

        required property real from
        required property real past
        property real fade: 44 * root.unit

        y: from - fade
        height: Math.max(fade, card.height - 1 - y)

        Rectangle {
            width: parent.width
            height: cover.fade
            opacity: Math.max(0, Math.min(1, cover.past / height))
            gradient: Gradient {
                GradientStop {
                    position: 0
                    color: Qt.alpha(root.skin.ground, 0)
                }
                GradientStop {
                    position: 1
                    color: root.skin.ground
                }
            }
        }
        Rectangle {
            y: cover.fade
            width: parent.width
            height: parent.height - y
            color: root.skin.ground
        }
    }

    // Where the text goes on out of sight, instead of a line cut in half.
    component Veil: Rectangle {
        required property real past

        width: page.width - 14 * root.unit
        height: 44 * root.unit
        opacity: Math.max(0, Math.min(1, past / height))
        gradient: Gradient {
            GradientStop {
                position: 0.3
                color: root.skin.ground
            }
            GradientStop {
                position: 1
                color: Qt.alpha(root.skin.ground, 0)
            }
        }
    }

    component Asked: Item {
        id: asked

        property string line: ""

        width: parent ? parent.width : 0
        height: pill.height
        visible: line !== ""

        Rectangle {
            id: pill

            anchors.right: parent.right
            width: Math.min(asked.width * 0.88, said.implicitWidth + 40 * root.unit)
            height: said.height + 26 * root.unit
            radius: root.skin.innerRadius * root.unit
            color: root.skin.surface

            Said {
                id: said
                anchors.centerIn: parent
                width: Math.min(implicitWidth, asked.width * 0.88 - 40 * root.unit)
                text: asked.line
                size: 24
                lineHeight: lineCount > 1 ? root.skin.leading : 1
                wrapMode: Text.Wrap
            }
        }
    }

    Loader {
        id: keys
        objectName: "askKeyboard"

        anchors.fill: parent
        active: false
        sourceComponent: root.skin.keyboard
    }
}
