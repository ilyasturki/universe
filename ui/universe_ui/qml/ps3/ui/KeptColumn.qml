import QtQuick
import "../core"

// A drilled column of the cross whose cursor stays on its key when the rows reload.
XColumn {
    id: column

    property var list: []

    anchorX: Theme.dp(640)
    stepY: Theme.rowStep(Theme.gameStep)
    aboveY: Theme.dp(330)

    onListChanged: {
        var was = entries[index];
        var key = was ? was.key : "";
        var grew = list.length > entries.length;
        entries = list;
        // A cursor still on the column's own first pick follows it: games land one by one.
        var at = list.findIndex(function (e) {
            return grew && was && was.first === true ? e.first === true : e.key === key;
        });
        if (at >= 0)
            jumpTo(at);
        else if (index >= count)
            jumpTo(count - 1);
    }
}
