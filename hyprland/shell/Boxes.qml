pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland

// Where the windows are, kept up to date while one is dragged.
Singleton {
    id: root
    // What glass-controls tells, newer than the last answer of Hyprland: address
    // to [x, y, width, height].
    property var moved: ({})
    // The special workspace open on each monitor, by name.
    property var special: ({})

    function on(monitor: var): var {
        const boxes = [];
        for (const window of Hyprland.toplevels.values) {
            const info = window.lastIpcObject;
            if (!info?.at || !info.mapped || info.hidden) continue;
            if (info.pinned ? window.monitor !== monitor
                : window.workspace !== monitor?.activeWorkspace && !(window.workspace && window.workspace.name === special[monitor?.name])) continue;
            const [x, y, width, height] = moved[window.address] || [...info.at, ...info.size];
            boxes.push(Qt.rect(x - monitor.x, y - monitor.y, width, height));
        }
        return boxes;
    }

    Component.onCompleted: Hyprland.refreshToplevels()
    // A little later: a window that has just opened may still be put elsewhere.
    Timer { id: ask; interval: 60; onTriggered: Hyprland.refreshToplevels() }
    Connections {
        target: Hyprland
        function onRawEvent(event: HyprlandEvent): void {
            const data = event.data;
            switch (event.name) {
            case "glasswindow": {
                const [address, ...box] = data.split(",");
                root.moved = Object.assign({}, root.moved, { [address]: box.map(Number) });
                return;
            }
            case "activespecial": {
                const at = data.lastIndexOf(",");
                root.special = Object.assign({}, root.special, { [data.slice(at + 1)]: data.slice(0, at) });
                break;
            }
            case "closewindow": {
                const rest = Object.assign({}, root.moved);
                delete rest[data];
                root.moved = rest;
                break;
            }
            case "changefloatingmode": case "openwindow": case "movewindowv2": case "fullscreen": case "pin": case "workspacev2": case "configreloaded": break;
            default: return;
            }
            if (!ask.running) ask.start();
        }
    }
}
