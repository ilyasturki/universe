import QtQuick
import "../core"
import "../sound"
import "../../kit" as Kit

FocusScope {
    id: grid

    property var model: []
    property int columns: 3
    property real cellWidth: 0
    property real cellHeight: 0
    property real gap: 0
    property int index: 0
    property Component delegate: null
    readonly property int count: model.length
    readonly property int lastRow: count > 0 ? Math.floor((count - 1) / columns) : 0
    readonly property real room: Theme.dp(Theme.ringRoom)
    readonly property real pitchY: cellHeight + gap

    signal escapedLeft
    signal activated
    signal optionsRequested
    signal pointed

    width: columns * cellWidth + (columns - 1) * gap

    function move(d) {
        index = Sound.stepped(index, d, count);
    }
    function stepScreen(d) {
        index = Sound.paged(index, d, columns, Math.floor(grid.height / pitchY), count);
    }
    function point(i) {
        Sound.play("tick");
        index = i;
        if (!activeFocus)
            grid.pointed();
        forceActiveFocus();
    }

    function scrollToCurrent() {
        if (view.height <= 0)
            return;
        var top = Math.floor(index / columns) * pitchY;
        Theme.reveal(view, top, top + cellHeight, view.height);
    }

    // A view handed a new model goes back to its top: this one stays where it was, or where it was easing to.
    function place() {
        var y = scrollMove.running ? scrollEase.targetValue : view.contentY;
        view.model = model;
        scrollEase.enabled = false;
        view.contentY = y;
        scrollEase.enabled = true;
        scrollToCurrent();
    }

    onModelChanged: place()
    Component.onCompleted: view.model = model

    onCountChanged: {
        if (index >= count)
            index = Math.max(0, count - 1);
        scrollToCurrent();
    }
    onIndexChanged: scrollToCurrent()

    Keys.onLeftPressed: {
        if (index % columns === 0) {
            Sound.play("tick");
            grid.escapedLeft();
        } else {
            move(-1);
        }
    }
    Keys.onRightPressed: move(1)
    Keys.onUpPressed: index >= columns ? move(-columns) : Sound.play("edge")
    Keys.onDownPressed: Math.floor(index / columns) < lastRow ? move(Math.min(columns, count - 1 - index)) : Sound.play("edge")

    Keys.onPressed: function (event) {
        var screen = api.keys.isScreenUp(event) ? -1 : api.keys.isScreenDown(event) ? 1 : 0;
        if (screen) {
            event.accepted = true;
            stepScreen(screen);
            return;
        }
        if (event.isAutoRepeat)
            return;
        if (api.keys.isAccept(event)) {
            event.accepted = true;
            grid.activated();
        } else if (api.keys.isMenu(event)) {
            event.accepted = true;
            grid.optionsRequested();
        }
    }

    // The ring's room around the cards: the view shows rows that far past its edges, and this frame clips there.
    Item {
        anchors.fill: parent
        anchors.margins: -grid.room
        clip: true

        // No cache past the room: a card built out of sight would queue its picture ahead of those in sight (Qt decodes the last asked first).
        GridView {
            id: view

            x: grid.room
            y: grid.room
            // A whole pitch per column, the last gap included: the view counts its columns from its width.
            width: grid.columns * (grid.cellWidth + grid.gap)
            height: grid.height
            cellWidth: grid.cellWidth + grid.gap
            cellHeight: grid.pitchY
            displayMarginBeginning: grid.room
            displayMarginEnd: grid.room
            cacheBuffer: 0
            interactive: false
            keyNavigationEnabled: false
            highlightFollowsCurrentItem: false
            currentIndex: -1

            Behavior on contentY {
                id: scrollEase
                Ease {
                    id: scrollMove
                }
            }

            delegate: Loader {
                readonly property var entry: modelData
                readonly property bool focused: grid.activeFocus && index === grid.index

                width: grid.cellWidth
                height: grid.cellHeight
                z: focused ? 2 : 1
                sourceComponent: grid.delegate

                Kit.Touch {
                    current: parent.focused
                    menu: true
                    onPicked: grid.point(index)
                }
            }
        }

        Kit.Swipe {
            flickable: view
            ease: scrollEase
        }
    }

    Scrollbar {
        anchors.right: parent.right
        anchors.rightMargin: -Theme.dp(96)
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        flickable: view
    }
}
