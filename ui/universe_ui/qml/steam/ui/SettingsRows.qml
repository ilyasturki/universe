import QtQuick
import "../core"
import "../sound"
import "../../ui" as Base
import "../../kit" as Kit
import "../../kit/Forms.js" as Forms

FocusScope {
    id: rows
    objectName: "settingsRows"

    property var model: []
    property string emptyText: "Nothing here yet."
    property int index: 0
    property var shell: null
    readonly property bool cursorShown: activeFocus
    readonly property var currentRow: index >= 0 && index < model.length ? model[index] : null
    // The row whose values are open beside it: it keeps a pale ring until one is picked.
    property int held: -1
    // How far right of the rows their scrollbar sits
    property real scrollbarRoom: Theme.dp(Theme.columnRight) - Theme.dp(34)

    signal activated(int index, var row)
    signal escapedLeft
    signal escapedDown
    signal pointed

    // Rows, headings and a description's band grow with the text, so a label of two lines and a description keep the room the console gives them.
    readonly property real grown: Math.max(1, Theme.textScale)
    property real rowHeight: Theme.dp(Theme.rowHeight) * grown
    // A row only part way into the list's edge is hidden rather than shown cut.
    property bool wholeRows: false
    readonly property real headingHeight: Theme.dp(78) * grown
    // A description's band under the row's rule: a caption line every 32.
    readonly property real detailPitch: Theme.dp(32) * grown
    readonly property real detailLine: detailPitch + Theme.dp(8) * grown
    readonly property real inset: Theme.dp(24)
    readonly property real room: Theme.dp(Theme.ringRoom)
    // Row index → the height of a detail, or a failed check's problem and fix, wrapped: reported by the row once laid out.
    property var fixHeights: ({})

    function stops() {
        return model.map(function (r, i) {
            return i;
        }).filter(function (i) {
            return !model[i].heading;
        });
    }

    function described(r) {
        return !!(r.fix || r.wraps || r.detail);
    }

    // The line of a row's name: shorter over a description, which the console sets right under it, unless larger text may wrap it.
    function headOf(r) {
        return described(r) && !r.secondary && !r.swatch && grown === 1 ? Math.min(rowHeight, Theme.dp(60)) : rowHeight;
    }

    // The rows on the screen and about it are made at once, the others one a frame: a long section would hold its opening up.
    property int filled: 0

    function needed() {
        return Math.max(index + 8, Math.ceil((view.contentY + view.height * 1.2) / Math.min(headingHeight, rowHeight)));
    }

    function reach() {
        filled = Math.max(filled, needed());
    }

    Timer {
        running: rows.filled < rows.model.length
        interval: 16
        repeat: true
        onTriggered: rows.filled++
    }

    function heightOf(i) {
        var r = model[i];
        if (!r)
            return 0;
        if (r.heading)
            return headingHeight;
        if (described(r))
            return headOf(r) + (fixHeights[i] !== undefined ? fixHeights[i] : detailLine);
        return rowHeight;
    }

    function measured(i, h) {
        if (fixHeights[i] === h)
            return;
        var next = Object.assign({}, fixHeights);
        next[i] = h;
        fixHeights = next;
    }

    // Each row's top, then the height of them all.
    readonly property var tops: {
        var out = [0];
        for (var i = 0; i < model.length; i++)
            out.push(out[i] + heightOf(i));
        return out;
    }

    function yOf(i) {
        return tops[Math.max(0, Math.min(i, tops.length - 1))];
    }

    readonly property real contentHeight: yOf(model.length)

    // `all` ({ apply, label }), on a game's row that reaches other games: Y in a picker gives the value to all of them, and a
    // typed or browsed value asks which games it is for, A this one, Y all.
    function edit(row, apply, all) {
        Forms.edit(shell, row, apply, all, {
            anchor: rows.mapToItem(null, 0, yOf(index) - view.contentY, width, rowHeight)
        }, function () {
            rows.held = -1;
        });
        if (shell.chooser.open)
            held = index;
    }

    function reset() {
        var s = stops();
        index = s.length > 0 ? s[0] : 0;
    }

    // `lead`: a row that takes the cursor as it comes in, as a failure's retry, whose reason shows under the cursor. Any other
    // swap keeps the cursor on its row.
    function swap(next, lead) {
        var has = function (rows) {
            return rows.some(function (r) {
                return r.key === lead;
            });
        };
        var at = has(next) && !has(model) ? lead : currentRow ? currentRow.key : "";
        model = next;
        var i = model.findIndex(function (r) {
            return !r.heading && r.key === at;
        });
        if (i >= 0)
            index = i;
    }

    // The cursor's row just went: the row above it takes the cursor, the first when there is none.
    function land() {
        var above = stops().filter(function (i) {
            return i < index;
        });
        if (above.length > 0)
            index = above[above.length - 1];
        else
            reset();
    }

    function step(d) {
        var s = stops();
        var pos = s.indexOf(index);
        if (pos < 0) {
            reset();
            return;
        }
        var next = pos + d;
        if (next >= s.length) {
            rows.escapedDown();
            return;
        }
        if (next < 0) {
            Sound.play("edge");
            return;
        }
        Sound.play("tick");
        index = s[next];
    }

    function point(i) {
        Sound.play("tick");
        index = i;
        if (!activeFocus)
            rows.pointed();
        forceActiveFocus();
    }

    function stepScreen(d) {
        var s = stops();
        if (s.indexOf(index) < 0) {
            reset();
            return;
        }
        var centre = yOf(index) + heightOf(index) / 2 + d * view.height, best = index, dist = Infinity;
        for (var k = 0; k < s.length; k++) {
            var dd = Math.abs(yOf(s[k]) + heightOf(s[k]) / 2 - centre);
            if (dd < dist) {
                best = s[k];
                dist = dd;
            }
        }
        if (best === index)
            best = s[d < 0 ? 0 : s.length - 1];
        Sound.play(best === index ? "edge" : "tick");
        index = best;
    }

    onModelChanged: {
        filled = needed();
        slots.model = model;
        // Not currentRow: its binding may still hold the old model's row here.
        const row = model[index];
        if (!row || row.heading)
            land();
        view.scrollToCurrent();
    }
    onIndexChanged: {
        reach();
        view.scrollToCurrent();
    }
    onHeightChanged: view.scrollToCurrent()

    Keys.onUpPressed: step(-1)
    Keys.onDownPressed: step(1)
    Keys.onLeftPressed: {
        Sound.play("tick");
        rows.escapedLeft();
    }
    Keys.onRightPressed: Sound.play("edge")

    Keys.onPressed: function (event) {
        var screen = api.keys.isScreenUp(event) ? -1 : api.keys.isScreenDown(event) ? 1 : 0;
        if (screen) {
            event.accepted = true;
            stepScreen(screen);
            return;
        }
        if (event.isAutoRepeat)
            return;
        if (api.keys.isFirst(event) || api.keys.isLast(event)) {
            event.accepted = true;
            var s = stops();
            var end = s.length === 0 ? index : s[api.keys.isFirst(event) ? 0 : s.length - 1];
            Sound.play(end === index ? "edge" : "tick");
            index = end;
        } else if (api.keys.isAccept(event)) {
            event.accepted = true;
            if (currentRow && !currentRow.heading && currentRow.type !== "info" && currentRow.type !== "static" && !currentRow.disabled)
                rows.activated(index, currentRow);
            else
                Sound.play("edge");
        }
    }

    Label {
        objectName: "emptyLabel"
        anchors.centerIn: parent
        width: Math.min(implicitWidth, parent.width - Theme.dp(80))
        visible: rows.model.length === 0
        text: rows.emptyText
        wrapMode: Text.WordWrap
        lineHeight: 1.2
        horizontalAlignment: Text.AlignHCenter
        color: Theme.textMuted
    }

    Flickable {
        id: view

        anchors.fill: parent
        anchors.margins: -rows.room
        contentWidth: width
        contentHeight: rows.contentHeight + rows.room * 2 + Theme.dp(40)
        interactive: false
        clip: true

        onContentYChanged: rows.reach()
        onHeightChanged: rows.reach()

        function scrollToCurrent() {
            if (height <= 0)
                return;
            var top = rows.yOf(rows.index), bottom = top + rows.heightOf(rows.index) + rows.room * 2;
            if (rows.index > 0 && rows.model[rows.index - 1] && rows.model[rows.index - 1].heading)
                top -= rows.headingHeight;
            Theme.reveal(view, top, bottom, height);
        }

        Behavior on contentY {
            id: scrollEase
            Ease {}
        }

        Repeater {
            id: slots

            Loader {
                active: index < rows.filled
                onLoaded: active = true
                sourceComponent: Item {
                    id: row

                    readonly property var entry: modelData

                    Accessible.role: entry.type === "bool" ? Accessible.CheckBox : info || entry.type === "static" ? Accessible.StaticText : Accessible.Button
                    Accessible.name: entry.label || ""
                    Accessible.description: [entry.display, entry.detail].filter(Boolean).join(". ")
                    Accessible.checked: entry.value === true
                    Accessible.focusable: !info
                    Accessible.focused: focused

                    readonly property bool heading: entry.heading === true
                    readonly property real head: heading ? 0 : rows.headOf(entry)
                    readonly property bool focused: rows.cursorShown && index === rows.index
                    readonly property bool disabled: entry.disabled === true
                    readonly property bool info: entry.type === "info"
                    readonly property bool hasDetail: entry.detail !== undefined && entry.detail !== ""
                    // A line under the label inside the row's own height, where `detail` adds a band below it.
                    readonly property bool hasSecondary: entry.secondary !== undefined && entry.secondary !== ""
                    readonly property bool hasFix: entry.fix !== undefined && entry.fix !== ""
                    readonly property bool explains: hasFix || entry.wraps === true
                    readonly property bool hasGlyph: entry.slot !== undefined && String(entry.slot) !== "" && entry.family !== undefined
                    // An icon naming a file (a runner's logo) is drawn whole; a bare name is a Glyph kind.
                    readonly property bool iconIsFile: entry.icon !== undefined && entry.icon !== null && String(entry.icon).indexOf("/") >= 0
                    readonly property bool hasMark: iconIsFile && mark.status === Image.Ready
                    readonly property bool hasIcon: !hasGlyph && !iconIsFile && entry.icon !== undefined && String(entry.icon) !== ""
                    readonly property bool keepsMark: hasMark || entry.iconSlot === true
                    // A logo for the value (the runner picked), drawn just before it.
                    readonly property bool hasValueMark: entry.valueIcon !== undefined && entry.valueIcon !== null && String(entry.valueIcon) !== "" && valueMark.status === Image.Ready
                    // Dim reads as disabled but still opens: a runner whose program was not found.
                    readonly property color ink: disabled || entry.dim === true ? Theme.textDisabled : Theme.text
                    // A search hit: where the row lives, muted, in front of its label.
                    readonly property string path: entry.path !== undefined && entry.path !== null ? String(entry.path) : ""
                    // A value this game or runner sets for itself; what it inherits reads plain.
                    readonly property bool changed: entry.changed === true

                    function esc(text) {
                        return String(text).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
                    }

                    x: rows.room
                    y: rows.room + rows.yOf(index)
                    width: view.width - rows.room * 2
                    height: rows.heightOf(index)
                    opacity: !rows.wholeRows || focused || (y >= view.contentY + rows.room - 1 && y + height <= view.contentY + view.height - rows.room + 1) ? 1 : 0

                    Item {
                        visible: row.heading
                        anchors.fill: parent

                        Label {
                            id: headingTitle

                            x: rows.inset
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: Theme.dp(12)
                            text: (row.entry.label || "").toUpperCase()
                            color: Theme.textMuted
                            font.pixelSize: Theme.sp(Theme.fontSmall)
                            font.weight: Font.ExtraBold
                            font.letterSpacing: Theme.dp(1)
                        }

                        Label {
                            anchors.right: parent.right
                            anchors.rightMargin: rows.inset
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.verticalCenterOffset: Theme.dp(12)
                            width: Math.min(implicitWidth, parent.width - rows.inset - headingTitle.x - headingTitle.width - Theme.dp(40))
                            text: row.entry.display || ""
                            color: Theme.textSecondary
                            font.pixelSize: Theme.sp(Theme.fontSmall)
                            lineHeight: 1.2
                            horizontalAlignment: Text.AlignRight
                            wrapMode: Text.WordWrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                        }

                        Hairline {
                            color: Theme.hairline
                        }
                    }

                    Item {
                        visible: !row.heading
                        anchors.fill: parent

                        Rectangle {
                            width: parent.width
                            height: parent.height
                            visible: rows.held === index && !row.focused
                            radius: Theme.dp(Theme.radiusRow)
                            color: Theme.focusFill
                            border.width: Theme.dp(4)
                            border.color: Theme.heldEdge
                        }

                        FocusPill {
                            width: parent.width
                            height: parent.height
                            focused: row.focused
                        }

                        // Under the row and its description; the heading that follows brings its own.
                        Hairline {
                            objectName: "rowRule"
                            visible: !row.focused && rows.held !== index && !(rows.model[index + 1] && rows.model[index + 1].heading)
                        }

                        Rectangle {
                            id: swatch
                            x: rows.inset
                            y: (row.head - height) / 2
                            width: visible ? Theme.dp(98) : 0
                            height: Theme.dp(66)
                            visible: row.entry.swatch !== undefined && row.entry.swatch !== ""
                            color: visible ? row.entry.swatch : "transparent"
                            border.width: 1
                            border.color: Theme.hairline

                            Rectangle {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                anchors.margins: 1
                                height: parent.height / 3
                                visible: row.entry.swatchAccent !== undefined && row.entry.swatchAccent !== ""
                                color: visible ? row.entry.swatchAccent : "transparent"
                            }

                            Image {
                                anchors.fill: parent
                                anchors.margins: 1
                                visible: row.entry.swatchImage !== undefined && row.entry.swatchImage !== ""
                                source: visible ? row.entry.swatchImage : ""
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                sourceSize.height: 132
                            }
                        }

                        Item {
                            id: lead
                            x: rows.inset
                            height: row.head
                            width: row.hasGlyph ? Theme.dp(64) : row.hasIcon || row.keepsMark ? Theme.dp(52) : 0
                            visible: row.hasGlyph || row.hasIcon || row.keepsMark

                            Loader {
                                anchors.verticalCenter: parent.verticalCenter
                                active: row.hasGlyph
                                sourceComponent: Base.PadGlyph {
                                    family: String(row.entry.family)
                                    slot: String(row.entry.slot)
                                    unit: Theme.dp(44)
                                    ink: row.ink
                                }
                            }

                            Glyph {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: row.hasIcon
                                width: Theme.dp(40)
                                height: width
                                kind: row.hasIcon ? String(row.entry.icon) : ""
                                level: row.entry.bars !== undefined ? row.entry.bars : 3
                                tint: row.ink
                            }

                            Image {
                                id: mark
                                anchors.verticalCenter: parent.verticalCenter
                                width: Theme.dp(44)
                                height: width
                                source: row.iconIsFile ? row.entry.icon : ""
                                asynchronous: true
                                fillMode: Image.PreserveAspectFit
                                sourceSize.height: 128
                                smooth: true
                                mipmap: true
                                visible: row.hasMark
                                opacity: row.disabled || row.entry.dim === true ? 0.4 : 1.0
                            }
                        }

                        Label {
                            id: label
                            x: rows.inset + (lead.visible ? lead.width + Theme.dp(8) : 0) + (swatch.visible ? swatch.width + Theme.dp(30) : 0)
                            y: row.hasSecondary ? (row.head - height - secondary.height - Theme.dp(4)) / 2 : 0
                            height: row.hasSecondary ? implicitHeight : row.head
                            width: (row.changed ? ownTag.x : originText.visible ? originText.x : control.x) - x - Theme.dp(24)
                            verticalAlignment: Text.AlignVCenter
                            text: row.path !== "" ? "<font color=\"" + Theme.textSecondary + "\">" + row.esc(row.path) + " › </font>" + row.esc(row.entry.label || "") : row.entry.label || ""
                            textFormat: row.path !== "" ? Text.StyledText : Text.PlainText
                            color: row.ink
                            elide: Text.ElideRight
                            wrapMode: Text.WordWrap
                            maximumLineCount: row.hasSecondary ? 1 : 2
                            lineHeight: 1.2
                        }

                        Label {
                            id: secondary
                            objectName: "rowSecondary"
                            x: label.x
                            anchors.top: label.bottom
                            anchors.topMargin: Theme.dp(4)
                            width: label.width
                            visible: row.hasSecondary
                            text: row.entry.secondary || ""
                            color: row.disabled || row.entry.dim === true ? Theme.textDisabled : Theme.textSecondary
                            readonly property bool isPath: /^[\/~]/.test(text)
                            readonly property bool wraps: !isPath && Theme.textScale > 1 && row.entry.addon === undefined
                            elide: isPath ? Text.ElideMiddle : Text.ElideRight
                            wrapMode: wraps ? Text.WordWrap : Text.NoWrap
                            maximumLineCount: wraps ? 2 : 1
                            font.pixelSize: Theme.sp(Theme.fontSmall)
                        }

                        Rectangle {
                            x: Theme.dp(8)
                            anchors.verticalCenter: control.verticalCenter
                            width: Theme.dp(5)
                            height: row.head - Theme.dp(20)
                            radius: width / 2
                            visible: row.changed
                            color: Theme.accent
                        }

                        Rectangle {
                            id: ownTag
                            anchors.right: control.left
                            anchors.rightMargin: Theme.dp(22)
                            anchors.verticalCenter: control.verticalCenter
                            visible: row.changed
                            width: ownText.width + Theme.dp(20)
                            height: ownText.height + Theme.dp(10)
                            radius: Theme.dp(8)
                            color: "transparent"
                            border.width: Theme.dp(2)
                            border.color: Theme.accent

                            Label {
                                id: ownText
                                anchors.centerIn: parent
                                text: "CHANGED"
                                color: Theme.accent
                                font.pixelSize: Theme.sp(Theme.fontTiny)
                                font.letterSpacing: Theme.dp(2)
                            }
                        }

                        // Where an inherited value comes from: Global, Runner, Default.
                        Label {
                            id: originText
                            anchors.right: control.left
                            anchors.rightMargin: Theme.dp(22)
                            anchors.verticalCenter: control.verticalCenter
                            visible: !row.changed && text !== ""
                            text: row.entry.originLabel || ""
                            color: Theme.textSecondary
                            font.pixelSize: Theme.sp(Theme.fontTiny)
                        }

                        Item {
                            id: control
                            // A value picked from a list sits in a box with a caret, as the client's dropdowns do.
                            readonly property bool boxed: valueText.visible && valueText.text !== "" && row.entry.opens !== true && row.entry.type !== "static" && row.entry.type !== "action" && !row.disabled
                            x: parent.width - width - rows.inset
                            height: row.head
                            width: toggle.visible ? toggle.width : radio.visible ? radio.width : valueText.visible ? valueText.width + (boxed ? Theme.dp(66) : 0) + (row.hasValueMark ? valueMark.width + Theme.dp(16) : 0) + (opens.visible ? opens.width + Theme.dp(8) : 0) : check.visible ? check.width : 0

                            Image {
                                id: valueMark
                                anchors.verticalCenter: parent.verticalCenter
                                width: Theme.dp(44)
                                height: width
                                source: row.entry.valueIcon !== undefined && row.entry.valueIcon !== null ? row.entry.valueIcon : ""
                                asynchronous: true
                                fillMode: Image.PreserveAspectFit
                                sourceSize.height: 128
                                smooth: true
                                mipmap: true
                                visible: row.hasValueMark && valueText.visible
                            }

                            Toggle {
                                id: toggle
                                visible: row.entry.type === "bool"
                                anchors.verticalCenter: parent.verticalCenter
                                on: row.entry.value === true
                                opacity: row.disabled ? 0.4 : 1.0
                            }

                            Rectangle {
                                id: radio
                                visible: row.entry.type === "radio"
                                anchors.verticalCenter: parent.verticalCenter
                                width: Theme.dp(44)
                                height: width
                                radius: width / 2
                                color: row.entry.value === true ? Theme.accentStrong : "transparent"
                                border.width: Theme.dp(2)
                                border.color: row.entry.value === true ? Theme.accentStrong : Theme.hairline

                                Rectangle {
                                    anchors.centerIn: parent
                                    width: Theme.dp(16)
                                    height: width
                                    radius: width / 2
                                    color: Theme.onArt
                                    visible: row.entry.value === true
                                }
                            }

                            Rectangle {
                                visible: control.boxed
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                width: valueText.width + Theme.dp(66)
                                height: Math.max(Theme.dp(50), valueText.height + Theme.dp(20))
                                radius: Theme.dp(Theme.radiusButton)
                                color: Theme.dialog
                                z: -1

                                Glyph {
                                    anchors.right: parent.right
                                    anchors.rightMargin: Theme.dp(16)
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Theme.dp(18)
                                    height: width
                                    kind: "caret"
                                    tint: Theme.text
                                }
                            }

                            // A row whose A opens a page of its own.
                            Glyph {
                                id: opens
                                visible: row.entry.opens === true && valueText.visible
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                width: Theme.dp(30)
                                height: width
                                kind: "chevron"
                                tint: Theme.textSecondary
                            }

                            Label {
                                id: valueText
                                visible: row.entry.type !== "bool" && row.entry.type !== "radio" && !row.info && !toggle.visible
                                anchors.right: opens.visible ? opens.left : parent.right
                                anchors.rightMargin: opens.visible ? Theme.dp(8) : control.boxed ? Theme.dp(48) : 0
                                anchors.verticalCenter: parent.verticalCenter
                                text: row.entry.display || ""
                                color: row.disabled ? Theme.textDisabled : row.entry.inherited === true || row.entry.type === "static" ? Theme.textSecondary : Theme.text
                                elide: Text.ElideMiddle
                                width: Math.min(implicitWidth, row.width * 0.45)
                                fontSizeMode: Text.HorizontalFit
                                minimumPixelSize: Theme.dp(14)
                            }

                            Row {
                                id: check
                                visible: row.info
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: Theme.dp(18)

                                Label {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: text !== ""
                                    text: row.entry.display || ""
                                    color: Theme.textSecondary
                                    font.pixelSize: Theme.sp(Theme.fontSmall)
                                    elide: Text.ElideMiddle
                                    fontSizeMode: Text.HorizontalFit
                                    minimumPixelSize: Theme.dp(14)
                                    width: Math.min(implicitWidth, row.width * 0.5)
                                }

                                Rectangle {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: row.entry.wraps !== true
                                    width: Theme.dp(36)
                                    height: width
                                    radius: width / 2
                                    color: row.entry.value ? Theme.okGreen : Theme.danger

                                    Glyph {
                                        anchors.fill: parent
                                        anchors.margins: Theme.dp(8)
                                        kind: row.entry.value === true ? "check" : "cross"
                                        tint: Theme.onArt
                                        stroke: 4.3
                                    }
                                }
                            }
                        }

                        Label {
                            readonly property bool shown: row.hasDetail && !row.explains

                            function report() {
                                if (shown && lineCount > 0)
                                    rows.measured(index, rows.detailLine + rows.detailPitch * (lineCount - 1));
                            }

                            objectName: "rowDetail"
                            visible: shown
                            x: rows.inset
                            y: row.head
                            width: parent.width - rows.inset * 2
                            text: row.entry.detail || ""
                            color: Theme.textSecondary
                            wrapMode: Text.Wrap
                            lineHeightMode: Text.FixedHeight
                            lineHeight: rows.detailPitch
                            font.pixelSize: Theme.sp(Theme.fontSmall)

                            onContentHeightChanged: report()
                            Component.onCompleted: report()
                        }

                        Column {
                            visible: row.explains
                            x: rows.inset
                            y: row.head
                            width: parent.width - rows.inset * 2
                            spacing: Theme.dp(8)

                            function report() {
                                if (row.explains)
                                    rows.measured(index, height + Theme.dp(14) * rows.grown);
                            }

                            onHeightChanged: report()
                            Component.onCompleted: report()

                            Label {
                                width: parent.width
                                text: row.entry.detail || ""
                                wrapMode: Text.Wrap
                                lineHeightMode: Text.FixedHeight
                                lineHeight: rows.detailPitch
                                color: Theme.textSecondary
                                font.pixelSize: Theme.sp(Theme.fontSmall)
                            }

                            Label {
                                width: parent.width
                                visible: row.hasFix
                                text: "<b>To fix:</b> " + row.esc(row.entry.fix || "")
                                textFormat: Text.StyledText
                                wrapMode: Text.Wrap
                                lineHeightMode: Text.FixedHeight
                                lineHeight: rows.detailPitch
                                font.pixelSize: Theme.sp(Theme.fontSmall)
                            }
                        }

                        Kit.Touch {
                            current: row.focused
                            direct: true
                            onPicked: rows.point(index)
                        }
                    }
                }
            }
        }
    }

    Kit.Swipe {
        flickable: view
        ease: scrollEase
    }

    Scrollbar {
        anchors.right: parent.right
        anchors.rightMargin: -rows.scrollbarRoom
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        flickable: view
    }
}
