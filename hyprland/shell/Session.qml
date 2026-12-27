pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland

// Which overlay is open, and on which monitor.
Singleton {
    id: root

    // "", "overview", "launchpad" or "spotlight"
    property string mode: ""
    property string query: ""
    // What is on screen: the overview stays until its windows are back in place.
    property string shown: ""
    onModeChanged: if (mode) shown = mode; else if (shown !== "overview") shown = ""
    onProgressChanged: if (progress === 0 && !mode) shown = ""
    readonly property var monitor: Hyprland.focusedMonitor

    // Runs to 1 while an overlay opens and back to 0 when it closes. The
    // overview waits until it has a picture of every window, so that its
    // windows start out exactly over the real ones.
    property bool ready: true
    property real progress: mode !== "" && ready ? 1 : 0
    Behavior on progress { NumberAnimation { duration: 340; easing.type: Easing.OutCubic } }
    Timer { running: !root.ready; interval: 150; onTriggered: root.ready = true }

    function open(next: string, text = ""): void {
        Hyprland.refreshToplevels();
        if (next === "overview" && progress === 0) ready = false;
        query = text;
        mode = next;
    }
    function close(): void { mode = ""; query = ""; ready = true; }
    function toggle(next: string): void { mode === next ? close() : open(next); }

    // Detached into its own scope, so restarting the shell keeps apps alive.
    function run(command: var): void {
        Quickshell.execDetached(["systemd-run", "--user", "--scope", "--collect", "--quiet", "--", ...command]);
    }
    function dispatch(lua: string): void { Hyprland.dispatch(lua); }
}
