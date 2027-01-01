pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// The system's dark style: apps follow it, and so do the window controls.
Singleton {
    id: root
    readonly property string key: "/org/gnome/desktop/interface/color-scheme"
    property bool dark: false
    function toggle(): void { Quickshell.execDetached(["dconf", "write", key, dark ? "'prefer-light'" : "'prefer-dark'"]); }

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
