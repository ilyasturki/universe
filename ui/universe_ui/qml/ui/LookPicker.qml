import QtQuick

// The built-in looks as pictures, one to pick: the arrows move, A takes the one under the focus. A look's own page gives the colours, the unit and the room.
FocusScope {
    id: root

    property var looks: []
    property string current: ""
    property real unit: 1
    property real room: Infinity
    property color ink: "#ffffff"
    property color muted: "#aaaaaa"
    property color accent: "#5aa0ff"
    property string fontFamily: ""
    property int index: 0

    readonly property var rows: api.theme.themes.filter(function (t) {
        return root.looks.indexOf(t.id) >= 0;
    })
    readonly property real gap: unit * 28
    readonly property real labelRoom: metrics.height + unit * 20
    readonly property int columns: fit.columns
    readonly property var fit: {
        var best = {
            columns: 1,
            cell: 0,
            picture: 0
        };
        for (var c = 1; c <= rows.length; c++) {
            var lines = Math.ceil(rows.length / c);
            if (lines * c - rows.length > 1)
                continue;
            var wide = Math.min(unit * 300, (width - (c - 1) * gap) / c);
            var high = ((room - (lines - 1) * gap) / lines - labelRoom) / 0.625;
            var picture = Math.min(wide, high);
            if (picture >= best.picture)
                best = {
                    columns: c,
                    cell: wide,
                    picture: picture
                };
        }
        return best;
    }
    // One size for every name: the longest one's.
    readonly property real labelSize: rows.reduce(function (size, t) {
        return Math.min(size, metrics.font.pixelSize * fit.cell * 0.97 / metrics.advanceWidth(t.name + " ✓"));
    }, metrics.font.pixelSize)

    signal picked(string look)
    signal edge
    signal below

    function snap() {
        index = Math.max(0, looks.indexOf(current));
    }

    function step(by) {
        var line = Math.floor(index / columns);
        if (by === columns && line < Math.floor((rows.length - 1) / columns))
            index = Math.min(rows.length - 1, index + by);
        else if (by === columns)
            below();
        else if (index + by < 0 || index + by >= rows.length)
            edge();
        else
            index += by;
    }

    onCurrentChanged: snap()
    onLooksChanged: snap()

    implicitHeight: grid.height

    FontMetrics {
        id: metrics

        font.family: root.fontFamily
        font.weight: Font.Bold
        font.pixelSize: Math.max(1, root.unit * 28 * api.theme.textScale)
    }

    Grid {
        id: grid

        columns: root.columns
        spacing: root.gap
        anchors.horizontalCenter: parent.horizontalCenter

        Repeater {
            model: root.rows

            Item {
                id: cell

                readonly property bool here: modelData.id === root.current
                readonly property bool focused: root.activeFocus && index === root.index

                width: root.fit.cell
                height: picture.height + root.labelRoom
                objectName: "look-" + modelData.id

                Accessible.role: Accessible.RadioButton
                Accessible.name: modelData.name
                Accessible.description: here ? "Selected look" : "Press to use this look"
                Accessible.checked: here
                Accessible.focusable: true
                Accessible.onPressAction: root.picked(modelData.id)

                Loader {
                    id: picture

                    anchors.horizontalCenter: parent.horizontalCenter
                    source: modelData.picture
                    width: root.fit.picture
                    height: width * 0.625
                    scale: cell.focused ? 1.03 : 1
                    Behavior on scale {
                        NumberAnimation {
                            duration: 140
                            easing.type: Easing.OutCubic
                        }
                    }
                }

                Rectangle {
                    anchors.fill: picture
                    anchors.margins: -root.unit * 5
                    radius: root.unit * 18
                    color: "transparent"
                    border.width: root.unit * 4
                    border.color: cell.focused ? root.ink : cell.here ? root.accent : "transparent"
                }

                Text {
                    textFormat: Text.PlainText
                    anchors.top: picture.bottom
                    anchors.topMargin: root.unit * 20
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: modelData.name + (cell.here ? " ✓" : "")
                    color: cell.here || cell.focused ? root.ink : root.muted
                    font.family: root.fontFamily
                    font.weight: cell.here ? Font.Bold : Font.Normal
                    font.pixelSize: Math.max(1, root.labelSize)
                    elide: Text.ElideRight
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        root.index = index;
                        root.forceActiveFocus();
                        root.picked(modelData.id);
                    }
                }
            }
        }
    }

    Keys.onLeftPressed: step(-1)
    Keys.onRightPressed: step(1)
    Keys.onUpPressed: step(-columns)
    Keys.onDownPressed: step(columns)
    Keys.onPressed: function (event) {
        if (event.isAutoRepeat)
            return;
        if (api.keys.isAccept(event)) {
            event.accepted = true;
            root.picked(rows[index].id);
        }
    }
}
