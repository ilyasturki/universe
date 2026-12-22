import QtMultimedia
import QtQuick

// A look's own track, looped quietly on its HOME: silent over a game, a page or a question, and with the setting off
// (`api.theme.homeMusic`), which the look's Settings offers.
MediaPlayer {
    id: music

    objectName: "homeMusic"

    required property Item shell
    required property url track

    readonly property bool musicEnabled: api.theme.homeMusic
    // Qt needs an audio renderer to advance an audio-only stream.
    readonly property bool shouldPlay: musicEnabled && (audioOutput !== null || audioBufferOutput !== null) && shell.started && shell.onHome && shell.homePage.visible && shell.homePage.activeFocus && !shell.modal && !api.boot.running && api.focus.active && shell.Window.active && shell.Window.visibility !== Window.Hidden && shell.Window.visibility !== Window.Minimized && api.home.shown === "launcher" && !api.home.open && !api.home.loading && !api.home.pending
    readonly property MediaDevices devices: MediaDevices {}
    readonly property AudioOutput sound: AudioOutput {
        device: music.devices.defaultAudioOutput
        volume: 0.28
        muted: !music.shouldPlay || api.home.muted
    }

    loops: MediaPlayer.Infinite
    audioOutput: devices.audioOutputs.length > 0 ? sound : null

    function syncPlayback() {
        if (!musicEnabled)
            source = "";
        else if (shouldPlay) {
            if (source.toString() === "")
                source = track;
            else if (mediaStatus !== MediaPlayer.LoadingMedia)
                play();
        } else if (playbackState === MediaPlayer.PlayingState)
            pause();
    }

    onMusicEnabledChanged: syncPlayback()
    onShouldPlayChanged: syncPlayback()
    onMediaStatusChanged: {
        if (mediaStatus === MediaPlayer.LoadedMedia)
            syncPlayback();
    }
}
