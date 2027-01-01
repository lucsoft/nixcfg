pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

// The system's light or dark style: apps follow it, the window controls do, and
// so does this shell, with the glass hyprglass draws under it.
Singleton {
    id: root
    readonly property string key: "/org/gnome/desktop/interface/color-scheme"
    property bool dark: true
    function toggle(): void { Quickshell.execDetached(["dconf", "write", key, dark ? "'prefer-light'" : "'prefer-dark'"]); }

    function tell(): void {
        Quickshell.execDetached(["hyprctl", "eval", `hl.plugin.hyprglass.config({ default_theme = "${dark ? "dark" : "light"}" })`]);
    }
    onDarkChanged: tell()
    // A reload of Hyprland's config sets it back to dark.
    Connections { target: Hyprland; function onRawEvent(event: HyprlandEvent): void { if (event.name === "configreloaded") root.tell(); } }

    Process {
        id: read
        running: true
        command: ["dconf", "read", root.key]
        stdout: StdioCollector { onStreamFinished: root.dark = text.includes("prefer-dark") }
    }
    Process {
        running: true
        command: ["dconf", "watch", root.key]
        stdout: SplitParser { onRead: read.running = true }
    }
}
