import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

// Entries: { key, title, desc, value, icon, picture, wide, dim, badge, bar, heading, tint }.
FocusScope {
    id: column

    property var entries: []
    property int index: 0
    property real anchorX: Theme.dp(Theme.catX)
    property real selectedY: Theme.dp(Theme.itemY)
    property real belowY: Theme.dp(Theme.itemBelow)
    property real aboveY: Theme.dp(Theme.itemAbove)
    property real stepY: Theme.rowStep(Theme.itemStep)
    property real titleRight: width - Theme.dp(60)
    property real valueRight: width - Theme.dp(560)
    property bool restTitles: true
    property bool titles: true
    property real wording: 1
    property real restIcon: Theme.itemIcon
    property real onIcon: Theme.itemIconOn
    property real titleGap: Theme.titleX - Theme.catX
    // False leaves △, □, L1 and R1 to the page.
    property bool menuKeys: true
    property bool lit: true
    // False on a column faded out over another, which would take its taps.
    property bool tappable: true
    property string pictureName: ""
    property bool menued: false
    property real grown: menued ? 1 : 0
    Behavior on grown {
        NumberAnimation {
            duration: Theme.durPanel
            easing.type: Easing.OutCubic
        }
    }
    property string empty: ""
    property real foot: Theme.dp(120)
    property real pickedFoot: 0
    readonly property int count: entries.length
    readonly property var current: index >= 0 && index < count ? entries[index] || null : null

    signal activated(int index, var entry)
    signal options(int index, var entry)
    signal info(int index, var entry)
    signal escapedLeft(bool held)
    // Down past the last item leaves the column instead of bumping.
    property bool downLeaves: false
    signal escapedDown
    property bool walksSideways: false
    // Its icon is away on the page it opened.
    property bool lifted: false
    signal escapedRight(bool held)
    signal letterRequested(int direction)
    signal pointed

    property real pos: index
    Behavior on pos {
        id: ease
        NumberAnimation {
            duration: Theme.durSlide
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.slide
        }
    }

    readonly property int slots: 18
    readonly property int first: Math.floor(pos) - 7

    function yAt(d) {
        var under = Math.max(belowY, selectedY + pickedFoot + stepY / 2);
        if (d >= 1)
            return under + (d - 1) * stepY;
        if (d >= 0)
            return selectedY + (under - selectedY) * d;
        if (d >= -1)
            return selectedY + (selectedY - aboveY) * d;
        return aboveY + (d + 1) * stepY;
    }

    function selectable(i) {
        return !!entries[i] && !entries[i].heading;
    }

    function stepFrom(i, d) {
        for (var k = i + d; k >= 0 && k < count; k += d)
            if (!entries[k].heading)
                return k;
        return i;
    }

    function step(d, held) {
        var next = stepFrom(index, d);
        if (next === index) {
            if (held)
                return;
            if (d > 0 && downLeaves)
                escapedDown();
            else
                Sound.play("edge");
            return;
        }
        Sound.play("tick");
        index = next;
    }

    function jumpTo(i) {
        // `count` lags a model swap.
        var n = entries.length;
        var next = Math.max(0, Math.min(n - 1, i));
        while (next < n - 1 && entries[next] && entries[next].heading)
            next++;
        var far = Math.abs(next - index) > 6;
        ease.enabled = !far;
        index = next;
        ease.enabled = true;
    }

    function placeAt(i) {
        ease.enabled = false;
        index = i;
        ease.enabled = true;
    }

    function page(d) {
        var next = Math.max(0, Math.min(count - 1, index + d * 5));
        if (next === index) {
            Sound.play("edge");
            return;
        }
        Sound.play("tick");
        jumpTo(next);
    }

    onEntriesChanged: {
        if (count > 0 && !selectable(index))
            jumpTo(Math.min(index, count - 1));
    }

    Keys.onPressed: function (event) {
        var held = event.isAutoRepeat;
        event.accepted = true;
        if (event.key === Qt.Key_Up)
            step(-1, held);
        else if (event.key === Qt.Key_Down)
            step(1, held);
        else if (event.key === Qt.Key_Home || event.key === Qt.Key_End)
            jumpTo(event.key === Qt.Key_Home ? 0 : count - 1);
        else if (api.keys.isScreenUp(event) || api.keys.isScreenDown(event))
            page(api.keys.isScreenUp(event) ? -1 : 1);
        else if (api.keys.isPageUp(event) || api.keys.isPageDown(event))
            page(api.keys.isPageUp(event) ? -1 : 1);
        else if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
            if (held && !column.walksSideways)
                return;
            if (event.key === Qt.Key_Left)
                column.escapedLeft(held);
            else
                column.escapedRight(held);
        } else if (held)
            event.accepted = false;
        else if (api.keys.isAccept(event)) {
            if (current && !current.dim)
                column.activated(index, current);
            else
                Sound.play("edge");
        } else if (!column.menuKeys)
            event.accepted = false;
        else if (api.keys.isFilters(event) || api.keys.isMenu(event))
            column.options(index, current);
        else if (api.keys.isDetails(event))
            column.info(index, current);
        else if (api.keys.isPrevPage(event) || api.keys.isNextPage(event))
            column.letterRequested(api.keys.isPrevPage(event) ? -1 : 1);
        else
            event.accepted = false;
    }

    WheelHandler {
        enabled: column.tappable
        property real turned: 0
        onWheel: function (event) {
            turned += event.angleDelta.y;
            while (Math.abs(turned) >= 120) {
                var d = turned > 0 ? -1 : 1;
                turned += d * 120;
                column.step(d, false);
            }
        }
    }

    DragHandler {
        property int from: 0
        enabled: column.tappable
        target: null
        acceptedDevices: PointerDevice.TouchScreen | PointerDevice.Mouse
        xAxis.enabled: false
        onActiveChanged: if (active)
            from = column.index
        onTranslationChanged: if (active)
            column.jumpTo(from - Math.round(translation.y / column.stepY))
    }

    Label {
        objectName: "emptyLabel"
        visible: column.count === 0 && column.empty !== ""
        x: Theme.dp(Theme.titleX) + column.anchorX - Theme.dp(Theme.catX)
        y: column.selectedY - height / 2
        width: column.titleRight - x
        text: column.empty
        color: Theme.textSecondary
        wrapMode: Text.WordWrap
        font.pixelSize: Theme.sp(Theme.fontRow)
    }

    Repeater {
        model: column.slots

        Item {
            id: row

            required property int index
            readonly property int at: column.first + (((index - column.first) % column.slots) + column.slots) % column.slots
            readonly property var entry: at >= 0 && at < column.count ? column.entries[at] || null : null
            readonly property real d: at - column.pos
            readonly property real weight: Math.max(0, 1 - Math.abs(d))
            readonly property bool picked: at === column.index
            readonly property bool focused: picked && column.activeFocus
            readonly property bool faded: entry !== null && (entry.dim === true || entry.faded === true)
            readonly property bool wide: entry !== null && entry.wide === true
            readonly property bool framed: icon.framed
            readonly property real restW: Theme.dp(wide ? Theme.gameWOff : column.restIcon)
            readonly property real restH: Theme.dp(wide ? Theme.gameHOff : column.restIcon)
            readonly property real onW: Theme.dp(wide ? Theme.gameW : column.onIcon)
            readonly property real onH: Theme.dp(wide ? Theme.gameH : column.onIcon)
            readonly property real titleX: column.anchorX + Math.max(Theme.dp(column.titleGap), onW / 2 + Theme.dp(30))
            readonly property bool heading: entry !== null && entry.heading === true
            readonly property bool level: entry !== null && entry.level === true
            // Not valueText.visible, which follows the row's own y.
            readonly property bool valued: column.titles && !heading && valueText.text !== ""

            objectName: entry !== null && picked ? "crossCurrent" : ""
            visible: entry !== null && y > Theme.sp(Theme.fontTitle) && y < (column.foot > 0 ? column.height - column.foot : column.height + Theme.dp(120))
            y: column.yAt(d)
            z: weight

            Binding {
                when: row.picked && row.entry !== null
                target: column
                property: "pickedFoot"
                value: words.y + (desc.text !== "" ? desc.y + desc.height : title.height)
                restoreMode: Binding.RestoreNone
            }

            XIcon {
                id: icon

                objectName: row.level ? "volumeGlyph" : ""
                pictureName: column.pictureName
                x: column.anchorX - width / 2
                scale: 1 + 0.3 * column.grown * row.weight
                width: row.restW + (row.onW - row.restW) * row.weight
                height: row.restH + (row.onH - row.restH) * row.weight
                y: -height / 2
                visible: !row.heading
                kind: row.entry === null ? "" : row.entry.icon || ""
                picture: row.entry === null ? "" : row.entry.picture || ""
                logo: row.entry !== null && row.entry.logo === true
                tint: row.entry !== null && row.entry.tint ? row.entry.tint : "#ffffff"
                opacity: row.picked && column.lifted ? 0 : row.faded ? 0.4 : 0.8 + 0.2 * row.weight
                glow: column.lit && row.picked ? row.weight * 0.6 : 0
            }

            Rectangle {
                readonly property string kindShown: row.entry === null ? "" : row.entry.badge || ""
                visible: kindShown !== "" && !row.heading
                x: icon.x - width * 0.35
                y: icon.y - height * 0.2
                width: icon.width * 0.44
                height: width
                radius: width / 2
                color: "#c6c4d8"

                XIcon {
                    anchors.fill: parent
                    anchors.margins: parent.width * 0.16
                    kind: parent.kindShown
                    flat: "#5d577c"
                }
            }

            Item {
                id: words

                x: row.titleX + Theme.dp(48) * column.grown * row.weight
                width: (row.valued ? Math.min(column.titleRight, valueText.x - Theme.dp(30)) : column.titleRight) - row.titleX
                height: title.height
                y: -height / 2
                visible: column.titles && opacity > 0.01
                opacity: column.wording * (1 - 0.55 * column.grown * row.weight) * (row.heading ? 0.9 : Math.max(row.weight, column.restTitles || !row.framed ? (row.faded ? Theme.restingFaded : Theme.resting) : 0))

                Label {
                    id: title
                    objectName: "rowTitle"

                    width: parent.width
                    text: row.entry === null ? "" : row.entry.title || ""
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                    color: row.heading ? Theme.textSecondary : Theme.text
                    font.pixelSize: Theme.sp(row.heading ? Theme.fontSmall : Theme.fontTitle)
                }

                Loader {
                    anchors.fill: title
                    z: -1
                    active: row.picked && column.lit && !row.heading
                    sourceComponent: Glow {
                        source: title
                        level: 0.9 * row.weight
                    }
                }

                Label {
                    id: desc

                    objectName: "rowDesc"
                    // A value on two lines reaches below the title, over the same span as this.
                    y: Math.max(title.height, row.valued ? (title.height + valueText.height) / 2 : 0) + Theme.dp(6)
                    width: Math.max(parent.width, column.width - Theme.dp(100) - row.titleX)
                    wrapMode: Text.WordWrap
                    maximumLineCount: 5
                    elide: Text.ElideRight
                    visible: opacity > 0 && text !== ""
                    opacity: Math.max(0, row.weight * 2 - 1)
                    text: row.entry === null ? "" : row.entry.desc || ""
                    font.pixelSize: Theme.sp(Theme.fontDesc)
                }

                Rectangle {
                    readonly property bool underDesc: row.picked && desc.text !== ""

                    anchors.top: underDesc ? desc.bottom : title.bottom
                    anchors.topMargin: Theme.dp(underDesc ? 8 : 4)
                    width: Math.min(Theme.dp(420), parent.width)
                    height: Theme.dp(8)
                    radius: height / 2
                    visible: row.entry !== null && row.entry.bar !== undefined
                    color: Theme.well
                    objectName: row.level ? "volumeLevel" : ""
                    opacity: row.level && row.entry.hushed ? 0.4 : 1

                    Rectangle {
                        objectName: row.level ? "volumeFill" : ""
                        width: parent.width * Math.max(0, Math.min(1, row.entry && row.entry.bar !== undefined ? row.entry.bar : 0))
                        height: parent.height
                        radius: height / 2
                        color: Theme.textSecondary
                    }
                }
            }

            Label {
                id: valueText
                objectName: "rowValue"

                visible: row.valued
                x: column.valueRight - width - row.x
                readonly property real room: column.valueRight - row.titleX - Theme.dp(30)
                width: Math.min(implicitWidth, Theme.dp(520), Math.max(room - title.implicitWidth, room * 0.35))
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                maximumLineCount: 2
                y: -height / 2
                opacity: column.wording * (Theme.resting + (1 - Theme.resting) * row.weight)
                text: row.entry === null ? "" : row.entry.value || ""
                font.pixelSize: Theme.sp(Theme.fontRow)
            }

            Loader {
                active: row.entry !== null && row.entry.meter === true
                x: column.valueRight - width - row.x
                y: -height / 2
                sourceComponent: Kit.AskWave {
                    ink: Theme.text
                    tall: Theme.dp(40)
                    level: api.screens.module.level
                    hearing: true
                }
            }

            Item {
                readonly property var game: row.entry && row.entry.game ? row.entry.game : null

                objectName: game ? "rankedGame" : ""
            }

            Item {
                objectName: "rowHit"
                x: column.anchorX - row.onW / 2
                y: -height / 2
                width: Math.max(row.onW, title.width + row.titleX - x)
                height: Math.max(column.stepY, icon.height * icon.scale)
                z: 1

                Accessible.ignored: row.entry === null || !column.lit
                Accessible.role: row.heading ? Accessible.StaticText : row.entry !== null && row.entry.checked !== undefined ? Accessible.CheckBox : Accessible.Button
                Accessible.name: row.entry === null ? "" : row.entry.title || ""
                Accessible.description: row.entry === null ? "" : [row.entry.value, row.entry.desc].filter(Boolean).join(". ")
                Accessible.checked: row.entry !== null && row.entry.checked === true
                Accessible.focusable: !row.heading
                Accessible.focused: row.focused
                Accessible.onPressAction: {
                    column.jumpTo(row.at);
                    column.forceActiveFocus();
                    if (column.current && !column.current.dim)
                        column.activated(column.index, column.current);
                }

                Kit.Touch {
                    visible: column.tappable && row.entry !== null && !row.heading
                    current: row.picked && column.activeFocus
                    menu: column.menuKeys
                    onPicked: {
                        column.jumpTo(row.at);
                        if (!column.activeFocus) {
                            column.forceActiveFocus();
                            column.pointed();
                        }
                    }
                }
            }
        }
    }
}
