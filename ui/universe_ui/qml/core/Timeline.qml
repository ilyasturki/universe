pragma Singleton
import QtQuick

// Media's rows as plain JS objects, once for every reader: filtering the property itself converts each row several times over.
QtObject {
    readonly property var rows: {
        var from = api.screens.media.rows, out = [];
        for (var i = 0; i < from.length; i++)
            out.push(from[i]);
        return out;
    }
}
