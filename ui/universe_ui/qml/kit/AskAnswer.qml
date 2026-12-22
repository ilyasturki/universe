import QtQuick
import "AskText.js" as Ask

Column {
    id: root

    required property var skin
    required property real size
    property string text: ""
    property bool coming: false

    spacing: size * 0.5

    onTextChanged: fill()
    onComingChanged: fill()
    Component.onCompleted: fill()

    function fill() {
        var blocks = Ask.blocks(text, coming);
        while (model.count > blocks.length)
            model.remove(model.count - 1);
        for (var i = 0; i < blocks.length; i++) {
            var b = blocks[i];
            var row = {
                kind: b.kind,
                mark: b.mark,
                body: b.kind === "code" ? b.text : b.kind === "head" ? Ask.escaped(b.text) : Ask.inline(b.text, root.skin.strong),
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

    // The most of its height, up to `y`, that ends on a whole line or a whole row, never on a heading alone.
    function wholeTo(y) {
        var best = 0;
        for (var i = 0; i < drawn.count; i++) {
            var block = drawn.itemAt(i);
            if (!block || block.y >= y)
                break;
            var fits = block.wholeTo(y - block.y);
            if (fits > 0 && block.kind !== "head")
                best = block.y + fits;
        }
        return best;
    }

    ListModel {
        id: model
    }

    Repeater {
        id: drawn
        model: model

        Item {
            id: block

            required property string kind
            required property string mark
            required property string body
            required property string table

            readonly property real indent: kind === "item" ? root.size * (mark === "" ? 0.9 : 1.5) : kind === "quote" ? root.size * 0.9 : 0

            function wholeTo(y) {
                if (y >= height)
                    return height;
                if (kind === "table")
                    return grid.wholeTo(y);
                var text = kind === "code" ? lines : words;
                var tall = text.contentHeight / Math.max(1, text.lineCount);
                return text.y + tall * Math.max(0, Math.floor((y - text.y) / tall));
            }

            width: root.width
            height: kind === "table" ? grid.height : kind === "code" ? code.height : words.height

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
                visible: block.kind !== "table" && block.kind !== "code"
                text: visible ? block.body : ""
                textFormat: root.skin.rich ? Text.RichText : Text.StyledText
                wrapMode: Text.Wrap
                color: block.kind === "quote" ? root.skin.second : root.skin.text
                font.family: root.skin.face(block.body, block.kind === "head")
                font.weight: block.kind === "head" ? root.skin.boldWeight : root.skin.weight
                font.pixelSize: root.size
                lineHeight: root.skin.leading
            }

            Rectangle {
                id: code

                width: block.width
                height: lines.height + root.size
                visible: block.kind === "code"
                radius: root.size * 0.4
                color: root.skin.surface

                Text {
                    id: lines

                    x: root.size * 0.6
                    y: root.size * 0.5
                    width: parent.width - 2 * x
                    text: code.visible ? block.body : ""
                    textFormat: Text.PlainText
                    wrapMode: Text.Wrap
                    color: root.skin.text
                    font.family: "monospace"
                    font.pixelSize: Math.round(root.size * 0.82)
                }
            }

            AskTable {
                id: grid

                width: block.width
                visible: block.kind === "table"
                skin: root.skin
                size: root.size
                rows: block.table !== "" ? JSON.parse(block.table) : []
            }
        }
    }
}
