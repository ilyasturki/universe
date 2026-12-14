import QtQuick

// The three looks as pictures, one to pick: Left and Right move, A takes the one under the focus. A look's own page gives the colours and the unit.
FocusScope {
    id: root

    property var looks: []
    property string current: ""
    property real unit: 1
    property color ink: "#ffffff"
    property color muted: "#aaaaaa"
    property color accent: "#5aa0ff"
    property string fontFamily: ""
    property int index: 0

    signal picked(string look)
    signal edge

    function names(look) {
        return look === "switch2" ? "Switch 2" : look === "ps5" ? "PS5" : "Universe";
    }

    function snap() {
        index = Math.max(0, looks.indexOf(current));
    }

    onCurrentChanged: snap()
    onLooksChanged: snap()

    implicitHeight: row.height

    Row {
        id: row

        spacing: root.unit * 28
        anchors.horizontalCenter: parent.horizontalCenter

        Repeater {
            model: root.looks

            Item {
                id: cell

                readonly property bool here: modelData === root.current
                readonly property bool focused: root.activeFocus && index === root.index

                width: root.unit * 300
                height: picture.height + label.height + root.unit * 20
                objectName: "look-" + modelData

                Accessible.role: Accessible.RadioButton
                Accessible.name: root.names(modelData)
                Accessible.description: here ? "Selected look" : "Press to use this look"
                Accessible.checked: here
                Accessible.focusable: true
                Accessible.onPressAction: root.picked(modelData)

                LookPicture {
                    id: picture

                    look: modelData
                    width: parent.width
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
                    id: label

                    anchors.top: picture.bottom
                    anchors.topMargin: root.unit * 20
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: root.names(modelData) + (cell.here ? " ✓" : "")
                    color: cell.here || cell.focused ? root.ink : root.muted
                    font.family: root.fontFamily
                    font.weight: cell.here ? Font.Bold : Font.Normal
                    font.pixelSize: root.unit * 28
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        root.index = index;
                        root.forceActiveFocus();
                        root.picked(modelData);
                    }
                }
            }
        }
    }

    Keys.onLeftPressed: {
        if (index > 0)
            index--;
        else
            root.edge();
    }
    Keys.onRightPressed: {
        if (index < looks.length - 1)
            index++;
        else
            root.edge();
    }
    Keys.onPressed: function (event) {
        if (event.isAutoRepeat)
            return;
        if (api.keys.isAccept(event)) {
            event.accepted = true;
            root.picked(looks[index]);
        }
    }
}
