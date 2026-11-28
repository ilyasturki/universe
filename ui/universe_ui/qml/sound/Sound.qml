pragma Singleton
import QtQuick

SoundPool {
    dir: Qt.resolvedUrl("../assets/sounds/")
    // The singleton outlives a switch to another look, whose folder is not ours.
    overrides: api && api.theme && api.theme.current === "reprise" ? api.theme.soundFiles : ({})
    // Restarting a playing SoundEffect rebuilds its pulse stream and clicks, so a burst spreads over voices.
    poolSizes: ({
            tick: 6,
            kbtick: 4,
            type: 6,
            backspace: 4,
            edge: 3,
            panel: 3,
            collection: 3,
            sort: 3,
            space: 2,
            enter: 3,
            cancel: 3,
            launch: 2,
            "favourite-on": 2,
            "favourite-off": 2
        })
    takes: ({
            tick: 3,
            type: 3
        })

    function tick() {
        play("tick");
    }
    function kbtick() {
        play("kbtick");
    }
    function panel() {
        play("panel");
    }
    function space() {
        play("space");
    }
    function enter() {
        play("enter");
    }
    function cancel() {
        play("cancel");
    }
    function edge() {
        play("edge");
    }
    function collection() {
        play("collection");
    }
    function sort() {
        play("sort");
    }
    function favourite(on) {
        play(on ? "favourite-on" : "favourite-off");
    }
    function launch() {
        play("launch");
    }
    function type() {
        play("type");
    }
    function backspace() {
        play("backspace");
    }
}
