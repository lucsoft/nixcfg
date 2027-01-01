pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

// The menu of the focused window: where it is, what it has, and which part is
// open. app-menu.js reads it, controls/app-menu.cpp tells when it is wanted.
Singleton {
    id: root

    // From the plugin, by window address: [service, path], and the title's width.
    property var named: ({})
    property var titles: ({})
    property string hovered: ""
    // Registered over D-Bus, where a program numbers its own windows.
    property var registered: []
    // By "service path id".
    property var layouts: ({})

    // Stays while the menu itself has the keyboard.
    property var window: null
    readonly property bool open: Session.panel === "app"
    function follow(): void { if (!open && !release.running) window = Hyprland.activeToplevel; }
    Connections { target: Hyprland; function onActiveToplevelChanged(): void { root.follow(); } }
    onOpenChanged: if (!open) { level = []; row = -1; dropped = false; release.restart(); }
    // The focus is back in the window a moment after the menu has closed.
    Timer { id: release; interval: 150; onTriggered: { root.follow(); if (root.chosen) { root.send(Object.assign({ command: "click" }, root.chosen)); root.chosen = null; } } }

    readonly property var source: {
        const info = window?.lastIpcObject;
        if (!info?.pid) return null;
        if (named[window.address]) return { service: named[window.address][0], path: named[window.address][1] };
        const menus = registered.filter(menu => menu.pid === info.pid).sort((a, b) => a.id - b.id);
        if (!menus.length) return null;
        // Both count up with every window.
        const windows = Hyprland.toplevels.values.filter(other => other.lastIpcObject?.pid === info.pid)
            .sort((a, b) => parseInt(a.lastIpcObject.stableId, 16) - parseInt(b.lastIpcObject.stableId, 16));
        return menus[windows.indexOf(window)] ?? null;
    }
    readonly property string place: source ? source.service + " " + source.path : ""
    onPlaceChanged: read(0, true)
    readonly property var menus: (layouts[place + " 0"] ?? []).filter(menu => !menu.line && menu.text)

    // The menu under the spot, whether its card is open, and the submenus
    // entered from there.
    property int index: -1
    property bool dropped: false
    property var level: []
    property int row: -1
    readonly property var parent: level.length ? level[level.length - 1] : menus[index] ?? null
    readonly property var entries: parent ? layouts[place + " " + parent.id] ?? [] : []
    onParentChanged: { row = -1; if (dropped && parent) read(parent.id, true); }
    onDroppedChanged: if (dropped && parent) read(parent.id, true)

    // Where the card goes, from AppMenuBar.qml.
    property real cardX: 0
    property real cardY: 0

    // Called for with Alt or the pointer. It goes a moment after that has left.
    property bool inside: false
    property bool called: false
    readonly property bool wanted: menus.length > 0 && !Session.mode && (inside || (!!window && hovered === window.address))
    onWantedChanged: if (wanted) { leave.stop(); called = true; } else leave.restart()
    Timer { id: leave; interval: 400; onTriggered: root.called = false }
    readonly property bool shown: menus.length > 0 && !Session.mode && (called || open)

    function show(next: int, drop: bool): void {
        if (!menus.length || Session.mode) return;
        level = [];
        index = next;
        dropped = drop;
        if (open) return;
        // The focused window may lie under another.
        if (window.lastIpcObject?.floating) Session.dispatch(`hl.dsp.window.alter_zorder({ mode = "top", window = "address:0x${window.address}" })`);
        Session.drop("app", 0);
    }
    function step(by: int): void { level = []; index = (index + by + menus.length) % menus.length; }
    property var chosen: null
    function choose(entry: var): void {
        if (!entry.enabled || entry.line) return;
        if (entry.more) { level = [...level, entry]; return; }
        chosen = { service: source.service, path: source.path, id: entry.id };
        Session.closePanel();
    }

    function read(id: int, show: bool): void { if (source) send({ command: "read", service: source.service, path: source.path, id: id, show: show }); }
    function send(message: var): void { bridge.write(JSON.stringify(message) + "\n"); }
    Timer { id: again; interval: 40; onTriggered: { root.read(0, false); if (root.dropped && root.parent) root.read(root.parent.id, false); } }

    Process {
        id: bridge
        command: ["glass-app-menu"]
        running: true
        stdinEnabled: true
        stdout: SplitParser {
            onRead: line => {
                const told = JSON.parse(line);
                if (told.windows) root.registered = told.windows;
                else if (told.changed) { if (told.changed.service + " " + told.changed.path === root.place) again.restart(); }
                else if (told.menu) {
                    const place = told.menu.service + " " + told.menu.path;
                    // Only the current program's: they are read again on coming back.
                    const kept = {};
                    for (const key in root.layouts) if (key.startsWith(place + " ")) kept[key] = root.layouts[key];
                    if (place === root.place) root.layouts = Object.assign(kept, { [place + " " + told.menu.id]: told.menu.items });
                }
            }
        }
        onExited: { root.registered = []; revive.start(); }
    }
    Timer { id: revive; interval: 2000; onTriggered: bridge.running = true }

    function hear(name: string, data: string): void {
        const [address, ...rest] = data.split(",");
        switch (name) {
        case "glassmenu": root.named = Object.assign({}, root.named, { [address]: rest[0] ? rest : undefined }); break;
        case "glasstitle": root.titles = Object.assign({}, root.titles, { [address]: Number(rest[0]) }); break;
        case "glasshover": root.hovered = address; break;
        case "glassalt": root.open ? Session.closePanel() : root.show(0, false); break;
        // The plugin may be a new one.
        case "configreloaded": root.named = ({}); ask.running = true; break;
        case "closewindow": {
            if (address in root.titles) { const left = Object.assign({}, root.titles); delete left[address]; root.titles = left; }
            if (address in root.named) { const left = Object.assign({}, root.named); delete left[address]; root.named = left; }
            break;
        }
        }
    }
    Connections { target: Hyprland; function onRawEvent(event: HyprlandEvent): void { root.hear(event.name, event.data); } }
    // What was told before the shell was there.
    Process {
        id: ask
        running: true
        command: ["hyprctl", "glassmenus"]
        stdout: SplitParser { onRead: line => { const at = line.indexOf(">>"); if (at > 0) root.hear(line.slice(0, at), line.slice(at + 2)); } }
    }
    Component.onCompleted: follow()
}
