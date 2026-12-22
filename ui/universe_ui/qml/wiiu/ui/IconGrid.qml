import QtQuick
import "../core"
import "../../kit" as Kit

// Pages of five by three icons, laid out at 1920x1080 and scaled by Theme.
Item {
    id: grid

    // One entry per slot, null for an empty one.
    property var entries: []
    property int index: 0
    property bool active: true
    property bool settled: true
    readonly property int cols: 5
    readonly property int rows: 3
    readonly property int perPage: cols * rows
    readonly property int pages: Math.max(1, Math.ceil(entries.length / perPage))
    readonly property int page: Math.floor(index / perPage)
    readonly property int column: index % cols
    readonly property int row: Math.floor(index / cols) % rows
    readonly property var current: entries[index] || null
    property Item currentTile: null
    // The icon picked up, drawn over the cursor.
    property var carried: null
    // The corner of a button drawn over the grid, which a name stands clear of.
    property point held: Qt.point(0, 0)
    property string playingId: ""
    property bool jumping: false
    property color tint: "transparent"
    property real slide: 0

    readonly property real originX: Math.round((width - Theme.dp(1920)) / 2)
    readonly property real pitchX: Theme.dp(282)
    readonly property real pitchY: Theme.dp(262)
    readonly property real pitchPage: Theme.dp(1464)
    readonly property real centreX: originX + Theme.dp(285 + 110) + column * pitchX
    readonly property real centreY: Theme.dp(138 + 110) + row * pitchY

    signal edgeUp
    signal edgeDown
    signal edgeSide
    signal moved
    signal pointed(int slot)

    Component.onCompleted: {
        slide = page * pitchPage;
        bubble.appear();
    }
    // Its last page gone with what stood on it, the cursor goes to the last icon left.
    onEntriesChanged: {
        if (entries.length === 0 || index < entries.length)
            return;
        var last = entries.length - 1;
        while (last > 0 && !entries[last])
            last--;
        jump(last);
    }

    // Further than the next page there is no slide: it would build every page on the way.
    function go(to) {
        if (Math.abs(Math.floor(to / perPage) - page) > 1)
            jump(to);
        else
            index = to;
        moved();
    }

    // Pages built each side of the current one. A jump builds where it lands first: three pages at once stall.
    property int reach: 1

    // To a slot of other entries, with no page to turn.
    function jump(to) {
        jumping = true;
        turn.stop();
        land.stop();
        if (Math.abs(Math.floor(to / perPage) - page) > reach) {
            reach = 0;
            widen.restart();
        }
        index = to;
        slide = page * pitchPage;
        settled = true;
        jumping = false;
        bubble.appear();
    }

    // A held direction stops at the edge, in silence.
    function step(dx, dy, held) {
        if (dx) {
            if (column + dx >= 0 && column + dx < cols)
                go(index + dx);
            else if (page + dx >= 0 && page + dx < pages)
                go(index + dx * (perPage - cols + 1));
            else if (!held)
                edgeSide();
        } else if (row + dy >= 0 && row + dy < rows) {
            go(index + dy * cols);
        } else if (held) {
            return;
        } else if (dy < 0) {
            edgeUp();
        } else {
            edgeDown();
        }
    }

    onPageChanged: {
        if (jumping)
            return;
        settled = false;
        land.stop();
        turn.to = page * pitchPage;
        turn.restart();
    }
    onPitchPageChanged: {
        turn.stop();
        slide = page * pitchPage;
        settled = true;
    }
    onIndexChanged: {
        if (settled && !jumping)
            bubble.appear();
    }
    onSettledChanged: {
        if (settled)
            bubble.appear();
    }

    NumberAnimation {
        id: turn
        target: grid
        property: "slide"
        duration: 233
        easing.type: Easing.BezierSpline
        easing.bezierCurve: [0.333, 0.47, 0.667, 0.98, 1, 1]
        onFinished: land.restart()
    }
    Timer {
        id: widen
        interval: 50
        onTriggered: grid.reach = 1
    }
    // The cursor shows two frames after the page lands.
    Timer {
        id: land
        interval: 33
        onTriggered: grid.settled = true
    }

    DragHandler {
        property real travelled: 0

        target: null
        enabled: grid.active
        acceptedDevices: PointerDevice.TouchScreen | PointerDevice.Mouse
        yAxis.enabled: false
        // Takes over from a tap on an icon.
        grabPermissions: PointerHandler.CanTakeOverFromItems | PointerHandler.CanTakeOverFromHandlersOfDifferentType
        onCentroidChanged: if (active)
            travelled = centroid.scenePosition.x - centroid.scenePressPosition.x
        onActiveChanged: {
            if (active || Math.abs(travelled) < Theme.dp(120))
                return;
            var to = grid.page + (travelled < 0 ? 1 : -1);
            if (to >= 0 && to < grid.pages)
                grid.pointed(to * grid.perPage + grid.index % grid.perPage);
        }
    }

    Repeater {
        model: grid.pages

        Item {
            id: sheet

            required property int index
            // The destination's neighbours, and what the slide crosses on its way there: never the whole library.
            readonly property real at: grid.slide / grid.pitchPage
            readonly property bool near: Math.abs(index - grid.page) <= grid.reach || !grid.settled && index >= Math.floor(at) - 1 && index <= Math.ceil(at) + 1
            x: grid.originX + index * grid.pitchPage - grid.slide
            z: index === grid.page ? 1 : 0
            visible: x > -grid.pitchPage - Theme.dp(285) && x < grid.width

            Repeater {
                model: sheet.near ? grid.perPage : 0

                Icon {
                    required property int index
                    objectName: "gridIcon"
                    readonly property int slot: sheet.index * grid.perPage + index
                    x: Theme.dp(285) + (index % grid.cols) * grid.pitchX
                    // Only what meets the screen's edge fades, as the peeking columns do.
                    readonly property real clear: Math.min(sheet.x + x, grid.width - sheet.x - x - width) / Theme.dp(1)
                    opacity: 0.45 + 0.55 * Math.max(0, Math.min(1, clear / 100))
                    linger: grid.settled
                    tint: grid.tint

                    Kit.Touch {
                        menu: true
                        current: grid.active && slot === grid.index
                        onPicked: grid.pointed(slot)
                    }
                    y: Theme.dp(138) + Math.floor(index / grid.cols) * grid.pitchY
                    game: grid.entries[slot] || null
                    running: game !== null && game.id !== undefined && game.id === grid.playingId
                    focused: grid.active && grid.settled && slot === grid.index
                    onFocusedChanged: {
                        if (focused)
                            grid.currentTile = this;
                    }
                    Component.onCompleted: {
                        if (focused)
                            grid.currentTile = this;
                    }
                }
            }
        }
    }

    Icon {
        z: 3
        visible: grid.carried !== null && grid.settled
        game: grid.carried
        focused: visible
        x: Math.round(grid.centreX - width / 2)
        y: Math.round(grid.centreY - height / 2) - Theme.dp(26)
        opacity: 0.94
    }

    Cursor {
        z: 3
        visible: grid.active && grid.settled
        body: grid.currentTile ? grid.currentTile.body : Theme.dp(220)
        x: Math.round(grid.centreX - width / 2)
        y: Math.round(grid.centreY - height / 2)
    }

    IconBubble {
        id: bubble
        objectName: "nameBubble"
        z: 4
        text: grid.active && grid.settled && (grid.carried || grid.current) ? (grid.carried || grid.current).title : ""
        below: grid.row === 0
        bounds: grid.width
        margin: !below && y < grid.held.y ? grid.held.x : Theme.dp(24)
        tip: Qt.point(grid.centreX, grid.centreY + (below ? 1 : -1) * Theme.dp(131))
    }

    Row {
        anchors.horizontalCenter: parent.horizontalCenter
        y: Theme.dp(62) - height / 2
        height: Theme.dp(30)
        visible: grid.pages > 1

        Repeater {
            model: grid.pages

            Item {
                required property int index
                width: Math.min(Theme.dp(47), Math.floor(Theme.dp(1200) / grid.pages))
                height: parent.height

                Rectangle {
                    anchors.centerIn: parent
                    readonly property bool on: parent.index === grid.page
                    width: Math.min(Theme.dp(on ? 39 : 20), parent.width - Theme.dp(4))
                    height: Theme.dp(on ? 30 : 17)
                    radius: Theme.dp(on ? 8 : 4)
                    color: on ? (grid.tint.a > 0 ? grid.tint : Theme.dot) : Theme.dotIdle

                    Behavior on width {
                        NumberAnimation {
                            duration: 120
                        }
                    }
                    Behavior on height {
                        NumberAnimation {
                            duration: 120
                        }
                    }
                    Behavior on color {
                        ColorAnimation {
                            duration: 120
                        }
                    }
                }
            }
        }
    }

    Repeater {
        model: [-1, 1]

        PageArrow {
            required property int modelData
            z: 2
            pointsLeft: modelData < 0
            visible: grid.page + modelData >= 0 && grid.page + modelData < grid.pages
            x: grid.originX + Theme.dp(pointsLeft ? 0 : 1720)
            y: Theme.dp(373)
            objectName: pointsLeft ? "pageBack" : "pageNext"

            Kit.Touch {
                direct: true
                action: ""
                onPicked: grid.pointed(grid.index + modelData * grid.perPage)
            }
        }
    }
}
