import QtQuick
import "AskText.js" as Ask

Column {
    id: root

    required property var skin
    required property real size
    property string text: ""

    spacing: size * 0.5

    onTextChanged: fill()
    Component.onCompleted: fill()

    function fill() {
        var blocks = Ask.blocks(text);
        while (model.count > blocks.length)
            model.remove(model.count - 1);
        for (var i = 0; i < blocks.length; i++) {
            var b = blocks[i];
            var row = {
                kind: b.kind,
                mark: b.mark,
                body: b.kind === "head" ? Ask.escaped(b.text) : Ask.inline(b.text, root.skin.strong),
                table: b.rows.length > 0 ? JSON.stringify(b.rows) : ""
            };
            if (i >= model.count)
                model.append(row);
            else
                for (var key in row)
                    if (model.get(i)[key] !== row[key])
                        model.setProperty(i, key, row[key]);
        }
    }

    ListModel {
        id: model
    }

    Repeater {
        model: model

        Item {
            id: block

            required property string kind
            required property string mark
            required property string body
            required property string table

            readonly property real indent: kind === "item" ? root.size * (mark === "" ? 0.9 : 1.5) : 0

            width: root.width
            height: kind === "table" ? grid.height : words.height

            Text {
                visible: block.kind === "item"
                text: block.mark !== "" ? block.mark : "•"
                color: root.skin.second
                font.family: root.skin.face("1", true)
                font.weight: root.skin.boldWeight
                font.pixelSize: root.size
                lineHeight: root.skin.leading
            }

            Text {
                id: words

                x: block.indent
                width: block.width - x
                visible: block.kind !== "table"
                text: block.body
                textFormat: root.skin.rich ? Text.RichText : Text.StyledText
                wrapMode: Text.Wrap
                color: root.skin.text
                font.family: root.skin.face(block.body, block.kind === "head")
                font.weight: block.kind === "head" ? root.skin.boldWeight : root.skin.weight
                font.pixelSize: root.size
                lineHeight: root.skin.leading
            }

            Column {
                id: grid

                readonly property var rows: block.table !== "" ? JSON.parse(block.table) : []
                // Each column as wide as its longest cell asks, a long one taking no more than three short ones.
                readonly property var shares: {
                    var longest = [];
                    rows.forEach(cells => cells.forEach((cell, i) => longest[i] = Math.max(longest[i] || 8, Math.min(24, cell.length))));
                    var all = longest.reduce((a, b) => a + b, 0);
                    return longest.map(n => n / all);
                }

                width: block.width
                visible: block.kind === "table"

                Repeater {
                    model: grid.rows

                    Item {
                        id: line

                        required property var modelData
                        required property int index

                        width: grid.width
                        height: Math.ceil(row.height + root.size * 0.7)

                        Rectangle {
                            width: parent.width
                            height: Math.max(1, Math.round(root.size / 14))
                            visible: line.index > 0
                            color: Qt.alpha(root.skin.second, 0.3)
                        }

                        Row {
                            id: row

                            anchors.verticalCenter: parent.verticalCenter
                            spacing: root.size * 0.6

                            Repeater {
                                model: line.modelData

                                Text {
                                    required property string modelData
                                    required property int index

                                    width: (grid.width - row.spacing * (grid.shares.length - 1)) * (grid.shares[index] || 0)
                                    text: Ask.inline(modelData, root.skin.strong)
                                    textFormat: root.skin.rich ? Text.RichText : Text.StyledText
                                    wrapMode: Text.Wrap
                                    color: line.index === 0 ? root.skin.second : root.skin.text
                                    font.family: root.skin.face(modelData, line.index === 0)
                                    font.weight: line.index === 0 ? root.skin.boldWeight : root.skin.weight
                                    font.pixelSize: Math.round(root.size * 0.88)
                                    lineHeight: root.skin.leading * 0.96
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
