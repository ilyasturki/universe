import QtQuick
import Universe
import "../core"
import "../sound"
import "../ui"
import "../../kit" as Kit
import "../../ui" as Base

FocusScope {
    id: grid

    // A JS array of games or groups, or a game proxy model.
    property var games: []
    property bool groups: false
    property int index: 0
    property bool escapesLeft: true
    // One more cell after the last game: the tile that adds one.
    property bool addTile: false
    readonly property bool listed: Array.isArray(games)
    readonly property int count: listed ? games.length : games ? games.count : 0
    readonly property int cells: count + (addTile ? 1 : 0)
    readonly property bool atAddTile: addTile && index === count
    readonly property var current: atAddTile ? null : listed ? (index >= 0 && index < games.length ? games[index] : null) : anchor.game
    readonly property bool cursorShown: activeFocus

    signal escapedLeft
    signal activated(int index)
    signal optionsRequested(int index)
    signal addRequested
    signal pointed

    readonly property int columns: 6
    // The width the grid may take; a narrower screen shrinks the capsules, never the column count.
    property real room: 0
    readonly property real gap: Math.round(tile * 0.27)
    readonly property real tile: room > 0 ? Math.min(Theme.dp(Theme.capWidth), Math.floor(room / (columns * 1.27 - 0.27))) : Theme.dp(Theme.capWidth)
    readonly property real tileHeight: groups ? tile : Math.round(tile * 1.5)
    readonly property real pitch: tile + gap
    readonly property real inset: Math.max(Theme.dp(Theme.ringRoom), Math.ceil((tileHeight / 2 + Theme.dp(Theme.ringGap) + Theme.dp(Theme.ringLine)) * Theme.capsuleGrow - tileHeight / 2))
    readonly property real cornerRadius: Theme.dp(Theme.radiusTile)
    readonly property real cellHeight: groups ? pitch + inset + Theme.dp(64) : tileHeight + Theme.dp(61)
    readonly property int lastRow: cells > 0 ? Math.floor((cells - 1) / columns) : 0

    implicitWidth: columns * pitch - gap

    function go(next) {
        index = Sound.stepped(index, next - index, cells);
    }
    function stepScreen(d) {
        index = Sound.paged(index, d, columns, Math.floor(grid.height / cellHeight), cells);
    }
    function point(i) {
        Sound.play("tick");
        index = i;
        if (!activeFocus)
            grid.pointed();
        forceActiveFocus();
    }

    Keys.onRightPressed: index % columns === columns - 1 || index === cells - 1 ? Sound.play("edge") : go(index + 1)
    Keys.onLeftPressed: {
        if (index % columns !== 0) {
            go(index - 1);
        } else if (escapesLeft) {
            Sound.play("tick");
            grid.escapedLeft();
        } else {
            Sound.play("edge");
        }
    }
    Keys.onDownPressed: Math.floor(index / columns) < lastRow ? go(Math.min(index + columns, cells - 1)) : Sound.play("edge")
    Keys.onUpPressed: index >= columns ? go(index - columns) : Sound.play("edge")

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
            if (atAddTile) {
                Sound.play("ok");
                grid.addRequested();
            } else if (current) {
                Sound.play("ok");
                grid.activated(index);
            } else {
                Sound.play("edge");
            }
        } else if (api.keys.isMenu(event) && !groups) {
            event.accepted = true;
            if (current) {
                Sound.play("ok");
                grid.optionsRequested(index);
            } else {
                Sound.play("edge");
            }
        }
    }

    onCountChanged: {
        // `cells` still holds the old count here.
        index = Math.min(index, Math.max(0, count + (addTile ? 1 : 0) - 1));
        view.scrollToCurrent();
    }
    onIndexChanged: {
        view.scrollToCurrent();
        if (listed && !groups)
            heldId = current ? current.id : "";
    }

    GameAnchor {
        id: anchor
        model: grid.listed ? null : grid.games
        index: grid.atAddTile ? -1 : grid.index
        onMoved: function (next) {
            grid.index = next;
        }
    }

    property string heldId: ""
    onGamesChanged: {
        if (listed)
            hold(heldId);
        Qt.callLater(view.land);
    }

    Connections {
        target: grid.listed ? null : grid.games
        function onCountChanged() {
            Qt.callLater(view.land);
        }
    }

    function hold(id) {
        if (!listed) {
            anchor.hold(id);
            return;
        }
        var i = games.findIndex(function (g) {
            return g.id === id;
        });
        if (i >= 0)
            index = i;
    }

    Connections {
        target: api.universe
        function onSessionEnded(sessionId, id, duration) {
            grid.hold(id);
        }
    }
    onHeightChanged: view.scrollToCurrent()

    Label {
        anchors.centerIn: parent
        anchors.verticalCenterOffset: -Theme.dp(60)
        width: parent.width - Theme.dp(200)
        visible: grid.count === 0
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        text: grid.groups ? "Collections gather your games: your favourites, each platform, each tag you give a game." : grid.addTile && api.allGames.count === 0 ? "Nothing in the library yet. Add a file on this machine, a store's games, or your Lutris library." : "No games match."
        lineHeight: 1.3
    }

    GridView {
        id: view

        anchors.fill: parent
        anchors.margins: -grid.inset
        // GridView floors its width into whole cells, the last one's trailing gap included.
        anchors.rightMargin: -grid.inset - grid.gap
        model: grid.games
        cellWidth: grid.pitch
        cellHeight: grid.cellHeight
        leftMargin: grid.inset
        rightMargin: grid.inset
        topMargin: grid.inset
        bottomMargin: grid.inset
        interactive: false
        keyNavigationEnabled: false
        highlightFollowsCurrentItem: false
        clip: true
        cacheBuffer: grid.cellHeight * 2

        function rowBottom() {
            return grid.tileHeight + grid.inset * 2;
        }

        function scrollToCurrent() {
            if (height <= 0 || grid.cells === 0)
                return;
            var rowTop = originY + Math.floor(grid.index / grid.columns) * cellHeight;
            Theme.reveal(view, rowTop - grid.inset, rowTop + rowBottom(), height);
        }
        onOriginYChanged: scrollToCurrent()

        // A view whose model is reset goes back to its top at its next layout.
        function land() {
            forceLayout();
            scrollEase.enabled = false;
            scrollToCurrent();
            scrollEase.enabled = true;
        }

        Behavior on contentY {
            id: scrollEase
            Ease {}
        }

        // Room for the add tile, drawn outside the delegates, when it starts a row.
        footer: Item {
            width: 1
            height: grid.addTile && grid.count % grid.columns === 0 ? grid.cellHeight : 0
        }

        Item {
            id: addCell
            objectName: "addCell"
            parent: view.contentItem

            readonly property bool focused: grid.cursorShown && grid.atAddTile

            visible: grid.addTile
            x: (grid.count % grid.columns) * grid.pitch
            y: view.originY + Math.floor(grid.count / grid.columns) * grid.cellHeight
            width: grid.tile
            height: grid.tileHeight
            z: focused ? 2 : 1
            scale: focused ? Theme.capsuleGrow : 1

            Behavior on scale {
                Ease {}
            }

            Rectangle {
                id: addFace
                anchors.fill: parent
                radius: grid.cornerRadius
                color: Theme.slot
            }

            Glyph {
                anchors.centerIn: parent
                width: Theme.dp(96)
                height: width
                kind: "plus"
                tint: Theme.barGrey
                stroke: 1.6
            }

            FocusOutline {
                target: addFace
                cornerRadius: addFace.radius
                shown: addCell.focused
            }

            Kit.Touch {
                current: addCell.focused
                onPicked: grid.point(grid.count)
            }
        }

        delegate: Item {
            id: cell

            readonly property bool focused: grid.cursorShown && index === grid.index
            readonly property var entry: modelData

            width: view.cellWidth
            height: view.cellHeight
            // The ring reaches over the neighbours, which are later siblings.
            z: focused ? 2 : 1

            Loader {
                active: !grid.groups
                width: grid.tile
                height: grid.tileHeight
                scale: cell.focused ? Theme.capsuleGrow : 1
                Behavior on scale {
                    NumberAnimation {
                        duration: cell.focused ? Theme.durCardGrow : Theme.durCardShrink
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Theme.curveOut
                    }
                }
                sourceComponent: Tile {
                    cornerRadius: grid.cornerRadius
                    game: cell.entry
                    focused: cell.focused
                }
            }

            Item {
                id: mosaic
                visible: grid.groups
                width: grid.tile
                height: grid.tile

                Rectangle {
                    id: mosaicBase
                    anchors.fill: parent
                    radius: grid.cornerRadius
                    color: Theme.slot
                }

                Grid {
                    anchors.fill: parent
                    anchors.margins: Theme.dp(8)
                    columns: 2
                    spacing: Theme.dp(6)

                    Repeater {
                        model: grid.groups ? 4 : 0

                        Tile {
                            readonly property var list: grid.groups && cell.entry ? cell.entry.games : []
                            width: (mosaic.width - Theme.dp(16) - Theme.dp(6)) / 2
                            height: width
                            cornerRadius: Theme.dp(5)
                            game: index < list.length ? list[index] : null
                            outlineShown: false
                            opacity: index < list.length ? 1.0 : 0.0
                        }
                    }
                }

                FocusOutline {
                    target: mosaicBase
                    cornerRadius: mosaicBase.radius
                    shown: cell.focused && grid.groups
                }
            }

            Column {
                visible: grid.groups
                anchors.top: mosaic.bottom
                anchors.topMargin: grid.inset + Theme.dp(4)
                width: grid.tile
                spacing: Theme.dp(2)

                Label {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: grid.groups && cell.entry ? cell.entry.name : ""
                    color: cell.focused ? Theme.accent : Theme.text
                    elide: Text.ElideRight
                    fontSizeMode: Text.HorizontalFit
                    minimumPixelSize: Theme.dp(14)
                    font.pixelSize: Theme.sp(Theme.fontSmall)
                }

                Label {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: grid.groups && cell.entry ? cell.entry.count + (cell.entry.count === 1 ? " game" : " games") : ""
                    color: Theme.textSecondary
                    font.pixelSize: Theme.sp(Theme.fontTiny)
                }
            }

            Kit.Touch {
                anchors.fill: undefined
                width: grid.tile
                height: grid.groups ? view.cellHeight - grid.gap : grid.tileHeight
                current: cell.focused
                // Groups have no options: + there is HOME.
                menu: !grid.groups
                onPicked: grid.point(index)
            }
        }
    }

    Kit.Swipe {
        flickable: view
        ease: scrollEase
    }

    Base.WheelKeys {
        enabled: grid.activeFocus
    }

    Scrollbar {
        x: grid.width + Theme.dp(40)
        height: grid.height
        flickable: view
    }
}
