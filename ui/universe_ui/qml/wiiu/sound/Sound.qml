pragma Singleton
import QtQuick
import "../../sound" as Base

Base.SoundPool {
    dir: Qt.resolvedUrl("../assets/sounds/")
    // The singleton outlives a switch to another look, whose folder is not ours.
    overrides: api && api.theme && api.theme.current === "wiiu" ? api.theme.soundFiles : ({})
    poolSizes: ({
            tick: 4,
            "tick-tile": 4,
            "tick-side": 4,
            edge: 3,
            ok: 2,
            back: 2,
            open: 1,
            tab: 2,
            select: 2,
            deselect: 2,
            type: 4,
            page: 1,
            swap: 1,
            "folder-open": 1,
            "folder-close": 1,
            pickup: 1,
            drop: 1,
            home: 1,
            launch: 1
        })
}
