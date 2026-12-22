import QtQuick
import "AskText.js" as Ask

// A table whose columns are too narrow for their words is told as a list: one block a row, each cell after its column's name.
Column {
    id: root

    required property var skin
    required property real size
    property var rows: []

    readonly property real gap: size * 0.6
    readonly property var needs: {
        var least = [], most = [];
        rows.forEach((cells, r) => cells.forEach((cell, i) => {
                var said = cell.replace(/\*\*|`|~~/g, "");
                var full = Math.ceil(measure(said, r === 0)) + 2;
                var word = Math.max.apply(null, said.split(/\s+/).map(w => Math.ceil(measure(w, r === 0)) + 2));
                most[i] = Math.max(most[i] || 0, full);
                least[i] = Math.max(least[i] || 0, word, Math.min(full, size * 4.5));
            }));
        return {
            least: least,
            most: most
        };
    }
    readonly property real spare: width - gap * (needs.least.length - 1) - needs.least.reduce((a, b) => a + b, 0)
    readonly property bool told: spare < 0
    readonly property var columns: {
        var wants = needs.most.map((m, i) => m - needs.least[i]);
        var all = Math.max(1, wants.reduce((a, b) => a + b, 0));
        return needs.least.map((l, i) => l + Math.max(0, spare) * (wants[i] / all));
    }

    function measure(words, head) {
        return (head ? strong : plain).advanceWidth(words);
    }

    function wholeTo(y) {
        var best = 0;
        for (var i = 0; i < lines.count; i++) {
            var line = lines.itemAt(i);
            if (line && line.visible && line.index > 0 && line.y + line.height <= y)
                best = line.y + line.height;
        }
        return best;
    }

    objectName: "askTable"

    FontMetrics {
        id: plain
        font.family: root.skin.face("a", false)
        font.weight: root.skin.weight
        font.pixelSize: Math.round(root.size * 0.88)
    }
    FontMetrics {
        id: strong
        font.family: root.skin.face("a", true)
        font.weight: root.skin.boldWeight
        font.pixelSize: Math.round(root.size * 0.88)
    }

    component Cell: Text {
        property string said: ""
        property bool strong: false

        text: Ask.inline(said, root.skin.strong)
        textFormat: root.skin.rich ? Text.RichText : Text.StyledText
        wrapMode: Text.Wrap
        color: root.skin.text
        font.family: root.skin.face(said, strong)
        font.weight: strong ? root.skin.boldWeight : root.skin.weight
        font.pixelSize: Math.round(root.size * 0.88)
        lineHeight: root.skin.leading * 0.96
    }

    Repeater {
        id: lines
        model: root.rows

        Item {
            id: line
            objectName: "askRow"

            required property var modelData
            required property int index

            width: root.width
            height: root.told && index === 0 ? 0 : Math.ceil((root.told ? told.height : row.height) + root.size * 0.7)
            visible: height > 0

            Rectangle {
                width: parent.width
                height: Math.max(1, Math.round(root.size / 14))
                visible: line.index > (root.told ? 1 : 0)
                color: Qt.alpha(root.skin.second, 0.3)
            }

            Row {
                id: row

                anchors.verticalCenter: parent.verticalCenter
                visible: !root.told
                spacing: root.gap

                Repeater {
                    model: root.told ? [] : line.modelData

                    Cell {
                        required property string modelData
                        required property int index

                        objectName: "askCell"
                        width: root.columns[index] || 0
                        said: modelData
                        strong: line.index === 0
                        color: strong ? root.skin.second : root.skin.text
                    }
                }
            }

            Column {
                id: told

                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                visible: root.told
                spacing: root.size * 0.2

                Repeater {
                    model: root.told && line.index > 0 ? line.modelData : []

                    Cell {
                        required property string modelData
                        required property int index

                        readonly property string column: index > 0 ? root.rows[0][index] || "" : ""

                        objectName: "askCell"
                        width: told.width
                        visible: modelData !== ""
                        said: modelData
                        text: (column !== "" ? "<font color=\"" + root.skin.second + "\">" + Ask.inline(column, root.skin.strong) + "</font>&nbsp; " : "") + Ask.inline(said, root.skin.strong)
                        strong: index === 0
                    }
                }
            }
        }
    }
}
