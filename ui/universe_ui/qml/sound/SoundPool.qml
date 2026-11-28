import QtQuick
import QtMultimedia

QtObject {
    id: s

    property url dir
    property var poolSizes: ({})
    // {name: n}: the voices of name play name.wav, name-2.wav… name-n.wav in turn, so a run of moves isn't one sample.
    property var takes: ({})
    property Component voice: Component {
        SoundEffect {}
    }
    readonly property var voices: ({})
    readonly property var lastPlayed: ({})
    readonly property var nextVoice: ({})

    // {name: url} played in place of dir's name.wav
    property var overrides: ({})
    // Each theme switch hands a fresh but equal {}: only another folder rebuilds the voices.
    property string applied: "{}"

    onOverridesChanged: {
        var now = JSON.stringify(overrides || {});
        if (now === applied)
            return;
        applied = now;
        if (Object.keys(voices).length === 0)
            return;
        for (var name in voices) {
            voices[name].forEach(function (v) {
                v.fx.destroy();
            });
            delete voices[name];
        }
        preload();
    }

    function preload() {
        // The singleton outlives the tree: a theme switch back calls this again.
        if (Object.keys(voices).length > 0)
            return;
        for (var name in poolSizes) {
            var pool = [];
            for (var i = 0; i < poolSizes[name]; i++) {
                var take = i % (takes[name] || 1);
                var file = take ? name + "-" + (take + 1) : name;
                pool.push({
                    fx: voice.createObject(s, {
                        source: overrides[file] || overrides[name] || dir + file + ".wav"
                    }),
                    at: 0
                });
            }
            voices[name] = pool;
        }
    }

    function stepped(i, d, n, tick) {
        var next = Math.max(0, Math.min(n - 1, i + d));
        play(next === i ? "edge" : tick || "tick");
        return next;
    }

    function paged(i, d, columns, rows, n) {
        if (n <= 0)
            return i;
        var lastRow = Math.floor((n - 1) / columns);
        var row = Math.max(0, Math.min(lastRow, Math.floor(i / columns) + d * Math.max(1, rows)));
        var next = Math.min(n - 1, row * columns + i % columns);
        play(next === i ? "edge" : "tick");
        return next;
    }

    function play(name) {
        var now = Date.now();
        if (now - (lastPlayed[name] || 0) < 15)
            return;
        lastPlayed[name] = now;
        var pool = voices[name];
        if (!pool)
            return;
        var start = nextVoice[name] || 0;
        var pick = start;
        for (var k = 0; k < pool.length; k++) {
            var i = (start + k) % pool.length;
            if (!pool[i].fx.playing) {
                pick = i;
                break;
            }
            if (pool[i].at < pool[pick].at)
                pick = i;
        }
        nextVoice[name] = (pick + 1) % pool.length;
        pick = pool[pick];
        pick.at = now;
        if (pick.fx.status === SoundEffect.Ready)
            pick.fx.play();
    }
}
