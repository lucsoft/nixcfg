pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland

// Which overlay and which panel are open, and on which monitor.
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

    // What has dropped down from the menu bar, over the overlay or without one:
    // "", "control", "wifi", "sound" or "tray", and where its icon is. "app" is
    // the menu of a window, AppMenu.qml.
    property string panel: ""
    property string panelShown: ""
    property real panelX: 0
    property real panelProgress: panel !== "" ? 1 : 0
    Behavior on panelProgress { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
    onPanelChanged: if (panel) panelShown = panel
    onPanelProgressChanged: if (panelProgress === 0 && !panel) panelShown = ""
    function drop(next: string, x: real): void {
        if (panel === next) { closePanel(); return; }
        panelX = x;
        panel = next;
    }
    function closePanel(): void { panel = ""; }

    // Whose menu "tray" shows.
    property var tray: null
    function menu(item: var, x: real): void {
        const again = panel === "tray" && tray !== item;
        tray = item;
        if (again) panelX = x; else drop("tray", x);
    }

    // The screen whose menu bar the pointer has called out. It goes a moment
    // after the pointer has left both the corner and the bar.
    property var peeking: null
    Timer { id: leave; interval: 400; onTriggered: root.peeking = null }
    function peek(screen: var, inside: bool): void {
        if (inside) { leave.stop(); peeking = screen; }
        else if (peeking === screen) leave.restart();
    }

    // Runs to 1 while an overlay opens and back to 0 when it closes. The
    // overview waits until it has a picture of every window, so that its
    // windows start out exactly over the real ones.
    property bool ready: true
    property real progress: mode !== "" && ready ? 1 : 0
    Behavior on progress { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
    Timer { running: !root.ready; interval: 150; onTriggered: root.ready = true }

    // Pressing Super already builds the overview, unseen, so that letting go
    // only has to start it. Super may turn into another shortcut instead.
    property bool prepared: false
    Timer { id: unused; interval: 800; onTriggered: root.prepared = false }
    function prepare(): void {
        if (shown || panelShown || prepared) return;
        Hyprland.refreshToplevels();
        ready = false;
        prepared = true;
        unused.restart();
    }

    function open(next: string, text = ""): void {
        Hyprland.refreshToplevels();
        if (next === "overview" && progress === 0 && !prepared) ready = false;
        query = text;
        panel = "";
        mode = next;
        prepared = false;
    }
    function close(): void { mode = ""; query = ""; panel = ""; ready = true; }
    function toggle(next: string): void { mode === next ? close() : open(next); }

    // Detached into its own scope, so restarting the shell keeps apps alive.
    function run(command: var): void {
        Quickshell.execDetached(["systemd-run", "--user", "--scope", "--collect", "--quiet", "--", ...command]);
    }
    // GNOME's settings refuse to start anywhere else.
    function settings(panel: string): void { run(["env", "XDG_CURRENT_DESKTOP=GNOME", "gnome-control-center", ...(panel ? [panel] : [])]); }
    function dispatch(lua: string): void { Hyprland.dispatch(lua); }
}
