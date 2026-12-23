import QtQuick
import "../core"
import "../sound"
import "../ui"
import "../ui/Hints.js" as Hints
import "../ui/Wifi.js" as Wifi

// First-run setup as a dialog over the launcher: one card list per step (found, stores, preferences, done) over a Back / Continue button pair.
FocusScope {
    id: page

    objectName: "onboardingPage"

    Accessible.role: Accessible.Pane
    Accessible.name: "First-run setup"
    Accessible.description: page.form.loading ? "Looking at this machine" : page.form.title + ", step " + (page.form.step + 1) + " of " + page.form.steps.length
    focus: true

    property var args: ({})
    readonly property var form: api.screens.onboarding
    readonly property var login: api.screens.login
    readonly property bool last: !form.loading && form.step >= form.steps.length - 1
    property string source: ""
    // A store's sign-in card is up: the list keeps that store's rows alone, so they fit beside it.
    readonly property bool signing: loginCard.visible

    signal closeRequested
    signal addRequested(string start)
    signal message(string text)

    readonly property string backLabel: form.step > 0 ? "Back" : form.added || form.again ? "Close" : "Skip setup"
    readonly property string nextLabel: form.nextLabel
    readonly property bool picking: form.stepId === "look"
    // A row's detail sits under its label, not in a caption far below the list.
    readonly property var lines: form.rows.map(function (r) {
        return r.detail && r.type !== "info" ? Object.assign({}, r, {
            // The card beside the rows says the same, whole.
            secondary: signing ? "" : r.detail,
            detail: ""
        }) : r;
    })
    readonly property string acceptLabel: nav.activeFocus ? (nav.index === 1 ? nextLabel : backLabel) : picking ? "Use this look" : form.loading ? "" : selectLabel(cards.currentRow)
    readonly property var hints: prompts.open ? prompts.hints : editor.open ? editor.hints : confirm.open ? confirm.hints : Hints.setup(api.keys.mode === "pad", nav.activeFocus, nav.index === 1, acceptLabel, backLabel, nextLabel).map(function (h) {
        return h.glyph === "A" && !nav.activeFocus && !cards.currentRow && !picking ? Object.assign(h, {
            dim: true
        }) : h;
    })

    property bool built: false
    // The old screen lifts once the card holds the focus, so the keys held meanwhile reach it.
    readonly property bool landable: built && form.ready && (activeFocus || !Window.active)
    onLandableChanged: if (landable)
        form.landed()

    Component.onCompleted: {
        form.load();
        Qt.callLater(function () {
            page.built = true;
        });
    }

    function selectLabel(row) {
        if (!row)
            return "Select";
        if (row.type === "action")
            return row.action || "Select";
        return row.type === "bool" ? "Toggle" : row.type === "info" || row.type === "static" ? "" : "Change";
    }

    function activate(index, row) {
        if (row.type === "info" || row.type === "static") {
            Sound.edge();
        } else if (row.key === "link") {
            Sound.enter();
            page.source = row.module;
            form.signIn(row.module);
        } else if (row.key === "code") {
            Sound.panel();
            page.source = row.module;
            editor.prompt(row.prompt, "", function (code) {
                login.submit(code);
            });
        } else if (row.choice === "file" || row.choice === "store") {
            Sound.enter();
            form.finish();
            page.addRequested(row.choice);
        } else if (row.key === "network") {
            joinNetwork(row);
        } else if (row.via !== undefined) {
            form.runImport(index) ? Sound.enter() : Sound.edge();
        } else if (row.type === "bool") {
            form.toggle(index);
            Sound.favourite(!row.value);
        } else {
            Sound.panel();
            editor.edit(row, function (value) {
                form.setValue(index, value);
            });
        }
    }

    // The network this step asked to join: its outcome is told here.
    property string joining: ""

    function joinNetwork(row) {
        var wifi = api.screens.network;
        var step = Wifi.step(wifi, row);
        if (step === "refuse") {
            Sound.edge();
            page.message(Wifi.refusal(row));
        } else if (step === "forget") {
            Sound.edge();
        } else if (step === "password") {
            askPassword(row.ssid);
        } else if (wifi.join(row.ssid, "")) {
            Sound.enter();
            joining = row.ssid;
        } else {
            Sound.edge();
        }
    }

    function askPassword(ssid) {
        Sound.panel();
        prompts.prompt(Wifi.passwordTitle(ssid), "", function (password) {
            if (password === "")
                return;
            page.joining = ssid;
            api.screens.network.join(ssid, password);
        }, "secret");
    }

    Connections {
        target: api.screens.network
        function onJoined(ssid, connectivity) {
            if (ssid !== page.joining)
                return;
            page.joining = "";
            page.message(Wifi.joined(ssid, connectivity));
        }
        function onFailed(ssid, reason, message) {
            if (ssid !== page.joining)
                return;
            page.joining = "";
            // A pairing question on the dialog keeps it: the refusal goes to a notice instead.
            if (reason !== "password" || confirm.open) {
                page.message(reason === "password" ? ssid + " did not take that password" : message);
                return;
            }
            confirm.ask({
                message: ssid + " did not take that password",
                detail: "",
                no: "Cancel",
                yes: "Try Again"
            }, function (yes) {
                if (yes)
                    page.askPassword(ssid);
                else
                    cards.forceActiveFocus();
            });
        }
    }

    function advance() {
        if (form.loading || form.finishing) {
            Sound.edge();
            return;
        }
        Sound.enter();
        form.next();
    }

    // B on the first step asks before the setup is skipped, unless games came in or it runs again: then it only closes.
    function retreat() {
        if (form.step > 0 || form.added || form.again) {
            Sound.cancel();
            form.step > 0 ? form.back() : form.finish();
            return;
        }
        var back = nav.activeFocus ? nav : cards;
        confirm.ask({
            message: "Skip setup?",
            detail: "You can run it again later from Settings, under About.",
            no: "Keep going",
            yes: "Skip setup",
            index: 0
        }, function (yes) {
            page.landWaits && !yes ? page.land() : back.forceActiveFocus();
            if (yes)
                form.finish();
        });
    }

    // A step that came in under the question lands once it is answered.
    property bool landWaits: false

    function settle() {
        if (confirm.open)
            landWaits = true;
        else
            land();
    }

    function land() {
        landWaits = false;
        cards.reset();
        nav.index = 1;
        // Not forced: the machine may be read before the page has loaded, and the keys wait in the shell's hold until it is wired.
        (picking ? looks : form.idle || form.defaultsFit ? nav : cards).focus = true;
    }

    Keys.onPressed: function (event) {
        if (event.isAutoRepeat || editor.open || prompts.open || confirm.open)
            return;
        if (api.keys.isCancel(event)) {
            event.accepted = true;
            retreat();
        } else if (api.keys.isDetails(event)) {
            event.accepted = true;
            advance();
        }
    }

    // A timer, not Qt.callLater: a call queued for a page that closes meanwhile would run on its torn-down rows.
    Timer {
        id: settling

        interval: 0
        onTriggered: page.settle()
    }

    Connections {
        target: page.form
        function onMessage(text) {
            page.message(text);
        }
        function onFinished() {
            page.closeRequested();
        }
        function onStepChanged() {
            settling.restart();
        }
        // Nothing left to do on the step, the last row taken by an import: Continue takes the focus.
        function onIdleChanged() {
            if (page.form.idle && cards.activeFocus) {
                nav.index = 1;
                nav.forceActiveFocus();
            }
        }
    }

    Connections {
        target: page.login
        function onFinished(ok, text) {
            page.message(text);
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Qt.rgba(0.02, 0.02, 0.03, 1)
        opacity: 0.95

        // Keeps the mouse off the tabs beneath.
        HoverHandler {}
        TapHandler {}
    }

    Rectangle {
        id: panel

        readonly property real pad: Theme.dp(48)
        readonly property real gap: Theme.dp(24)
        readonly property real room: hintBar.y - Theme.dp(96)
        readonly property real navRoom: nav.height + gap
        readonly property real cardsRoom: height - pad * 2 - head.height - gap - navRoom
        readonly property real inner: width - pad * 2

        anchors.horizontalCenter: parent.horizontalCenter
        y: (hintBar.y - height) / 2
        width: Math.min(Theme.dp(1100), parent.width - Theme.dp(180))
        height: Math.min(room, Theme.dp(800))
        radius: Theme.dp(28)
        color: "#1b1d24"
        border.width: 1
        border.color: Theme.surfaceBorder

        HoverHandler {}
        TapHandler {}

        Column {
            id: head

            x: panel.pad
            y: panel.pad
            width: parent.width - panel.pad * 2
            spacing: Theme.dp(4)

            Text {
                width: parent.width
                visible: page.form.loading ? !page.form.again : page.form.steps.length > 1
                opacity: page.form.loading ? 0 : 1
                text: (page.form.step + 1) + " / " + page.form.steps.length
                color: Theme.textSecondary
                font.family: Theme.sans
                font.pixelSize: Theme.sp(22)
            }

            Text {
                width: parent.width
                objectName: "setupTitle"
                text: page.form.title
                Accessible.role: Accessible.Heading
                Accessible.name: text
                color: Theme.text
                font.family: Theme.sans
                font.weight: Font.Bold
                font.pixelSize: Theme.sp(36)
                elide: Text.ElideRight
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: Theme.dp(14)
            }

            Text {
                width: parent.width
                visible: text !== ""
                text: page.form.loading ? "Looking at this machine…" : page.form.subtitle
                color: Theme.textSecondary
                font.family: Theme.sans
                font.pixelSize: Theme.sp(24)
                elide: Text.ElideRight
                fontSizeMode: Text.HorizontalFit
                minimumPixelSize: Theme.dp(14)
            }
        }

        SettingsCards {
            id: cards

            objectName: "setupRows"
            visible: !page.form.loading && !page.picking
            x: panel.pad
            y: head.y + head.height + panel.gap
            width: page.signing ? panel.inner * 0.34 : panel.inner
            height: panel.cardsRoom
            focus: true
            columns: 1
            compact: true
            rows: page.lines
            groups: page.signing ? page.form.groups.filter(function (g) {
                return g.rows.some(function (i) {
                    return page.form.rows[i].module === page.source;
                });
            }) : page.form.groups
            dimmed: editor.open || prompts.open || confirm.open

            onActivated: function (index, row) {
                page.activate(index, row);
            }
            onEscapedUp: Sound.edge()
            onEscapedLeft: Sound.edge()
            onEscapedDown: {
                Sound.tick();
                nav.forceActiveFocus();
            }
        }

        LookPicker {
            id: looks

            objectName: "setupLooks"
            visible: page.picking && !page.form.loading
            x: panel.pad
            y: cards.y + (cards.height - height) / 2
            width: parent.width - panel.pad * 2
            looks: page.form.looks
            current: api.theme.current
            unit: Theme.dp(100) / 100
            room: cards.height
            ink: Theme.text
            muted: Theme.textMuted
            accent: Theme.accent
            fontFamily: Theme.sans
            onPicked: function (look) {
                if (look === api.theme.current) {
                    page.advance();
                    return;
                }
                Sound.enter();
                page.form.pickLook(look);
            }
            onEdge: Sound.edge()
            onBelow: {
                Sound.tick();
                nav.forceActiveFocus();
            }
        }

        LoginCard {
            id: loginCard

            x: cards.x + cards.width + panel.gap
            y: cards.y
            width: panel.inner - cards.width - panel.gap
            source: page.form.stepId === "stores" ? page.source : ""
            qrSize: Theme.dp(160)
        }

        FocusScope {
            id: nav

            property int index: 1

            objectName: "setupNav"
            x: panel.pad
            y: panel.height - panel.pad - height
            width: parent.width - panel.pad * 2
            height: buttons.height

            Row {
                id: buttons

                anchors.right: parent.right
                spacing: Theme.dp(24)

                PillButton {
                    ghost: true
                    glyph: "B"
                    label: page.backLabel
                    focused: nav.activeFocus && nav.index === 0
                    dimmed: nav.activeFocus && nav.index !== 0
                    onPicked: nav.pointTo(0)
                }

                PillButton {
                    glyph: api.keys.mode === "pad" ? "X" : nav.activeFocus && nav.index === 1 ? "A" : ""
                    icon: ""
                    label: page.nextLabel
                    visible: page.nextLabel !== ""
                    enabled: !page.form.loading
                    focused: nav.activeFocus && nav.index === 1
                    dimmed: page.form.loading || nav.activeFocus && nav.index !== 1
                    onPicked: nav.pointTo(1)
                }
            }

            function pointTo(i) {
                index = i;
                forceActiveFocus();
            }

            Keys.onLeftPressed: index = Sound.stepped(index, -1, 2)
            Keys.onRightPressed: index = Sound.stepped(index, 1, 2)
            Keys.onUpPressed: {
                if (page.form.loading) {
                    Sound.edge();
                    return;
                }
                Sound.tick();
                (page.picking ? looks : cards).forceActiveFocus();
            }
            Keys.onDownPressed: Sound.edge()
            Keys.onPressed: function (event) {
                if (event.isAutoRepeat)
                    return;
                if (api.keys.isAccept(event)) {
                    event.accepted = true;
                    nav.index === 1 ? page.advance() : page.retreat();
                }
            }
        }

        ValueEditor {
            id: editor

            anchors.fill: parent
            cards: cards
            overhang: 0
            floor: panel.height
            z: 2

            onClosed: cards.forceActiveFocus()
        }
    }

    ConfirmDialog {
        id: confirm
        objectName: "setupConfirm"

        anchors.fill: parent
        z: 4
    }

    HintBar {
        id: hintBar
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        z: 3
        hints: page.hints
    }
}
