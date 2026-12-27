import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

// A full-screen pane under the overlays. hyprglass draws it with `xray`, so it
// shows the running wallpaper, softened, and hides the windows.
PanelWindow {
    required property var modelData
    // The overview's windows cover the real ones before this hides them.
    readonly property bool shown: (Session.shown === "launchpad" || (Session.shown === "overview" && Session.ready))
        && Hyprland.monitorFor(modelData) === Session.monitor

    screen: modelData
    WlrLayershell.namespace: "glass-backdrop"
    WlrLayershell.layer: WlrLayer.Overlay
    exclusionMode: ExclusionMode.Ignore
    anchors { top: true; bottom: true; left: true; right: true }
    color: Qt.rgba(0.03, 0.03, 0.03, 0.24)
    visible: shown
    mask: Session.mode ? null : nothing
    Region { id: nothing }
    MouseArea { anchors.fill: parent; onClicked: Session.close() }
}
