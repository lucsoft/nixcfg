pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Services.Pipewire

// The default output.
Singleton {
    id: root
    readonly property var sink: Pipewire.defaultAudioSink
    readonly property real volume: sink?.audio?.volume ?? 0
    readonly property bool muted: sink?.audio?.muted ?? false
    readonly property string icon: muted || volume === 0 ? "audio-volume-muted-symbolic" : volume < 0.34 ? "audio-volume-low-symbolic"
        : volume < 0.67 ? "audio-volume-medium-symbolic" : "audio-volume-high-symbolic"
    signal changed()

    // A new output reports its volume once, which is not a change.
    property bool settled: false
    onSinkChanged: { settled = false; settle.restart(); }
    onVolumeChanged: if (settled) changed()
    onMutedChanged: if (settled) changed()
    Timer { id: settle; running: true; interval: 1000; onTriggered: root.settled = true }
    PwObjectTracker { objects: [root.sink] }

    function step(by: real): void {
        if (sink?.audio) sink.audio.volume = Math.max(0, Math.min(1, volume + by));
    }
}
