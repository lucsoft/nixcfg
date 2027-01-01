import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

// Where the window being dragged will go when it is let go. hyprland.lua works
// that out and sends it.
PanelWindow {
    id: root
    property bool open: false
    property string monitor
    property rect place
    property rect dragged

    Connections {
        target: Hyprland
        function onRawEvent(event: HyprlandEvent): void {
            if (event.name !== "custom" || !event.data.startsWith("landing ")) return;
            const [name, ...at] = event.data.slice(8).split(" ");
            if (!name) { root.open = false; return; }
            root.monitor = name;
            root.dragged = Qt.rect(...at.slice(4).map(Number));
            root.place = Qt.rect(...at.slice(0, 4).map(Number));
            root.open = true;
        }
    }

    screen: Quickshell.screens.find(screen => screen.name === monitor) ?? null
    WlrLayershell.namespace: "glass-landing"
    WlrLayershell.layer: WlrLayer.Top
    exclusionMode: ExclusionMode.Ignore
    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    mask: Region {}
    visible: open || pane.opacity > 0

    ShaderEffect {
        id: pane
        // From one place to the next it glides; the first one just appears.
        component Glide: Behavior { enabled: pane.opacity > 0; NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        x: root.place.x; y: root.place.y
        width: root.place.width; height: root.place.height
        Glide on x {}
        Glide on y {}
        Glide on width {}
        Glide on height {}
        opacity: root.open ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

        readonly property real radius: 14
        readonly property size size: Qt.size(width, height)
        readonly property vector4d hole: Qt.vector4d(root.dragged.x - x, root.dragged.y - y, root.dragged.width, root.dragged.height)
        fragmentShader: Qt.resolvedUrl("landing.frag.qsb")
    }
}
