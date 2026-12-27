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
    readonly property var monitor: Hyprland.focusedMonitor

    function open(next: string, text = ""): void {
        Hyprland.refreshToplevels();
        query = text;
        mode = next;
    }
    function close(): void { mode = ""; query = ""; }
    function toggle(next: string): void { mode === next ? close() : open(next); }

    // Detached into its own scope, so restarting the shell keeps apps alive.
    function run(command: var): void {
        Quickshell.execDetached(["systemd-run", "--user", "--scope", "--collect", "--quiet", "--", ...command]);
    }
    function dispatch(lua: string): void { Hyprland.dispatch(lua); }
}
