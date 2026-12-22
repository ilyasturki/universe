import QtQuick
import "../core"

// A drilled column of the cross whose cursor stays on its key when the rows reload.
XColumn {
    id: column

    property var list: []

    anchorX: Theme.dp(640)
    stepY: Theme.dp(Theme.gameStep)
    aboveY: Theme.dp(330)

    onListChanged: {
        var key = current ? current.key : "";
        entries = list;
        var at = list.findIndex(function (e) {
            return e.key === key;
        });
        if (at >= 0)
            jumpTo(at);
        else if (index >= count)
            jumpTo(count - 1);
    }
}
