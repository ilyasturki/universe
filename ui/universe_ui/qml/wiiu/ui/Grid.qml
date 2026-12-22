import QtQuick
import "../core"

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
    property real slide: 0
    property double stepped: 0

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

    Component.onCompleted: slide = page * pitchPage

    function go(to) {
        index = to;
        moved();
    }

    function step(dx, dy) {
        if (dx) {
            if (column + dx >= 0 && column + dx < cols)
                go(index + dx);
            else if (page + dx >= 0 && page + dx < pages)
                go(index + dx * (perPage - cols + 1));
            else
                edgeSide();
        } else if (row + dy >= 0 && row + dy < rows) {
            go(index + dy * cols);
        } else if (dy < 0) {
            edgeUp();
        } else {
            edgeDown();
        }
    }

    // The console steps a held direction every 150 to 180 ms; the pad repeats faster.
    Keys.onPressed: event => {
        var dx = event.key === Qt.Key_Left ? -1 : event.key === Qt.Key_Right ? 1 : 0;
        var dy = event.key === Qt.Key_Up ? -1 : event.key === Qt.Key_Down ? 1 : 0;
        if (!dx && !dy)
            return;
        event.accepted = true;
        var now = Date.now();
        if (event.isAutoRepeat && now - stepped < 140)
            return;
        stepped = now;
        step(dx, dy);
    }

    onPageChanged: {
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
        if (settled)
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
    // The cursor shows two frames after the page lands.
    Timer {
        id: land
        interval: 33
        onTriggered: grid.settled = true
    }

    Repeater {
        model: grid.pages

        Item {
            id: sheet

            required property int index
            readonly property bool near: Math.abs(index - grid.page) <= 1 || !grid.settled
            x: grid.originX + index * grid.pitchPage - grid.slide
            z: index === grid.page ? 1 : 0
            visible: x > -grid.pitchPage - Theme.dp(285) && x < grid.width

            Repeater {
                model: sheet.near ? grid.perPage : 0

                Tile {
                    required property int index
                    readonly property int slot: sheet.index * grid.perPage + index
                    x: Theme.dp(285) + (index % grid.cols) * grid.pitchX
                    // Icons past the five columns fade, where the next and last pages peek.
                    readonly property real across: (sheet.x + x - grid.originX + width / 2) / Theme.dp(1)
                    opacity: 1 - 0.55 * Math.max(0, Math.min(1, Math.max(395 - across, across - 1523) / 200))
                    linger: grid.settled
                    y: Theme.dp(138) + Math.floor(index / grid.cols) * grid.pitchY
                    game: grid.entries[slot] || null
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

    Cursor {
        z: 3
        visible: grid.active && grid.settled
        body: grid.currentTile ? grid.currentTile.body : Theme.dp(220)
        x: Math.round(grid.centreX - width / 2)
        y: Math.round(grid.centreY - height / 2)
    }

    NameBubble {
        id: bubble
        z: 4
        text: grid.active && grid.settled && grid.current ? grid.current.title : ""
        below: grid.row === 0
        bounds: grid.width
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
                    color: on ? Theme.dot : Theme.dotIdle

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

        Canvas {
            required property int modelData
            z: 2
            visible: grid.page + modelData >= 0 && grid.page + modelData < grid.pages
            x: grid.originX + Theme.dp(modelData < 0 ? -1 : 1696)
            y: Theme.dp(366)
            width: Theme.dp(225)
            height: Theme.dp(338)
            onWidthChanged: requestPaint()
            onPaint: {
                var c = getContext("2d");
                var w = width, h = height, r = Theme.dp(24);
                c.reset();
                if (modelData < 0) {
                    c.translate(w, 0);
                    c.scale(-1, 1);
                }
                c.beginPath();
                c.moveTo(r, r);
                c.arcTo(w - r, h / 2, r, h - r, r);
                c.arcTo(r, h - r, r, r, r);
                c.arcTo(r, r, w - r, h / 2, r);
                c.closePath();
                c.shadowColor = "rgba(40, 70, 70, 0.22)";
                c.shadowBlur = r;
                c.shadowOffsetY = r / 3;
                c.fillStyle = "rgba(255, 255, 255, 0.92)";
                c.fill();
                c.shadowColor = "transparent";
                c.lineWidth = Theme.dp(3);
                c.strokeStyle = "#dfe5e4";
                c.stroke();
            }
        }
    }
}
